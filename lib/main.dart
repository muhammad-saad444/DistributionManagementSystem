import 'package:flutter/material.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:an_agency/firebase_options.dart';
import 'package:an_agency/app/auth_or_home.dart';
import 'package:an_agency/core/account/saved_account.dart';
import 'package:an_agency/core/providers/shared_lists.dart';
import 'package:an_agency/core/ui/app_theme.dart';
import 'package:an_agency/core/data/fast_firestore.dart';
import 'package:an_agency/app/start_up.dart';
import 'package:an_agency/app/update_notice.dart';

void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  SavedAccount.preload(); // read alongside Firebase starting
  runApp(UncontrolledProviderScope(container: appState, child: const MyApp()));
}

class MyApp extends StatelessWidget {
  const MyApp({super.key});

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
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'depotOS',
      debugShowCheckedModeBanner: false,
      theme: AppTheme.light(),
      builder: (context, child) => UpdateNotice(child: SyncStatus(child: child ?? const SizedBox.shrink())),
      home: StartUp(ready: _ready, child: const AuthOrHome()),
    );
  }
}

