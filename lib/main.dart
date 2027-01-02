import 'package:flutter/material.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:an_agency/firebase_options.dart';
import 'package:an_agency/app/auth_or_home.dart';
import 'package:an_agency/core/account/saved_account.dart';
import 'package:an_agency/core/providers/shared_lists.dart';
import 'package:an_agency/core/ui/app_theme.dart';
import 'package:an_agency/core/ui/theme_choice.dart';
import 'package:an_agency/core/data/fast_firestore.dart';
import 'package:an_agency/app/start_up.dart';
import 'package:an_agency/app/update_notice.dart';

void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  SavedAccount.preload(); // read alongside Firebase starting
  runApp(UncontrolledProviderScope(container: appState, child: const MyApp()));
}

class MyApp extends ConsumerStatefulWidget {
  const MyApp({super.key});

  @override
  ConsumerState<MyApp> createState() => _MyAppState();
}

class _MyAppState extends ConsumerState<MyApp> with WidgetsBindingObserver {
  // Started once for the life of the app, however often this widget rebuilds.
  static final Future<void> _ready = _initializeFirebase();

  static Future<void> _initializeFirebase() async {
    await Firebase.initializeApp(
      options: DefaultFirebaseOptions.currentPlatform,
    );
    // Keep what was read on this device (the web doesn't by default), so the next open shows the
    // last data straight away and only fetches what changed.
    FirebaseFirestore.instance.settings = const Settings(
      persistenceEnabled: true,
      cacheSizeBytes: Settings.CACHE_SIZE_UNLIMITED,
    );
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    ref.listenManual(themeChoice, (_, __) => _applyMode());
    AppColors.dark = _dark;
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  /// The device itself went light or dark (it matters when the user chose "Same as device").
  @override
  void didChangePlatformBrightness() => _applyMode();

  bool get _dark => isDark(ref.read(themeChoice), WidgetsBinding.instance.platformDispatcher.platformBrightness);

  /// Redraws everything on screen in the new colours. Nothing is closed or reloaded: what the user
  /// typed and where they scrolled stay.
  void _applyMode() {
    if (!mounted || AppColors.dark == _dark) return;
    AppColors.dark = _dark;
    void redraw(Element e) {
      e.markNeedsBuild();
      e.visitChildren(redraw);
    }

    redraw(context as Element);
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'depotOS',
      debugShowCheckedModeBanner: false,
      theme: AppTheme.current(),
      themeAnimationDuration: Duration.zero, // the rest of the page changes at once too
      builder: (context, child) => UpdateNotice(child: SyncStatus(child: child ?? const SizedBox.shrink())),
      home: StartUp(ready: _ready, child: const AuthOrHome()),
    );
  }
}

