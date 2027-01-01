// Between opening the app and the sign-in page: the loading screen, or a page offering another try.
import 'dart:async';

import 'package:flutter/material.dart';

import 'package:an_agency/core/ui/crm_ui.dart';
import 'package:an_agency/app/app_splash.dart';
import 'package:an_agency/app/site_version_app.dart' if (dart.library.js_interop) 'package:an_agency/app/site_version_web.dart' as site;

/// [child] once [ready] is done. When that fails or takes longer than [patience], a page to try
/// again; if it was only slow, [child] still opens by itself.
class StartUp extends StatefulWidget {
  final Future<void> ready;
  final Widget child;
  final Duration patience;

  /// Reloads the website, or closes and reopens the app.
  final VoidCallback retry;

  const StartUp({
    super.key,
    required this.ready,
    required this.child,
    this.patience = const Duration(seconds: 15),
    this.retry = site.refreshPage,
  });

  @override
  State<StartUp> createState() => _StartUpState();
}

class _StartUpState extends State<StartUp> {
  bool _ready = false;
  bool _stuck = false;
  late final Timer _timer;

  @override
  void initState() {
    super.initState();
    _timer = Timer(widget.patience, _showStuck);
    widget.ready.then((_) {
      _timer.cancel();
      if (mounted) setState(() => _ready = true);
    }, onError: (Object e) {
      debugPrint('Starting failed: $e');
      _timer.cancel();
      _showStuck();
    });
  }

  void _showStuck() {
    if (mounted) setState(() => _stuck = true);
  }

  @override
  void dispose() {
    _timer.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (_ready) return widget.child;
    if (!_stuck) return const AppSplash();
    return ProblemPage(
      title: "Couldn't start",
      message: 'Check your internet connection, then try again.',
      button: 'Try again',
      onPressed: widget.retry,
    );
  }
}

/// A full page saying what went wrong, with one button to get past it.
class ProblemPage extends StatelessWidget {
  final String title, message, button;
  final VoidCallback onPressed;
  const ProblemPage({super.key, required this.title, required this.message, required this.button, required this.onPressed});

  @override
  Widget build(BuildContext context) => Scaffold(
        backgroundColor: CrmTokens.bg,
        body: Center(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              const Icon(Icons.cloud_off, size: 48, color: CrmTokens.navy),
              const SizedBox(height: 16),
              Text(title, textAlign: TextAlign.center, style: CrmTokens.display(size: 20)),
              const SizedBox(height: 10),
              Text(message, textAlign: TextAlign.center, style: CrmTokens.body(size: 14, color: CrmTokens.muted)),
              const SizedBox(height: 24),
              FilledButton(onPressed: onPressed, child: Text(button)),
            ]),
          ),
        ),
      );
}
