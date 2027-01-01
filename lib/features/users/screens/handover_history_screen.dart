// Settings → Users → Handovers: every handover done so far, and changing one after it's done —
// moving the work to another booker, giving it back, or changing which areas came with it.
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import 'package:an_agency/core/ui/crm_ui.dart';
import 'package:an_agency/core/account/account.dart';
import 'package:an_agency/features/users/data/handover.dart';
import 'package:an_agency/core/providers/shared_lists.dart';

class HandoversTab extends StatefulWidget {
  const HandoversTab({super.key});

  @override
  State<HandoversTab> createState() => _HandoversTabState();
}

class _HandoversTabState extends State<HandoversTab> {
  List<HandoverRecord>? _list;
  List<AppUser> _users = const [];
  Object? _error;
  String? _busy; // the record being changed

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => _error = null);
    try {
      final users = await loadCompanyUsers(fresh: true);
      final list = await loadHandoverHistory(users);
      if (!mounted) return;
      setState(() {
        _users = users;
        _list = list;
      });
    } catch (e) {
      debugPrint('Loading handovers failed: $e');
      if (mounted) setState(() => _error = e);
    }
  }

  AppUser? _user(String uid) {
    if (uid.isEmpty) return null;
    for (final u in _users) {
      if (u.uid == uid) return u;
    }
    return null;
  }

  /// A person's name, with their email when someone else has the same name.
  String _label(AppUser u) {
    final n = u.display.trim().toLowerCase();
    final twins = _users.where((o) => o.display.trim().toLowerCase() == n).length;
    return twins > 1 ? '${u.display} (${u.email})' : u.display;
  }

  String _keyOf(HandoverRecord r) => r.saved ? r.id : 'log:${r.auditId}';

  Future<void> _run(HandoverRecord r, Future<String> Function() action) async {
    setState(() => _busy = _keyOf(r));
    try {
      final done = await action();
      if (mounted) crmSnack(context, done);
      await _load();
    } catch (e) {
      debugPrint('Changing the handover failed: $e');
      if (mounted) crmSnack(context, "Couldn't save. Check your connection and try again.", error: true);
    } finally {
      if (mounted) setState(() => _busy = null);
    }
  }

  // ------------------------------------------------------------------ dialogs

  Future<AppUser?> _pickBooker(String title, String note, {String exclude = '', String preselect = ''}) {
    final bookers = [
      for (final u in _users)
        if (u.role == Role.booker && u.isActive && u.uid != exclude) u,
    ];
    AppUser? picked = bookers.where((u) => u.uid == preselect).firstOrNull;
    return showDialog<AppUser>(
      context: context,
      builder: (d) => StatefulBuilder(
        builder: (d, set) => AlertDialog(
          title: Text(title, style: CrmTokens.display(size: 17)),
          content: SizedBox(
            width: 420,
            child: bookers.isEmpty
                ? Text('No other active booker. Add one in People first.', style: CrmTokens.body())
                : SingleChildScrollView(
                    child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
                      if (note.isNotEmpty) ...[
                        Text(note, style: CrmTokens.body(size: 13, color: CrmTokens.muted)),
                        const SizedBox(height: 8),
                      ],
                      RadioGroup<String>(
                        groupValue: picked?.uid,
                        onChanged: (v) => set(() => picked = bookers.firstWhere((u) => u.uid == v)),
                        child: Column(children: [
                          for (final u in bookers)
                            RadioListTile<String>(
                              contentPadding: EdgeInsets.zero,
                              value: u.uid,
                              title: Text(u.display, style: CrmTokens.body(w: FontWeight.w600)),
                              subtitle: Text(u.email, style: CrmTokens.body(size: 12, color: CrmTokens.muted)),
                            ),
                        ]),
                      ),
                    ]),
                  ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(d), child: const Text('Cancel')),
            FilledButton(onPressed: picked == null ? null : () => Navigator.pop(d, picked), child: const Text('Continue')),
          ],
        ),
      ),
    );
  }

  Future<bool> _confirm(String title, String text, String button) async =>
      await showDialog<bool>(
        context: context,
        builder: (d) => AlertDialog(
          title: Text(title, style: CrmTokens.display(size: 17)),
          content: Text(text, style: CrmTokens.body()),
          actions: [
            TextButton(onPressed: () => Navigator.pop(d, false), child: const Text('Cancel')),
            FilledButton(onPressed: () => Navigator.pop(d, true), child: Text(button)),
          ],
        ),
      ) ==
      true;

  String _holderName(HandoverRecord r) {
    final u = _user(r.toUid);
    return u == null ? r.toName : _label(u);
  }

  Future<void> _changeBooker(HandoverRecord r) async {
    final to = await _pickBooker('Who should have this work?',
        "${r.fromName}'s shops and areas from this handover move from ${_holderName(r)} to the booker you choose.",
        exclude: r.toUid);
    if (to == null || !mounted) return;
    if (!await _confirm('Move the work?',
        'Move ${r.shopCount} shop${r.shopCount == 1 ? '' : 's'} and ${r.areas.length} area${r.areas.length == 1 ? '' : 's'} '
            'from ${_holderName(r)} to ${_label(to)}? Past invoices stay with whoever made them.',
        'Move')) {
      return;
    }
    await _run(r, () async {
      final moved = await changeHandoverHolder(r, to);
      return '${_label(to)} now has $moved shop${moved == 1 ? '' : 's'} and ${r.areas.length} area${r.areas.length == 1 ? '' : 's'} from this handover';
    });
  }

  Future<void> _giveBack(HandoverRecord r) async {
    final from = _user(r.fromUid);
    if (from == null) return;
    if (!await _confirm('Give it back to ${_label(from)}?',
        'The ${r.shopCount} shop${r.shopCount == 1 ? '' : 's'} and ${r.areas.length} area${r.areas.length == 1 ? '' : 's'} '
            'go back from ${_holderName(r)} to ${_label(from)}.'
            '${from.isActive ? '' : ' ${from.display} is switched off: switch them on in People so they can log in.'}',
        'Give back')) {
      return;
    }
    await _run(r, () async {
      final moved = await changeHandoverHolder(r, from);
      return '${_label(from)} has $moved shop${moved == 1 ? '' : 's'} back';
    });
  }

  Future<void> _editAreas(HandoverRecord r) async {
    final holder = _user(r.toUid);
    if (holder == null) {
      crmSnack(context, '${r.toName} was not found. Move the work to a booker first.', error: true);
      return;
    }
    var all = <String>[];
    try {
      all = [for (final d in await sharedDocs(areasList)) '${d.data()['name'] ?? ''}'];
    } catch (_) {}
    all = mergeNames(r.areas, all)..sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));
    final picked = {for (final a in r.areas) a.toLowerCase()};
    var search = '';
    if (!mounted) return;
    final result = await showDialog<List<String>>(
      context: context,
      builder: (d) => StatefulBuilder(builder: (d, set) {
        final shown = [for (final a in all) if (a.toLowerCase().contains(search)) a];
        return AlertDialog(
          title: Text('Areas with this handover', style: CrmTokens.display(size: 17)),
          content: SizedBox(
            width: 440,
            height: 460,
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('Ticked areas are on ${_label(holder)}\'s list. Untick to take one off them.',
                  style: CrmTokens.body(size: 13, color: CrmTokens.muted)),
              const SizedBox(height: 8),
              TextField(
                decoration: const InputDecoration(prefixIcon: Icon(Icons.search), hintText: 'Search areas', isDense: true),
                onChanged: (v) => set(() => search = v.trim().toLowerCase()),
              ),
              const SizedBox(height: 6),
              Text('${picked.length} ticked', style: CrmTokens.body(size: 12, color: CrmTokens.muted)),
              Expanded(
                child: ListView(children: [
                  for (final a in shown)
                    CheckboxListTile(
                      dense: true,
                      contentPadding: EdgeInsets.zero,
                      value: picked.contains(a.toLowerCase()),
                      onChanged: (v) => set(() => v == true ? picked.add(a.toLowerCase()) : picked.remove(a.toLowerCase())),
                      title: Text(a, style: CrmTokens.body(size: 13)),
                    ),
                ]),
              ),
            ]),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(d), child: const Text('Cancel')),
            FilledButton(
              onPressed: () => Navigator.pop(d, [for (final a in all) if (picked.contains(a.toLowerCase())) a]),
              child: const Text('Save'),
            ),
          ],
        );
      }),
    );
    if (result == null) return;
    await _run(r, () async {
      await editHandoverAreas(r, holder, result);
      return 'Areas saved for ${_label(holder)}';
    });
  }

  Future<void> _addToHistory(HandoverRecord r) async {
    final to = await _pickBooker(
      'Who has this work now?',
      'This handover is only in the activity log. Choose the booker who has ${r.fromName}\'s shops now; '
          'after that you can change it here.',
      preselect: r.toUid,
    );
    if (to == null) return;
    await _run(r, () async {
      final saved = await addToHistory(r, to);
      return 'Added: ${saved.shopCount} shop${saved.shopCount == 1 ? '' : 's'} found with ${_label(to)}';
    });
  }

  // ------------------------------------------------------------------ list

  @override
  Widget build(BuildContext context) {
    final list = _list;
    if (list == null) {
      return Center(
        child: _error != null
            ? OutlinedButton(onPressed: _load, child: Text('Try again', style: CrmTokens.body(color: CrmTokens.navy)))
            : const CircularProgressIndicator(color: CrmTokens.navy),
      );
    }
    return RefreshIndicator(
      onRefresh: _load,
      child: list.isEmpty
          ? ListView(children: [
              const SizedBox(height: 120),
              Center(child: Text('No handovers yet', style: CrmTokens.body(color: CrmTokens.muted))),
            ])
          : ListView.separated(
              padding: const EdgeInsets.fromLTRB(14, 14, 14, 40),
              itemCount: list.length + 1,
              separatorBuilder: (_, _) => const SizedBox(height: 10),
              itemBuilder: (_, i) => i == 0
                  ? Text(
                      'Every handover, newest first. Change who has the work, give it back, or change its areas. '
                      'Past invoices always stay with the booker who made them.',
                      style: CrmTokens.body(size: 12, color: CrmTokens.muted))
                  : _card(list[i - 1]),
            ),
    );
  }

  Widget _card(HandoverRecord r) {
    final busy = _busy == _keyOf(r);
    final from = _user(r.fromUid);
    final fromLabel = from == null ? r.fromName : _label(from);
    final date = r.at == null ? '' : DateFormat('d MMM yyyy, h:mm a').format(r.at!);
    final counts = [
      if (r.shopCount > 0 || r.saved) '${r.shopCount} shop${r.shopCount == 1 ? '' : 's'}',
      '${r.areas.length} area${r.areas.length == 1 ? '' : 's'}',
      if (r.followUps > 0) '${r.followUps} follow-up${r.followUps == 1 ? '' : 's'}',
    ].join(' · ');

    return CrmCard(
      padding: const EdgeInsets.all(14),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Expanded(
            child: Text('$fromLabel  →  ${_holderName(r)}', style: CrmTokens.body(size: 15, w: FontWeight.w700)),
          ),
          if (r.undone) const CrmPill('Given back', color: CrmTokens.green, background: CrmTokens.greenBg),
          if (!r.saved) const CrmPill('Activity log only', color: CrmTokens.navyDark, background: CrmTokens.amberBg),
        ]),
        const SizedBox(height: 4),
        Text([if (date.isNotEmpty) date, if (r.byName.isNotEmpty) 'by ${r.byName}'].join('  ·  '),
            style: CrmTokens.body(size: 12, color: CrmTokens.muted)),
        if (r.toUid.isEmpty) ...[
          const SizedBox(height: 4),
          Text('More than one booker (or none) is named "${r.toName}". Choose who has it when you add it.',
              style: CrmTokens.body(size: 12, color: CrmTokens.red)),
        ],
        const SizedBox(height: 8),
        Text(counts, style: CrmTokens.body(size: 13, w: FontWeight.w600)),
        const SizedBox(height: 6),
        if (r.areas.isEmpty)
          Text('No areas recorded', style: CrmTokens.body(size: 12, color: CrmTokens.muted))
        else
          Wrap(spacing: 6, runSpacing: 6, children: [
            for (final a in r.areas) CrmPill(a, color: CrmTokens.textDark, background: CrmTokens.bg),
          ]),
        if (r.edits.isNotEmpty) ...[
          const SizedBox(height: 10),
          Text('Changes', style: CrmTokens.body(size: 12, color: CrmTokens.muted, w: FontWeight.w600)),
          for (final e in r.edits)
            Padding(
              padding: const EdgeInsets.only(top: 3),
              child: Text(
                [
                  if (e.at != null) DateFormat('d MMM, h:mm a').format(e.at!),
                  if (e.byName.isNotEmpty) e.byName,
                  e.what,
                ].join('  ·  '),
                style: CrmTokens.body(size: 12),
              ),
            ),
        ],
        const SizedBox(height: 10),
        if (busy)
          const LinearProgressIndicator(color: CrmTokens.navy)
        else if (!r.saved)
          Align(
            alignment: Alignment.centerLeft,
            child: OutlinedButton.icon(
              onPressed: () => _addToHistory(r),
              icon: const Icon(Icons.playlist_add, size: 18),
              label: const Text('Add to history to edit'),
            ),
          )
        else
          Wrap(spacing: 8, runSpacing: 6, children: [
            OutlinedButton.icon(
              onPressed: () => _changeBooker(r),
              icon: const Icon(Icons.swap_horiz, size: 18),
              label: const Text('Change booker'),
            ),
            OutlinedButton.icon(
              onPressed: () => _editAreas(r),
              icon: const Icon(Icons.edit_location_alt_outlined, size: 18),
              label: const Text('Edit areas'),
            ),
            if (from != null && r.toUid != r.fromUid)
              OutlinedButton.icon(
                onPressed: () => _giveBack(r),
                icon: const Icon(Icons.undo, size: 18),
                label: Text('Give back to ${from.display}'),
              ),
          ]),
      ]),
    );
  }
}
