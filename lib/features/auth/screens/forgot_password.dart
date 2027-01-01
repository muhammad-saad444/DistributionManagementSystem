// "Forgot password?" on the login screen, and the requests admins approve in Users.
//
// A booker who can't open their login email asks their admin for help. The request is saved
// (password_requests/{login email}, which anyone may create but only admins read), and shows at
// the top of Users → People. Approve opens the admin's own email app with the booker's login
// details (username, email, saved password) addressed to the secondary email the admin saved for
// them (users/{uid}.recoveryEmail); the admin sends it. Anyone can also have Firebase's reset link
// sent to their login email straight away.
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'package:an_agency/features/audit/data/audit.dart';
import 'package:an_agency/core/ui/crm_ui.dart';
import 'package:an_agency/core/account/account.dart';
import 'package:an_agency/core/links/open_link_stub.dart' if (dart.library.js_interop) 'package:an_agency/core/links/open_link_web.dart';

CollectionReference<Map<String, dynamic>> get _requests => FirebaseFirestore.instance.collection('password_requests');

/// Whether [email] looks like an email address.
bool looksLikeEmail(String email) => RegExp(r'^[^@\s]+@[^@\s]+\.[^@\s]+$').hasMatch(email.trim());

/// Asks the admins of [loginEmail]'s company for help. Says nothing about whether it's a login:
/// one already waiting is simply left as it is.
Future<void> requestPasswordHelp(String loginEmail) async {
  final e = loginEmail.trim().toLowerCase();
  try {
    await _requests.doc(e).set({'loginEmail': e, 'status': 'pending', 'at': FieldValue.serverTimestamp()});
  } on FirebaseException catch (err) {
    if (err.code != 'permission-denied') rethrow; // one is already waiting
  }
}

/// A booker's open request for help with their login.
class PasswordRequest {
  final AppUser user;
  final DateTime? at;
  const PasswordRequest(this.user, this.at);
}

/// The requests waiting for this company's bookers, oldest first.
Future<List<PasswordRequest>> loadPasswordRequests(List<AppUser> users) async {
  final bookers = [for (final u in users) if (u.role == Role.booker && u.isActive && u.email.isNotEmpty) u];
  final found = await Future.wait([
    for (final u in bookers)
      _requests.doc(u.email.trim().toLowerCase()).get().then<PasswordRequest?>((d) {
        if (!d.exists || d.data()?['status'] != 'pending') return null;
        final at = d.data()?['at'];
        return PasswordRequest(u, at is Timestamp ? at.toDate() : null);
      }).catchError((Object _) => null),
  ]);
  return [for (final r in found) if (r != null) r]
    ..sort((a, b) => (a.at ?? DateTime(3000)).compareTo(b.at ?? DateTime(3000)));
}

/// A mailto: link that opens an email app with [to], [subject] and [body] filled in.
String mailtoLink(String to, String subject, String body) =>
    'mailto:${Uri.encodeComponent(to)}?subject=${Uri.encodeComponent(subject)}&body=${Uri.encodeComponent(body)}';

/// The email an admin sends a booker with their login details.
String loginDetailsEmail({
  required String name,
  required String username,
  required String email,
  required String password,
  required String company,
  required String adminName,
}) =>
    'Hi $name,\n\n'
    'You asked for help signing in to depotOS${company.isEmpty ? '' : ' for $company'}. Your login:\n\n'
    'Username: $username\n'
    'Email: $email\n'
    '${password.isEmpty ? 'Password: not saved yet. Use "Forgot password?" → "Email my login", or ask me for help.\n' : 'Password: $password\n'}'
    '\nOpen the app and sign in with these details. If you did not ask for this, tell me straight away.\n\n'
    '${adminName.isEmpty ? '' : '$adminName\n'}';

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
        await requestPasswordHelp(email);
        _done = 'Request sent to your admin. Once they approve it, your login details are emailed to the '
            'secondary email they saved for you. If you have none, ask your admin to add one.';
      } else {
        await FirebaseAuth.instance.sendPasswordResetEmail(email: email);
        _done = 'If $email is a login, a reset link is on its way to it.';
      }
    } on FirebaseAuthException catch (e) {
      // Firebase may say a login doesn't exist; don't tell anyone which emails are logins.
      if (e.code == 'user-not-found' || e.code == 'invalid-email') {
        _done = 'If $email is a login, a reset link is on its way to it.';
      } else {
        _error = "Couldn't send it. Check your connection and try again.";
      }
    } catch (e) {
      debugPrint('Password help failed: $e');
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
                Text("Can't open that email? Ask your admin to send your login details to your secondary email.",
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

/// Users → People: bookers' requests waiting for an admin, with Approve and Decline.
class PasswordRequestsCard extends StatefulWidget {
  final List<PasswordRequest> requests;
  final VoidCallback onChanged; // reload the list
  final void Function(AppUser) onAddSecondary;
  const PasswordRequestsCard({super.key, required this.requests, required this.onChanged, required this.onAddSecondary});

  @override
  State<PasswordRequestsCard> createState() => _PasswordRequestsCardState();
}

class _PasswordRequestsCardState extends State<PasswordRequestsCard> {
  final Set<String> _busy = {};

  Future<void> _close(PasswordRequest r) => _requests.doc(r.user.email.trim().toLowerCase()).delete();

  Future<void> _decline(PasswordRequest r) async {
    setState(() => _busy.add(r.user.uid));
    try {
      await _close(r);
      await logAudit(
        area: AuditArea.team,
        action: AuditAction.edit,
        refId: r.user.uid,
        title: 'Login help declined: ${r.user.display}',
      );
      if (mounted) crmSnack(context, 'Request from ${r.user.display} declined');
      widget.onChanged();
    } catch (e) {
      debugPrint('Declining failed: $e');
      if (mounted) crmSnack(context, "Couldn't save. Try again.", error: true);
    } finally {
      if (mounted) setState(() => _busy.remove(r.user.uid));
    }
  }

  Future<void> _approve(PasswordRequest r) async {
    final u = r.user;
    setState(() => _busy.add(u.uid));
    try {
      final d = await loadLoginDetails(u);
      final username = (d?.username.isNotEmpty ?? false) ? d!.username : u.name;
      final email = (d?.email.isNotEmpty ?? false) ? d!.email : u.email;
      final password = d?.password ?? '';
      if (!mounted) return;
      final ok = await showDialog<bool>(
        context: context,
        builder: (c) => AlertDialog(
          title: Text('Email ${u.display} their login?', style: CrmTokens.display(size: 17)),
          content: Text(
            "Your email app opens with ${u.display}'s username, login email"
            "${password.isEmpty ? " (their password isn't saved yet, so it can't be included)" : ' and password'}, "
            'addressed to ${u.recoveryEmail}. Check it and tap Send.\n\n'
            'Approve only if you know ${u.display} asked for it.',
            style: CrmTokens.body(),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Cancel')),
            FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('Open email')),
          ],
        ),
      );
      if (ok != true) return;
      final body = loginDetailsEmail(
        name: u.display,
        username: username,
        email: email,
        password: password,
        company: Account.company?.name ?? '',
        adminName: Account.user?.display ?? '',
      );
      final opened = openLink(mailtoLink(u.recoveryEmail, 'Your depotOS login', body));
      if (!opened) await Clipboard.setData(ClipboardData(text: body));
      await _close(r);
      await logAudit(
        area: AuditArea.team,
        action: AuditAction.edit,
        refId: u.uid,
        title: 'Login details emailed: ${u.display}',
        changes: [AuditChange('Login details', '', 'to ${u.recoveryEmail}${password.isEmpty ? ' (no password saved)' : ''}')],
      );
      if (mounted) {
        crmSnack(context,
            opened ? 'Email opened. Send it from your email app.' : 'Copied. Paste it into an email to ${u.recoveryEmail}.');
      }
      widget.onChanged();
    } catch (e) {
      debugPrint('Approving failed: $e');
      if (mounted) crmSnack(context, "Couldn't load ${u.display}'s login. Try again.", error: true);
    } finally {
      if (mounted) setState(() => _busy.remove(u.uid));
    }
  }

  @override
  Widget build(BuildContext context) {
    final list = widget.requests;
    if (list.isEmpty) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: CrmCard(
        padding: const EdgeInsets.all(12),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            const Icon(Icons.lock_reset, size: 20, color: CrmTokens.amber),
            const SizedBox(width: 8),
            Expanded(
              child: Text('Login help requests (${list.length})', style: CrmTokens.body(size: 14, w: FontWeight.w700)),
            ),
          ]),
          for (final r in list)
            Padding(
              padding: const EdgeInsets.only(top: 10),
              child: Row(children: [
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(r.user.display, style: CrmTokens.body(w: FontWeight.w600)),
                    Text('Login: ${r.user.email}', style: CrmTokens.body(size: 12, color: CrmTokens.muted)),
                    r.user.recoveryEmail.isEmpty
                        ? Text('No secondary email saved', style: CrmTokens.body(size: 12, color: CrmTokens.red))
                        : Text('Goes to: ${r.user.recoveryEmail}', style: CrmTokens.body(size: 12, color: CrmTokens.muted)),
                  ]),
                ),
                if (_busy.contains(r.user.uid))
                  const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2))
                else ...[
                  TextButton(onPressed: () => _decline(r), child: const Text('Decline')),
                  r.user.recoveryEmail.isEmpty
                      ? OutlinedButton(onPressed: () => widget.onAddSecondary(r.user), child: const Text('Add secondary email'))
                      : FilledButton(onPressed: () => _approve(r), child: const Text('Approve')),
                ],
              ]),
            ),
        ]),
      ),
    );
  }
}
