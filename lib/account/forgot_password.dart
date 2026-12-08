// "Forgot password?" on the login screen, and the requests admins approve in Users.
//
// A booker who can't open their login email asks for a reset link at their secondary email (saved
// by their admin, users/{uid}.recoveryEmail). The request waits in password_requests until one of
// their admins approves it; the server (functions/index.js) then emails the link. Anyone can also
// have the reset link sent to their login email straight away, as before.
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:cloud_functions/cloud_functions.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';

import '../crm/crm_ui.dart';
import 'account.dart';

FirebaseFunctions get _fns => FirebaseFunctions.instanceFor(region: 'us-central1');

/// Asks the booker's admins to send a reset link to their secondary email. The answer is the same
/// whether or not the login exists or has a secondary email.
Future<void> requestPasswordReset(String loginEmail) =>
    _fns.httpsCallable('requestPasswordReset').call<dynamic>({'login': loginEmail.trim().toLowerCase()});

/// An admin's decision on a request; returns where the link was sent ('' when declined).
Future<String> decidePasswordRequest(String id, {required bool approve}) async {
  final r = await _fns.httpsCallable('decidePasswordRequest').call<dynamic>({'requestId': id, 'approve': approve});
  final data = r.data;
  return data is Map ? '${data['sentTo'] ?? ''}' : '';
}

/// A booker's open request for a reset link at their secondary email.
class PasswordRequest {
  final String id;
  final String uid;
  final String name;
  final String loginEmail;
  final String recoveryEmail;
  final DateTime? at;
  const PasswordRequest(this.id, this.uid, this.name, this.loginEmail, this.recoveryEmail, this.at);

  factory PasswordRequest.fromDoc(QueryDocumentSnapshot<Map<String, dynamic>> d) {
    final m = d.data();
    return PasswordRequest(d.id, '${m['uid'] ?? ''}', '${m['name'] ?? ''}', '${m['loginEmail'] ?? ''}',
        '${m['recoveryEmail'] ?? ''}', m['at'] is Timestamp ? (m['at'] as Timestamp).toDate() : null);
  }
}

/// The company's requests waiting for an admin, oldest first.
Stream<List<PasswordRequest>> pendingPasswordRequests() {
  final c = Account.companyId;
  if (c == null) return Stream.value(const []);
  return FirebaseFirestore.instance
      .collection('password_requests')
      .where('companyId', isEqualTo: c)
      .where('status', isEqualTo: 'pending')
      .snapshots()
      .map((s) => [for (final d in s.docs) PasswordRequest.fromDoc(d)]
        ..sort((a, b) => (a.at ?? DateTime(3000)).compareTo(b.at ?? DateTime(3000))));
}

/// Whether [email] looks like an email address.
bool looksLikeEmail(String email) => RegExp(r'^[^@\s]+@[^@\s]+\.[^@\s]+$').hasMatch(email.trim());

/// The login screen's "Forgot password?".
Future<void> showForgotPasswordDialog(BuildContext context) =>
    showDialog<void>(context: context, builder: (_) => const _ForgotPasswordDialog());

class _ForgotPasswordDialog extends StatefulWidget {
  const _ForgotPasswordDialog();

  @override
  State<_ForgotPasswordDialog> createState() => _ForgotPasswordDialogState();
}

class _ForgotPasswordDialogState extends State<_ForgotPasswordDialog> {
  final _email = TextEditingController();
  bool _busy = false;
  String? _error;
  String? _done;

  @override
  void dispose() {
    _email.dispose();
    super.dispose();
  }

  Future<void> _send({required bool toAdmin}) async {
    final email = _email.text.trim();
    if (!looksLikeEmail(email)) return setState(() => _error = 'Enter the email you log in with');
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      if (toAdmin) {
        await requestPasswordReset(email);
        _done = 'Request sent. When your admin approves it, a reset link goes to the secondary email they '
            'saved for you. If none is saved, ask your admin to add one.';
      } else {
        await FirebaseAuth.instance.sendPasswordResetEmail(email: email);
        _done = 'If $email is a login, a reset link is on its way to it.';
      }
    } on FirebaseAuthException catch (e) {
      // Firebase may say a login doesn't exist; don't tell anyone which emails are logins.
      _done = e.code == 'user-not-found' || e.code == 'invalid-email'
          ? 'If $email is a login, a reset link is on its way to it.'
          : null;
      _error = _done == null ? "Couldn't send it. Check your connection and try again." : null;
    } on FirebaseFunctionsException catch (e) {
      debugPrint('Password reset request failed: ${e.code} ${e.message}');
      _error = e.code == 'not-found' || e.code == 'unimplemented'
          ? "Asking your admin isn't switched on yet. Contact your admin directly."
          : "Couldn't send it. Check your connection and try again.";
    } catch (e) {
      debugPrint('Password reset request failed: $e');
      _error = "Couldn't send it. Check your connection and try again.";
    }
    if (mounted) setState(() => _busy = false);
  }

  @override
  Widget build(BuildContext context) {
    final done = _done;
    return AlertDialog(
      title: Text('Forgot password?', style: CrmTokens.display(size: 18)),
      content: SizedBox(
        width: 420,
        child: done != null
            ? Text(done, style: CrmTokens.body())
            : Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text('Enter the email you log in with.', style: CrmTokens.body(color: CrmTokens.muted)),
                const SizedBox(height: 10),
                TextField(
                  controller: _email,
                  keyboardType: TextInputType.emailAddress,
                  autofocus: true,
                  decoration: crmInput('Login email', icon: Icons.mail_outline),
                ),
                if (_error != null) ...[
                  const SizedBox(height: 8),
                  Text(_error!, style: CrmTokens.body(size: 13, color: CrmTokens.red)),
                ],
                const SizedBox(height: 14),
                Text("Can't open that email? Ask your admin to send the link to your secondary email instead.",
                    style: CrmTokens.body(size: 12, color: CrmTokens.muted)),
              ]),
      ),
      actions: done != null
          ? [FilledButton(onPressed: () => Navigator.pop(context), child: const Text('OK'))]
          : [
              TextButton(onPressed: _busy ? null : () => Navigator.pop(context), child: const Text('Cancel')),
              OutlinedButton(
                onPressed: _busy ? null : () => _send(toAdmin: true),
                child: const Text('Ask admin (secondary email)'),
              ),
              FilledButton(
                onPressed: _busy ? null : () => _send(toAdmin: false),
                child: _busy
                    ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
                    : const Text('Email my login'),
              ),
            ],
    );
  }
}

/// Users → People: requests waiting for an admin, with Approve and Decline.
class PasswordRequestsCard extends StatefulWidget {
  const PasswordRequestsCard({super.key});

  @override
  State<PasswordRequestsCard> createState() => _PasswordRequestsCardState();
}

class _PasswordRequestsCardState extends State<PasswordRequestsCard> {
  late final Stream<List<PasswordRequest>> _stream = pendingPasswordRequests();
  final Set<String> _busy = {};

  Future<void> _decide(PasswordRequest r, bool approve) async {
    if (approve) {
      final ok = await showDialog<bool>(
        context: context,
        builder: (d) => AlertDialog(
          title: Text('Send a reset link?', style: CrmTokens.display(size: 17)),
          content: Text(
              'A link to set a new password for ${r.name} (${r.loginEmail}) goes to ${r.recoveryEmail}. '
              'Approve only if you know ${r.name} asked for it.',
              style: CrmTokens.body()),
          actions: [
            TextButton(onPressed: () => Navigator.pop(d, false), child: const Text('Cancel')),
            FilledButton(onPressed: () => Navigator.pop(d, true), child: const Text('Send link')),
          ],
        ),
      );
      if (ok != true) return;
    }
    setState(() => _busy.add(r.id));
    try {
      final sentTo = await decidePasswordRequest(r.id, approve: approve);
      if (mounted) crmSnack(context, approve ? 'Reset link sent to $sentTo' : 'Request from ${r.name} declined');
    } on FirebaseFunctionsException catch (e) {
      debugPrint('Deciding the request failed: ${e.code} ${e.message}');
      if (mounted) {
        crmSnack(
          context,
          switch (e.code) {
            // Our own answers (already handled, no rights, details changed) are written for people.
            'failed-precondition' || 'permission-denied' || 'unauthenticated' => e.message ?? "Couldn't send it.",
            'not-found' when e.message == 'This request is gone.' => 'This request is gone.',
            // No server function yet, or the email account behind it isn't set up.
            'not-found' || 'unimplemented' || 'internal' => "The email service isn't working yet. Ask depotOS support.",
            _ => "Couldn't send it. Try again.",
          },
          error: true,
        );
      }
    } catch (e) {
      debugPrint('Deciding the request failed: $e');
      if (mounted) crmSnack(context, "Couldn't send it. Try again.", error: true);
    } finally {
      if (mounted) setState(() => _busy.remove(r.id));
    }
  }

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<List<PasswordRequest>>(
      stream: _stream,
      builder: (context, snap) {
        final list = snap.data ?? const <PasswordRequest>[];
        if (list.isEmpty) return const SizedBox.shrink();
        return Padding(
          padding: const EdgeInsets.only(bottom: 10),
          child: CrmCard(
            padding: const EdgeInsets.all(12),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Row(children: [
                const Icon(Icons.lock_reset, size: 20, color: CrmTokens.amber),
                const SizedBox(width: 8),
                Text('Password reset requests (${list.length})', style: CrmTokens.body(size: 14, w: FontWeight.w700)),
              ]),
              for (final r in list)
                Padding(
                  padding: const EdgeInsets.only(top: 10),
                  child: Row(children: [
                    Expanded(
                      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        Text(r.name.isEmpty ? r.loginEmail : r.name, style: CrmTokens.body(w: FontWeight.w600)),
                        Text('Login: ${r.loginEmail}', style: CrmTokens.body(size: 12, color: CrmTokens.muted)),
                        Text('Link goes to: ${r.recoveryEmail}', style: CrmTokens.body(size: 12, color: CrmTokens.muted)),
                      ]),
                    ),
                    if (_busy.contains(r.id))
                      const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2))
                    else ...[
                      TextButton(onPressed: () => _decide(r, false), child: const Text('Decline')),
                      FilledButton(onPressed: () => _decide(r, true), child: const Text('Approve')),
                    ],
                  ]),
                ),
            ]),
          ),
        );
      },
    );
  }
}
