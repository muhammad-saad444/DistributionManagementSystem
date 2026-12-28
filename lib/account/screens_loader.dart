// On the web the app comes in parts, so the sign-in page doesn't wait for every screen to
// download: the sign-in page first, then the booker's screens or the office's.
//
// Nothing else that the sign-in page uses may import home.dart or the office's screens directly;
// that would put them back into the first download (test/first_open_test.dart checks it).
import 'dart:async';

import 'package:flutter/material.dart';

import '../Admin/office_screens.dart' deferred as office;
import '../crm/crm_ui.dart';
import '../home.dart' deferred as booker;
import '../ui/app_splash.dart';
import '../ui/site_version_stub.dart' if (dart.library.js_interop) '../ui/site_version_web.dart' as site;

enum ScreenSet { booker, office }

final Map<ScreenSet, Future<void>> _loading = {};
final Set<ScreenSet> _loaded = {};

/// Downloads [set] once. A failed download is tried again by the next call.
Future<void> loadScreens(ScreenSet set) => _loading[set] ??= () async {
      Future<void> load() => set == ScreenSet.booker ? booker.loadLibrary() : office.loadLibrary();
      try {
        try {
          await load();
        } catch (_) {
          await Future<void>.delayed(const Duration(seconds: 1)); // a dropped signal: once more
          await load();
        }
        _loaded.add(set);
      } catch (e) {
        _loading.remove(set);
        rethrow;
      }
    }();

/// Starts the download ahead of time, without anyone waiting for it.
void warmScreens(ScreenSet set) => loadScreens(set).catchError((Object e) => debugPrint('Screens not downloaded yet: $e'));

Widget bookerHome() => LoadedScreen(set: ScreenSet.booker, builder: () => booker.HomeScreen());

Widget adminHome() => LoadedScreen(set: ScreenSet.office, builder: () => office.adminHome());

Widget consoleScreen({required VoidCallback onSignOut}) =>
    LoadedScreen(set: ScreenSet.office, builder: () => office.consoleScreen(onSignOut: onSignOut));

Widget companySetupScreen({required String ownerName, required VoidCallback onDone, required VoidCallback onSkip}) => LoadedScreen(
    set: ScreenSet.office, builder: () => office.companySetupScreen(ownerName: ownerName, onDone: onDone, onSkip: onSkip));

/// [builder]'s screen once [set] is downloaded; the loading screen until then.
class LoadedScreen extends StatefulWidget {
  final ScreenSet set;
  final Widget Function() builder;
  final Future<void> Function(ScreenSet) load;
  final VoidCallback refresh;
  const LoadedScreen({super.key, required this.set, required this.builder, this.load = loadScreens, this.refresh = site.refreshPage});

  @override
  State<LoadedScreen> createState() => _LoadedScreenState();
}

class _LoadedScreenState extends State<LoadedScreen> {
  late bool _ready = _loaded.contains(widget.set);
  bool _failed = false;

  @override
  void initState() {
    super.initState();
    if (!_ready) _load();
  }

  @override
  void didUpdateWidget(LoadedScreen old) {
    super.didUpdateWidget(old);
    if (old.set == widget.set) return;
    _ready = _loaded.contains(widget.set);
    _failed = false;
    if (!_ready) _load();
  }

  Future<void> _load() async {
    final set = widget.set;
    try {
      await widget.load(set);
      if (mounted && set == widget.set) setState(() => _ready = true);
    } catch (e) {
      debugPrint('Downloading the screens failed: $e');
      if (mounted && set == widget.set) setState(() => _failed = true);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_ready) return widget.builder();
    if (!_failed) return const AppSplash();
    // No signal, or the website was updated since this page was opened. A refresh fixes both.
    return Scaffold(
      backgroundColor: CrmTokens.bg,
      body: Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            const Icon(Icons.cloud_off, size: 48, color: CrmTokens.navy),
            const SizedBox(height: 16),
            Text("Couldn't finish loading", textAlign: TextAlign.center, style: CrmTokens.display(size: 20)),
            const SizedBox(height: 10),
            Text('Check your internet connection, then refresh.',
                textAlign: TextAlign.center, style: CrmTokens.body(size: 14, color: CrmTokens.muted)),
            const SizedBox(height: 24),
            FilledButton(onPressed: widget.refresh, child: const Text('Refresh')),
          ]),
        ),
      ),
    );
  }
}
