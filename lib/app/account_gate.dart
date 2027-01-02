// After sign-in: checks the user's company and role, then opens admin or booker screens
// (or explains why not: waiting for approval, disabled, company suspended).
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';

import 'package:an_agency/features/auth/screens/auth_screen.dart';
import 'package:an_agency/app/session_watcher.dart';
import 'package:an_agency/core/ui/crm_ui.dart';
import 'package:an_agency/app/app_splash.dart';
import 'package:an_agency/core/account/account.dart';
import 'package:an_agency/core/account/saved_account.dart';
import 'package:an_agency/app/screens_loader.dart';
import 'package:an_agency/core/ui/app_theme.dart';

class AccountGate extends StatefulWidget {
  final DateTime expiresAt;
  final String name; // the username typed at login, if any
  /// What this device remembered: open with it straight away and check in the background.
  final SavedAccount? saved;
  const AccountGate({super.key, required this.expiresAt, this.name = '', this.saved});

  @override
  State<AccountGate> createState() => _AccountGateState();
}

class _AccountGateState extends State<AccountGate> {
  AccountState? _state;
  Object? _error;
  bool _skippedSetup = false;
  late DateTime _expiresAt = widget.expiresAt;

  @override
  void initState() {
    super.initState();
    final saved = widget.saved;
    if (saved != null) {
      _state = saved.state; // open now
      _confirmSaved(saved);
    } else {
      _check();
    }
  }

  /// Opened from the device's saved account: confirm sign-in, session and account with the server
  /// without holding anything up. The screen only changes if something is wrong.
  Future<void> _confirmSaved(SavedAccount saved) async {
    final openedAs = _shape();
    try {
      final user = FirebaseAuth.instance.currentUser ??
          await FirebaseAuth.instance.authStateChanges().first.timeout(const Duration(seconds: 20));
      if (user == null) return; // signed out: the sign-in screen takes over
      final session = await FirebaseFirestore.instance.collection('sessions').doc(user.uid).get();
      final exp = session.data()?['expiresAt'];
      if (exp is! Timestamp || DateTime.now().isAfter(exp.toDate())) return _toLogin();
      final state = await loadAccount(user, name: saved.name, keep: true).timeout(const Duration(seconds: 30));
      if (!mounted) return;
      _remember(user.uid, state, exp.toDate(), saved.name);
      if (state != saved.state || _shape() != openedAs || exp.toDate() != _expiresAt) {
        setState(() {
          _expiresAt = exp.toDate();
          _state = state;
        });
      }
    } catch (e) {
      // Offline or slow: keep working from the saved account; the next open checks again.
      debugPrint('Background account check failed: $e');
    }
  }

  /// Keeps (or forgets) this account on the device for the next open.
  void _remember(String uid, AccountState state, DateTime expiresAt, String name) {
    final s = SavedAccount.fromCurrent(uid, state, expiresAt, name);
    if (s == null) {
      SavedAccount.clear();
    } else {
      s.save();
    }
  }

  Future<void> _check() async {
    setState(() {
      _state = null;
      _error = null;
    });
    final user = FirebaseAuth.instance.currentUser;
    if (user == null) return _toLogin();

    // Open straight away from what this device saved last time...
    final saved = await loadAccountFromCache(user);
    if (saved != null && mounted) setState(() => _state = saved);
    final openedAs = _shape();

    // ...then confirm with the server, and only rebuild if something actually changed
    // (switched off, role changed, company suspended).
    try {
      final state = await loadAccount(user, name: widget.name, keep: saved != null).timeout(const Duration(seconds: 30));
      if (!mounted) return;
      _remember(user.uid, state, widget.expiresAt, widget.name);
      if (saved == null || state != saved || _shape() != openedAs) setState(() => _state = state);
    } catch (e) {
      debugPrint('Account check failed: $e');
      // Already open from the saved copy: keep working (offline is fine). Otherwise say so.
      if (saved == null && mounted) setState(() => _error = e);
    }
  }

  /// What decides which screen opens, besides the state.
  String _shape() => '${Account.isAdmin}|${Account.companyId}|${Account.company?.suspended}';

  Future<void> _toLogin() async {
    await SavedAccount.clear();
    Account.clear();
    await FirebaseAuth.instance.signOut();
    if (!mounted) return;
    Navigator.of(context).pushAndRemoveUntil(MaterialPageRoute(builder: (_) => const AuthScreen()), (_) => false);
  }

  @override
  Widget build(BuildContext context) {
    final state = _state;
    if (_error != null) {
      return _Message(
        icon: Icons.cloud_off,
        title: "Couldn't check your account",
        text: 'Check your internet connection and try again.',
        onRetry: _check,
        onSignOut: _toLogin,
      );
    }
    if (state == null) return const AppSplash();

    final Widget screen = switch (state) {
      AccountState.superAdmin => consoleScreen(onSignOut: _toLogin),
      AccountState.superAdminSetup => _Message(
          icon: Icons.admin_panel_settings_outlined,
          title: 'One step to become super admin',
          text: 'For safety, only the Firebase console can make an account super admin. In Firebase → Firestore, '
              'create a document in the collection "platform_admins" with this document ID:\n\n'
              '${FirebaseAuth.instance.currentUser?.uid ?? ''}\n\n'
              'Give it one field: email = $superAdminEmail. Then tap Check again.',
          onRetry: _check,
          retryLabel: 'Check again',
          onSignOut: _toLogin,
          selectable: true,
        ),
      AccountState.ready => Account.isAdmin ? adminHome() : bookerHome(),
      AccountState.legacyBooker => bookerHome(),
      AccountState.needsSetup => _skippedSetup
          ? adminHome()
          : companySetupScreen(
              ownerName: widget.name,
              onDone: _check,
              onSkip: () => setState(() => _skippedSetup = true),
            ),
      AccountState.pending => _Message(
          icon: Icons.hourglass_top,
          title: 'No company for this login',
          text: '${FirebaseAuth.instance.currentUser?.email ?? 'This login'} is not part of any company. '
              'Accounts are created by your company admin; sign in with the details they gave you.',
          onRetry: _check,
          retryLabel: 'Check again',
          onSignOut: _toLogin,
        ),
      AccountState.disabled => _Message(
          icon: Icons.block,
          title: 'Account switched off',
          text: 'Your company admin has switched off or removed this account. Contact them if this is a mistake.',
          onSignOut: _toLogin,
        ),
      AccountState.suspended => _Message(
          icon: Icons.pause_circle_outline,
          title: '${Account.company?.name ?? 'Your company'} is suspended',
          text: 'Access for this company is paused. Contact depotOS support.',
          onSignOut: _toLogin,
        ),
    };
    return SessionWatcher(expiresAt: _expiresAt, child: screen);
  }
}

class _Message extends StatelessWidget {
  final IconData icon;
  final String title;
  final String text;
  final VoidCallback? onRetry;
  final String retryLabel;
  final VoidCallback onSignOut;
  final bool selectable; // lets the reader copy the text (e.g. an id to paste elsewhere)
  const _Message({
    required this.icon,
    required this.title,
    required this.text,
    this.onRetry,
    this.retryLabel = 'Try again',
    required this.onSignOut,
    this.selectable = false,
  });

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: CrmTokens.bg,
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 420),
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              Icon(icon, size: 48, color: CrmTokens.navy),
              const SizedBox(height: 16),
              Text(title, textAlign: TextAlign.center, style: CrmTokens.display(size: 20)),
              const SizedBox(height: 10),
              selectable
                  ? SelectableText(text, textAlign: TextAlign.center, style: CrmTokens.body(size: 14, color: CrmTokens.muted))
                  : Text(text, textAlign: TextAlign.center, style: CrmTokens.body(size: 14, color: CrmTokens.muted)),
              const SizedBox(height: 24),
              Wrap(spacing: 10, runSpacing: 10, alignment: WrapAlignment.center, children: [
                if (onRetry != null)
                  ElevatedButton(
                    style: ElevatedButton.styleFrom(backgroundColor: AppColors.amberFill, elevation: 0),
                    onPressed: onRetry,
                    child: Text(retryLabel, style: CrmTokens.body(w: FontWeight.w700, color: CrmTokens.navyDark)),
                  ),
                OutlinedButton(
                  onPressed: onSignOut,
                  child: Text('Sign out', style: CrmTokens.body(color: CrmTokens.navy, w: FontWeight.w600)),
                ),
              ]),
            ]),
          ),
        ),
      ),
    );
  }
}
