// Settings → Users (admins): the company's people and their roles. Admins create every account here.
import 'package:firebase_auth/firebase_auth.dart';
import 'package:an_agency/core/ui/app_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';

import 'package:an_agency/core/ui/crm_ui.dart';
import 'package:an_agency/features/audit/data/audit.dart';
import 'package:an_agency/core/account/account.dart';
import 'package:an_agency/features/users/screens/add_user_dialog.dart';
import 'package:an_agency/features/auth/screens/forgot_password.dart';
import 'package:an_agency/features/users/data/handover.dart';
import 'package:an_agency/features/users/screens/handover_history_screen.dart';

class UsersScreen extends StatefulWidget {
  const UsersScreen({super.key});

  @override
  State<UsersScreen> createState() => _UsersScreenState();
}

class _UsersScreenState extends State<UsersScreen> {
  List<AppUser>? _users;
  List<PasswordRequest> _requests = const []; // bookers asking for help with their login
  Object? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => _error = null);
    try {
      final users = await loadCompanyUsers(fresh: true);
      if (!mounted) return;
      setState(() => _users = users);
      final requests = await loadPasswordRequests(users);
      if (mounted) setState(() => _requests = requests);
    } catch (e) {
      debugPrint('Loading users failed: $e');
      if (mounted) setState(() => _error = e);
    }
  }

  Future<void> _run(Future<void> Function() action, String done) async {
    try {
      await action();
      if (mounted) crmSnack(context, done);
      _load();
    } catch (e) {
      debugPrint('User change failed: $e');
      if (mounted) crmSnack(context, "Couldn't save. Try again.", error: true);
    }
  }

  /// Bookers the company may still add under its plan (null = no limit).
  int? get _bookersLeft {
    final max = Account.company?.maxBookers ?? 0;
    if (max <= 0) return null;
    final bookers = (_users ?? const <AppUser>[]).where((u) => u.role == Role.booker && u.isActive).length;
    return max - bookers;
  }

  Future<void> _addUser() async {
    final left = _bookersLeft;
    final roles = left != null && left <= 0 ? [Role.admin] : [Role.booker, Role.admin];
    if (roles.length == 1) {
      crmSnack(
        context,
        'Your plan allows ${Account.company?.maxBookers} bookers, so only admins can be added. '
        'Switch a booker off, or ask depotOS for more.',
        error: true,
      );
    }
    if (await showAddUserDialog(context, roles: roles)) _load();
  }

  /// Gives [from]'s areas, shops and open follow-ups to another booker (e.g. when [from] leaves).
  Future<void> _handOver(AppUser from) async {
    final others = [
      for (final u in _users ?? const <AppUser>[])
        if (u.role == Role.booker && u.isActive && u.uid != from.uid) u,
    ];
    if (others.isEmpty) {
      return crmSnack(context, 'Add the new booker first (Add user), then hand over to them.', error: true);
    }
    final loading = loadHandover(from);
    AppUser? to;
    var switchOff = from.isActive;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, set) => AlertDialog(
          title: Text('Hand over ${from.display}\'s work', style: CrmTokens.display(size: 17)),
          content: SizedBox(
            width: 420,
            child: FutureBuilder<Handover>(
              future: loading,
              builder: (_, snap) {
                if (snap.hasError) return Text("Couldn't load their shops. Try again.", style: CrmTokens.body(color: CrmTokens.red));
                final h = snap.data;
                if (h == null) return const SizedBox(height: 80, child: Center(child: CircularProgressIndicator()));
                Widget line(IconData icon, String text) => Padding(
                      padding: const EdgeInsets.symmetric(vertical: 3),
                      child: Row(children: [
                        Icon(icon, size: 18, color: CrmTokens.navy),
                        const SizedBox(width: 8),
                        Expanded(child: Text(text, style: CrmTokens.body())),
                      ]),
                    );
                return Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
                  if (h.isEmpty)
                    Text('${from.display} has no areas, shops or open follow-ups to hand over.', style: CrmTokens.body())
                  else ...[
                    Text('These move to the new booker:', style: CrmTokens.body(w: FontWeight.w600)),
                    const SizedBox(height: 6),
                    line(Icons.map_outlined,
                        '${h.areas.length} area${h.areas.length == 1 ? '' : 's'}${h.areas.isEmpty ? '' : ': ${h.areas.join(', ')}'}'),
                    line(Icons.storefront_outlined, '${h.shops.length} shop${h.shops.length == 1 ? '' : 's'}'
                        '${h.allocatedShops.isEmpty ? '' : ' (+ ${h.allocatedShops.length} on their allocated list)'}'),
                    line(Icons.event_note_outlined, '${h.followUps.length} open follow-up${h.followUps.length == 1 ? '' : 's'}'),
                    const SizedBox(height: 14),
                    DropdownButtonFormField<AppUser>(
                      initialValue: to,
                      decoration: crmInput('New booker', icon: Icons.person_add_alt_1_outlined),
                      items: [for (final u in others) DropdownMenuItem(value: u, child: Text(u.display, style: CrmTokens.body()))],
                      onChanged: (v) => set(() => to = v),
                    ),
                    if (from.isActive)
                      CheckboxListTile(
                        dense: true,
                        contentPadding: EdgeInsets.zero,
                        controlAffinity: ListTileControlAffinity.leading,
                        value: switchOff,
                        onChanged: (v) => set(() => switchOff = v == true),
                        title: Text('Also switch ${from.display} off (they left)', style: CrmTokens.body()),
                      ),
                    const SizedBox(height: 4),
                    Text(
                      'Their past invoices, payments and visits stay under their name, so reports still show who did the work.',
                      style: CrmTokens.body(size: 12, color: CrmTokens.muted),
                    ),
                  ],
                ]);
              },
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text('Cancel', style: CrmTokens.body())),
            ElevatedButton(
              style: ElevatedButton.styleFrom(backgroundColor: CrmTokens.amber, elevation: 0),
              onPressed: to == null ? null : () => Navigator.pop(ctx, true),
              child: Text('Hand over', style: CrmTokens.body(color: CrmTokens.navyDark, w: FontWeight.w700)),
            ),
          ],
        ),
      ),
    );
    final target = to;
    if (ok != true || target == null || !mounted) return;
    try {
      final h = await loading;
      final moved = await handOver(from, target, h);
      if (switchOff && from.isActive) await setUserActive(from, false);
      if (!mounted) return;
      crmSnack(
        context,
        '${target.display} now has ${moved.areas} area${moved.areas == 1 ? '' : 's'}, ${moved.shops} shop${moved.shops == 1 ? '' : 's'} '
        'and ${moved.followUps} follow-up${moved.followUps == 1 ? '' : 's'} from ${from.display}'
        '${switchOff ? '. ${from.display} is switched off.' : '.'}',
      );
      _load();
    } catch (e) {
      debugPrint('Hand over failed: $e');
      if (mounted) crmSnack(context, "Couldn't hand over. Check your connection and try again.", error: true);
    }
  }

  /// Deletes [u] from the company, once their shops, areas and follow-ups are with someone else.
  Future<void> _delete(AppUser u) async {
    if (u.role == Role.booker) {
      Handover h;
      try {
        h = await loadHandover(u);
      } catch (e) {
        debugPrint("Checking the booker's work failed: $e");
        if (mounted) crmSnack(context, "Couldn't check ${u.display}'s shops. Try again.", error: true);
        return;
      }
      if (!mounted) return;
      if (!h.isEmpty) {
        final still = [
          if (h.shops.isNotEmpty) '${h.shops.length} shop${h.shops.length == 1 ? '' : 's'}',
          if (h.areas.isNotEmpty) '${h.areas.length} area${h.areas.length == 1 ? '' : 's'}',
          if (h.allocatedShops.isNotEmpty) 'an allocated shop list',
          if (h.followUps.isNotEmpty) '${h.followUps.length} open follow-up${h.followUps.length == 1 ? '' : 's'}',
        ].join(', ');
        final handOverFirst = await showDialog<bool>(
          context: context,
          builder: (d) => AlertDialog(
            title: Text('Hand over first', style: CrmTokens.display(size: 17)),
            content: Text(
                '${u.display} still has $still. Hand them over to another booker before deleting, '
                'so no shop is left without a booker.',
                style: CrmTokens.body()),
            actions: [
              TextButton(onPressed: () => Navigator.pop(d, false), child: const Text('Cancel')),
              FilledButton(onPressed: () => Navigator.pop(d, true), child: const Text('Hand over…')),
            ],
          ),
        );
        if (handOverFirst == true) _handOver(u);
        return;
      }
    }
    if (!mounted) return;
    final ok = await showDialog<bool>(
      context: context,
      builder: (d) => AlertDialog(
        title: Text('Delete ${u.display}?', style: CrmTokens.display(size: 17)),
        content: Text(
          "${u.display} (${u.email}) won't be able to log in and won't be listed with your people any more. "
          'Their past invoices, DSRs, payments and reports stay, under their name.\n\n'
          'You can bring them back from Deleted users at the bottom of this list.',
          style: CrmTokens.body(),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(d, false), child: const Text('Cancel')),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: CrmTokens.red),
            onPressed: () => Navigator.pop(d, true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (ok != true) return;
    await _run(() async {
      await deleteUser(u);
      await logAudit(
        area: AuditArea.team,
        action: AuditAction.delete,
        refId: u.uid,
        title: 'User deleted: ${u.display}',
        changes: [AuditChange('User', '${u.display} (${u.email}, ${roleLabel(u.role)})', 'Deleted')],
      );
    }, '${u.display} deleted');
  }

  /// A booker's secondary email: where an approved password reset link goes.
  Future<void> _editRecoveryEmail(AppUser u) async {
    final c = TextEditingController(text: u.recoveryEmail);
    String? error;
    final result = await showDialog<String>(
      context: context,
      builder: (d) => StatefulBuilder(
        builder: (d, set) => AlertDialog(
          title: Text('Secondary email for ${u.display}', style: CrmTokens.display(size: 17)),
          content: SizedBox(
            width: 420,
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(
                  'When ${u.display} forgets their password and asks for help on the login screen, '
                  'the reset link goes here once you approve it. Use an email they can open.',
                  style: CrmTokens.body(size: 13, color: CrmTokens.muted)),
              const SizedBox(height: 10),
              TextField(
                controller: c,
                autofocus: true,
                keyboardType: TextInputType.emailAddress,
                decoration: crmInput('Secondary email', icon: Icons.alternate_email),
              ),
              if (error != null) ...[
                const SizedBox(height: 6),
                Text(error!, style: CrmTokens.body(size: 13, color: CrmTokens.red)),
              ],
            ]),
          ),
          actions: [
            if (u.recoveryEmail.isNotEmpty)
              TextButton(onPressed: () => Navigator.pop(d, ''), child: Text('Remove', style: CrmTokens.body(color: CrmTokens.red))),
            TextButton(onPressed: () => Navigator.pop(d), child: const Text('Cancel')),
            FilledButton(
              onPressed: () {
                final e = c.text.trim();
                if (!looksLikeEmail(e)) return set(() => error = 'Enter a valid email');
                if (e.toLowerCase() == u.email.toLowerCase()) return set(() => error = 'Use a different email from their login');
                Navigator.pop(d, e);
              },
              child: const Text('Save'),
            ),
          ],
        ),
      ),
    );
    c.dispose();
    if (result == null) return;
    await _run(() async {
      await setRecoveryEmail(u, result);
      await logAudit(
        area: AuditArea.team,
        action: AuditAction.edit,
        refId: u.uid,
        title: 'Secondary email ${result.isEmpty ? 'removed' : 'saved'}: ${u.display}',
        changes: [AuditChange('Secondary email', u.recoveryEmail, result.toLowerCase())],
      );
    }, result.isEmpty ? 'Secondary email removed' : 'Secondary email saved for ${u.display}');
  }

  Future<void> _restore(AppUser u) => _run(() async {
        await restoreUser(u);
        await logAudit(
          area: AuditArea.team,
          action: AuditAction.edit,
          refId: u.uid,
          title: 'User restored: ${u.display}',
          changes: [AuditChange('User', 'Deleted', 'Switched off')],
        );
      }, '${u.display} is back, switched off. Switch them on when they should log in.');

  Widget _deletedList(List<AppUser> deleted) => Padding(
        padding: const EdgeInsets.only(top: 6),
        child: CrmCard(
          padding: EdgeInsets.zero,
          child: ExpansionTile(
            title: Text('Deleted users (${deleted.length})', style: CrmTokens.body(w: FontWeight.w600)),
            children: [
              for (final u in deleted)
                ListTile(
                  dense: true,
                  title: Text(u.display, style: CrmTokens.body(w: FontWeight.w600)),
                  subtitle: Text('${u.email} · ${roleLabel(u.role)}', style: CrmTokens.body(size: 12, color: CrmTokens.muted)),
                  trailing: TextButton(onPressed: () => _restore(u), child: const Text('Restore')),
                ),
            ],
          ),
        ),
      );

  Future<void> _resetPassword(AppUser u) async {
    try {
      await sendPasswordReset(u.email);
      if (mounted) crmSnack(context, 'Password reset email sent to ${u.email}');
    } catch (e) {
      debugPrint('Password reset failed: $e');
      if (mounted) crmSnack(context, "Couldn't send the email. Try again.", error: true);
    }
  }

  /// The owner picks which parts of the app an admin may open.
  Future<void> _chooseSections(AppUser u) async {
    var all = u.sections == null;
    final picked = {...?u.sections};
    final result = await showDialog<(bool, Set<String>)>(
      context: context,
      builder: (d) => StatefulBuilder(
        builder: (d, set) => AlertDialog(
          title: Text('What can ${u.display} open?'),
          content: SizedBox(
            width: 460,
            child: SingleChildScrollView(
              child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  value: all,
                  onChanged: (v) => set(() => all = v),
                  title: const Text('Everything'),
                  subtitle: const Text('Like the owner: every page, now and when new ones are added.'),
                ),
                if (!all) ...[
                  const Divider(),
                  for (final e in appSections.entries)
                    CheckboxListTile(
                      contentPadding: EdgeInsets.zero,
                      value: picked.contains(e.key),
                      onChanged: (v) => set(() => v == true ? picked.add(e.key) : picked.remove(e.key)),
                      title: Text(e.value.split(':').first),
                      subtitle: Text(e.value.split(':').last.trim()),
                    ),
                  const SizedBox(height: 6),
                  Text('The dashboard and Settings are always there. Money, staff and delivery records '
                      'outside these sections are refused by the server too, not just hidden.',
                      style: CrmTokens.body(size: 12, color: CrmTokens.muted)),
                ],
              ]),
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(d), child: const Text('Cancel')),
            FilledButton(onPressed: () => Navigator.pop(d, (all, picked)), child: const Text('Save')),
          ],
        ),
      ),
    );
    if (result == null) return;
    final (everything, sections) = result;
    _run(() => setUserSections(u, everything ? null : sections),
        everything ? '${u.display} can open everything' : '${u.display} can open ${sections.isEmpty ? 'the dashboard only' : sections.join(', ')}');
  }

  /// Turning a booker back on counts against the plan's booker limit.
  void _switchOn(AppUser u) {
    final left = _bookersLeft;
    if (u.role == Role.booker && left != null && left <= 0) {
      crmSnack(context, 'Your plan allows ${Account.company?.maxBookers} bookers. Switch another one off first.', error: true);
      return;
    }
    _run(() => setUserActive(u, true), '${u.display} switched on');
  }

  @override
  Widget build(BuildContext context) {
    final users = _users;
    final me = FirebaseAuth.instance.currentUser?.uid;
    final left = _bookersLeft;
    Widget body;
    if (users == null) {
      body = Center(
        child: _error != null
            ? OutlinedButton(onPressed: _load, child: Text('Try again', style: CrmTokens.body(color: CrmTokens.navy)))
            : const CircularProgressIndicator(color: CrmTokens.navy),
      );
    } else {
      body = RefreshIndicator(
        onRefresh: _load,
        child: ListView(
          padding: const EdgeInsets.fromLTRB(14, 14, 14, 40),
          children: [
            PasswordRequestsCard(requests: _requests, onChanged: _load, onAddSecondary: _editRecoveryEmail),
            if (left != null)
              Text('Bookers: ${Account.company!.maxBookers - left} of ${Account.company!.maxBookers} on your plan',
                  style: CrmTokens.body(color: left <= 0 ? CrmTokens.red : CrmTokens.muted)),
            CrmSectionTitle(Account.company?.name ?? 'Your company',
                trailing: TextButton.icon(
                  onPressed: _addUser,
                  icon: const Icon(Icons.person_add_alt, size: 18, color: CrmTokens.navy),
                  label: Text('Add user', style: CrmTokens.body(color: CrmTokens.navy, w: FontWeight.w600)),
                )),
            for (final u in users.where((u) => !u.isDeleted))
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: CrmCard(
                  padding: const EdgeInsets.all(12),
                  child: Row(children: [
                    CircleAvatar(
                      radius: 18,
                      backgroundColor: u.isActive ? CrmTokens.blueBg : CrmTokens.bg,
                      child: Icon(u.isAdmin ? Icons.admin_panel_settings_outlined : Icons.person_outline,
                          size: 18, color: u.isActive ? CrmTokens.navy : CrmTokens.muted),
                    ),
                    const SizedBox(width: 12),
                    Expanded(child: _who(u, you: u.uid == me)),
                    if (!u.isActive) const CrmPill('Switched off', color: CrmTokens.red, background: CrmTokens.redBg),
                    const SizedBox(width: 8),
                    // The owner and your own account can't be changed here.
                    if (u.role == Role.owner || u.uid == me)
                      CrmPill(roleLabel(u.role), color: CrmTokens.navy, background: CrmTokens.blueBg)
                    else
                      PopupMenuButton<String>(
                        tooltip: 'Change',
                        onSelected: (v) {
                          switch (v) {
                            case 'admin':
                              _run(() => setUserRole(u, Role.admin), '${u.display} is now an admin');
                            case 'booker':
                              _run(() => setUserRole(u, Role.booker), '${u.display} is now a booker');
                            case 'access':
                              _chooseSections(u);
                            case 'reset':
                              _resetPassword(u);
                            case 'handover':
                              _handOver(u);
                            case 'off':
                              _run(() => setUserActive(u, false), '${u.display} switched off');
                            case 'on':
                              _switchOn(u);
                            case 'delete':
                              _delete(u);
                            case 'login':
                              showDialog<void>(context: context, builder: (_) => _LoginDetailsDialog(u));
                            case 'recovery':
                              _editRecoveryEmail(u);
                          }
                        },
                        itemBuilder: (_) => [
                          const PopupMenuItem(value: 'login', child: Text('View login details')),
                          if (u.role == Role.booker)
                            PopupMenuItem(
                              value: 'recovery',
                              child: Text(u.recoveryEmail.isEmpty ? 'Add secondary email…' : 'Change secondary email…'),
                            ),
                          if (u.role != Role.admin) const PopupMenuItem(value: 'admin', child: Text('Make admin')),
                          if (u.role != Role.booker) const PopupMenuItem(value: 'booker', child: Text('Make booker')),
                          if (u.role == Role.admin && (Account.user?.role == Role.owner || Account.user?.sections == null))
                            const PopupMenuItem(value: 'access', child: Text('Choose what they can open')),
                          if (u.role == Role.booker)
                            const PopupMenuItem(value: 'handover', child: Text('Hand over shops & areas…')),
                          const PopupMenuItem(value: 'reset', child: Text('Send password reset email')),
                          u.isActive
                              ? const PopupMenuItem(value: 'off', child: Text('Switch off (can\'t log in)'))
                              : const PopupMenuItem(value: 'on', child: Text('Switch on')),
                          const PopupMenuDivider(),
                          PopupMenuItem(value: 'delete', child: Text('Delete user…', style: CrmTokens.body(color: CrmTokens.red))),
                        ],
                        child: Row(mainAxisSize: MainAxisSize.min, children: [
                          CrmPill(roleLabel(u.role), color: CrmTokens.navy, background: CrmTokens.blueBg),
                          const Icon(Icons.arrow_drop_down, color: CrmTokens.muted),
                        ]),
                      ),
                  ]),
                ),
              ),
            if (users.any((u) => u.isDeleted)) _deletedList(users.where((u) => u.isDeleted).toList()),
            const SizedBox(height: 8),
            Text(
              'Add user creates the login; send the person their username, email and password yourself. '
              'Switched-off and deleted people can\'t open the app, but their past orders stay in reports.',
              style: CrmTokens.body(size: 12, color: CrmTokens.muted),
            ),
          ],
        ),
      );
    }
    return DefaultTabController(
      length: 2,
      child: Scaffold(
        backgroundColor: CrmTokens.bg,
        appBar: AppBar(
          title: Text('Users', style: CrmTokens.display(size: 18, color: AppColors.text, w: FontWeight.w600)),
          bottom: const TabBar(
            labelColor: CrmTokens.navy,
            indicatorColor: CrmTokens.navy,
            tabs: [
              Tab(icon: Icon(Icons.people_outline, size: 20), text: 'People'),
              Tab(icon: Icon(Icons.swap_horiz, size: 20), text: 'Handovers'),
            ],
          ),
        ),
        // The Handovers tab loads afresh each time it opens, so a handover just done shows there.
        body: TabBarView(children: [body, const HandoversTab()]),
      ),
    );
  }

  Widget _who(AppUser u, {bool you = false}) => Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text('${u.display}${you ? '  (you)' : ''}', style: CrmTokens.body(size: 14, w: FontWeight.w600)),
        Text(u.email, style: CrmTokens.body(size: 12, color: CrmTokens.muted)),
        if (u.recoveryEmail.isNotEmpty)
          Text('Secondary: ${u.recoveryEmail}', style: CrmTokens.body(size: 12, color: CrmTokens.muted)),
        if (u.role == Role.admin && u.sections != null)
          Text(
            u.sections!.isEmpty
                ? 'Opens: dashboard only'
                : 'Opens: ${[for (final s in appSections.keys) if (u.sections!.contains(s)) s[0].toUpperCase() + s.substring(1)].join(', ')}',
            style: CrmTokens.body(size: 12, color: AppColors.amberDark, w: FontWeight.w600),
          ),
      ]);
}

/// Users → View login details: a person's username and email, and for a booker the password last
/// saved (when they were added, or when they last logged in). Showing the password is noted in
/// the activity log.
class _LoginDetailsDialog extends StatefulWidget {
  final AppUser user;
  const _LoginDetailsDialog(this.user);

  @override
  State<_LoginDetailsDialog> createState() => _LoginDetailsDialogState();
}

class _LoginDetailsDialogState extends State<_LoginDetailsDialog> {
  late final Future<LoginDetails?> _details =
      widget.user.role == Role.booker ? loadLoginDetails(widget.user) : Future.value(null);
  bool _shown = false;
  bool _logged = false;

  AppUser get u => widget.user;

  void _show() {
    setState(() => _shown = !_shown);
    if (_shown && !_logged) {
      _logged = true;
      logAudit(
        area: AuditArea.team,
        action: AuditAction.edit,
        refId: u.uid,
        title: 'Login details viewed: ${u.display}',
        changes: [AuditChange('Password', '', 'Shown')],
      );
    }
  }

  String _message(String username, String email, String password) =>
      'Your depotOS login${Account.company?.name == null ? '' : ' for ${Account.company!.name}'}:\n'
      'Username: $username\n'
      'Email: $email\n'
      '${password.isEmpty ? '' : 'Password: $password\n'}'
      'Open the app and sign in with these details.';

  Future<void> _reset() async {
    try {
      await sendPasswordReset(u.email);
      if (mounted) crmSnack(context, 'Password reset email sent to ${u.email}');
    } catch (e) {
      debugPrint('Password reset failed: $e');
      if (mounted) crmSnack(context, "Couldn't send the email. Try again.", error: true);
    }
  }

  @override
  Widget build(BuildContext context) {
    Widget row(String label, Widget value) => Padding(
          padding: const EdgeInsets.symmetric(vertical: 5),
          child: Row(children: [
            SizedBox(width: 90, child: Text(label, style: CrmTokens.body(color: CrmTokens.muted))),
            Expanded(child: value),
          ]),
        );
    Widget text(String v) => SelectableText(v, style: CrmTokens.body(w: FontWeight.w600));

    return FutureBuilder<LoginDetails?>(
      future: _details,
      builder: (context, snap) {
        final d = snap.data;
        final loading = snap.connectionState != ConnectionState.done;
        final username = (d?.username.isNotEmpty ?? false) ? d!.username : u.name;
        final email = (d?.email.isNotEmpty ?? false) ? d!.email : u.email;
        final password = d?.password ?? '';
        final saved = d?.savedAt == null
            ? ''
            : 'Saved ${d!.savedWhen == 'login' ? 'when they last logged in' : 'when they were added'}, '
                '${DateFormat('d MMM yyyy, h:mm a').format(d.savedAt!)}.';

        Widget passwordRow;
        if (loading) {
          passwordRow = const SizedBox(height: 16, width: 16, child: CircularProgressIndicator(strokeWidth: 2));
        } else if (snap.hasError) {
          passwordRow = Text("Couldn't load it. Check your connection.", style: CrmTokens.body(color: CrmTokens.red));
        } else if (u.role != Role.booker) {
          passwordRow = Text('Not kept for admins. Send them a reset email.', style: CrmTokens.body(color: CrmTokens.muted));
        } else if (password.isEmpty) {
          passwordRow = Text('Not saved yet: it is saved the next time they log in. Or send a reset email.',
              style: CrmTokens.body(color: CrmTokens.muted));
        } else {
          passwordRow = Row(children: [
            Expanded(child: _shown ? text(password) : Text('••••••••', style: CrmTokens.body(w: FontWeight.w600))),
            IconButton(
              tooltip: _shown ? 'Hide' : 'Show',
              onPressed: _show,
              icon: Icon(_shown ? Icons.visibility_off_outlined : Icons.visibility_outlined, size: 20),
            ),
          ]);
        }

        return AlertDialog(
          title: Text('Login details: ${u.display}', style: CrmTokens.display(size: 17)),
          content: SizedBox(
            width: 420,
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
              row('Username', text(username)),
              row('Email', text(email)),
              row('Password', passwordRow),
              row('Role', text(roleLabel(u.role))),
              if (saved.isNotEmpty) ...[
                const SizedBox(height: 6),
                Text(saved, style: CrmTokens.body(size: 12, color: CrmTokens.muted)),
              ],
              const SizedBox(height: 6),
              Text('Showing the password is noted in the activity log.',
                  style: CrmTokens.body(size: 12, color: CrmTokens.muted)),
            ]),
          ),
          actions: [
            TextButton(onPressed: _reset, child: const Text('Send reset email')),
            TextButton.icon(
              onPressed: loading
                  ? null
                  : () async {
                      if (password.isNotEmpty && !_logged) {
                        _logged = true;
                        logAudit(
                          area: AuditArea.team,
                          action: AuditAction.edit,
                          refId: u.uid,
                          title: 'Login details viewed: ${u.display}',
                          changes: [AuditChange('Password', '', 'Copied')],
                        );
                      }
                      await Clipboard.setData(ClipboardData(text: _message(username, email, password)));
                      if (context.mounted) crmSnack(context, 'Copied. Paste it into WhatsApp or SMS.');
                    },
              icon: const Icon(Icons.copy, size: 18),
              label: const Text('Copy details'),
            ),
            FilledButton(onPressed: () => Navigator.pop(context), child: const Text('Close')),
          ],
        );
      },
    );
  }
}
