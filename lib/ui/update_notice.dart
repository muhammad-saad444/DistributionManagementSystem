// "Update available": a page left open keeps running the version it was opened with, so it looks
// now and then for a newer one on the website and offers a refresh. It never refreshes by itself,
// because that would lose a half-filled invoice.
import 'dart:async';

import 'package:flutter/material.dart';

import 'app_theme.dart';
import 'fast_firestore.dart';
import 'site_version_stub.dart' if (dart.library.js_interop) 'site_version_web.dart' as site;

/// The same release is marked differently depending on how it was compressed on the way
/// (`"abc-br"`, `W/"abc-gzip"`); this keeps only the part that names the release.
String? releaseMark(String? etag) {
  if (etag == null) return null;
  final mark = etag.replaceFirst(RegExp('^W/'), '').replaceAll('"', '').replaceFirst(RegExp(r'-(br|gzip|gz)$'), '');
  return mark.isEmpty ? null : mark;
}

/// Shows a strip above [child] once the website has a newer version than the one running.
class UpdateNotice extends StatefulWidget {
  final Widget child;
  final bool enabled;
  final Future<String?> Function() version;
  final VoidCallback refresh;

  /// How often to look, and how long "Later" hides the strip.
  final Duration every;
  final Duration later;

  /// Notes the running version this long after opening, out of the way of the first downloads.
  final Duration firstLook;

  const UpdateNotice({
    super.key,
    required this.child,
    this.enabled = site.canRefresh,
    this.version = site.siteVersion,
    this.refresh = site.refreshPage,
    this.every = const Duration(minutes: 15),
    this.later = const Duration(hours: 1),
    this.firstLook = const Duration(seconds: 20),
  });

  @override
  State<UpdateNotice> createState() => _UpdateNoticeState();
}

class _UpdateNoticeState extends State<UpdateNotice> with WidgetsBindingObserver {
  String? _running; // the version this page was opened with
  bool _available = false;
  bool _hidden = false;
  bool _looking = false;
  Timer? _first, _timer, _laterTimer;

  @override
  void initState() {
    super.initState();
    if (!widget.enabled) return;
    WidgetsBinding.instance.addObserver(this);
    _first = Timer(widget.firstLook, _look);
    _timer = Timer.periodic(widget.every, (_) => _look());
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _first?.cancel();
    _timer?.cancel();
    _laterTimer?.cancel();
    super.dispose();
  }

  // Phones pause a page in the background, so also look when the booker comes back to it.
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _look();
  }

  Future<void> _look() async {
    if (_available || _looking) return;
    _looking = true;
    final now = releaseMark(await widget.version());
    _looking = false;
    if (!mounted || now == null) return;
    if (_running == null) {
      _running = now;
    } else if (now != _running) {
      _timer?.cancel();
      setState(() => _available = true);
    }
  }

  void _later() {
    setState(() => _hidden = true);
    _laterTimer = Timer(widget.later, () => setState(() => _hidden = false));
  }

  @override
  Widget build(BuildContext context) {
    final show = _available && !_hidden;
    // The same widgets around [child] whether or not the strip shows, so it keeps what's typed.
    return Column(
      children: [
        if (show) _strip() else const SizedBox.shrink(),
        Expanded(
          child: MediaQuery.removePadding(context: context, removeTop: show, child: widget.child),
        ),
      ],
    );
  }

  Widget _strip() => Material(
        color: AppColors.amberBg,
        child: SafeArea(
          bottom: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(14, 6, 6, 6),
            child: Row(
              children: [
                const Icon(Icons.system_update_alt, size: 18, color: AppColors.amberDark),
                const SizedBox(width: 10),
                const Expanded(
                  child: Text(
                    'Update available. Save your work, then refresh.',
                    style: TextStyle(color: AppColors.text, fontSize: 13),
                  ),
                ),
                TextButton(onPressed: _later, child: const Text('Later')),
                // Saves on their way are let through first.
                ValueListenableBuilder<int>(
                  valueListenable: savesSyncing,
                  builder: (context, n, _) => TextButton(
                    onPressed: n > 0 ? null : widget.refresh,
                    child: Text(n > 0 ? 'Syncing…' : 'Refresh', style: const TextStyle(fontWeight: FontWeight.w700)),
                  ),
                ),
              ],
            ),
          ),
        ),
      );
}
