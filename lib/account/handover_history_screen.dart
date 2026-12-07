// Settings → Users → Handover history: each handover done so far, the areas that should have gone
// with it, and a button to give the new booker any that didn't arrive.
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../crm/crm_ui.dart';
import '../ui/app_theme.dart';
import 'account.dart';
import 'handover.dart';

class HandoverHistoryScreen extends StatefulWidget {
  const HandoverHistoryScreen({super.key});

  @override
  State<HandoverHistoryScreen> createState() => _HandoverHistoryScreenState();
}

class _HandoverHistoryScreenState extends State<HandoverHistoryScreen> {
  List<PastHandover>? _list;
  List<AppUser> _bookers = const [];
  Object? _error;
  final Map<int, AppUser> _picked = {}; // receiver chosen by hand, when the record's name matches nobody
  final Set<int> _busy = {};

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => _error = null);
    try {
      final users = await loadCompanyUsers(fresh: true);
      final list = await loadPastHandovers(users);
      if (!mounted) return;
      setState(() {
        _list = list;
        _bookers = users.where((u) => u.role == Role.booker && u.isActive).toList();
        _picked.clear();
      });
    } catch (e) {
      debugPrint('Loading handovers failed: $e');
      if (mounted) setState(() => _error = e);
    }
  }

  Future<void> _give(int i, PastHandover h, AppUser to) async {
    final areas = to.uid == h.to?.uid ? h.missing : h.areas;
    setState(() => _busy.add(i));
    try {
      final added = await giveAreas(to, areas, fromName: h.fromName);
      if (!mounted) return;
      crmSnack(context, added == 0 ? '${to.display} already has these areas' : '${to.display} now has $added more area${added == 1 ? '' : 's'}');
      await _load();
    } catch (e) {
      debugPrint('Giving areas failed: $e');
      if (mounted) crmSnack(context, "Couldn't save. Check your connection and try again.", error: true);
    } finally {
      if (mounted) setState(() => _busy.remove(i));
    }
  }

  @override
  Widget build(BuildContext context) {
    final list = _list;
    return Scaffold(
      backgroundColor: AppColors.bg,
      appBar: AppBar(
        title: Text('Handover history', style: CrmTokens.display(size: 18, color: AppColors.text, w: FontWeight.w600)),
        actions: [IconButton(onPressed: _load, icon: const Icon(Icons.refresh))],
      ),
      body: list == null
          ? Center(
              child: _error != null
                  ? OutlinedButton(onPressed: _load, child: Text('Try again', style: CrmTokens.body(color: CrmTokens.navy)))
                  : const CircularProgressIndicator(color: CrmTokens.navy),
            )
          : list.isEmpty
              ? Center(child: Text('No handovers yet', style: CrmTokens.body(color: CrmTokens.muted)))
              : RefreshIndicator(
                  onRefresh: _load,
                  child: ListView.separated(
                    padding: const EdgeInsets.all(16),
                    itemCount: list.length,
                    separatorBuilder: (_, __) => const SizedBox(height: 10),
                    itemBuilder: (_, i) => _card(i, list[i]),
                  ),
                ),
    );
  }

  Widget _card(int i, PastHandover h) {
    final to = _picked[i] ?? h.to;
    final missing = to == null ? const <String>[] : (to.uid == h.to?.uid ? h.missing : h.areas);
    Widget chips(List<String> names, {Color? color}) => names.isEmpty
        ? Text('none', style: CrmTokens.body(size: 12, color: CrmTokens.muted))
        : Wrap(spacing: 6, runSpacing: 6, children: [
            for (final a in names)
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                decoration: BoxDecoration(
                  color: color ?? CrmTokens.bg,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: CrmTokens.border),
                ),
                child: Text(a, style: CrmTokens.body(size: 12)),
              ),
          ]);

    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(AppRadius.card),
        border: Border.all(color: CrmTokens.border),
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Expanded(
            child: Text('${h.fromName}  →  ${to?.display ?? h.toName}',
                style: CrmTokens.body(size: 15, w: FontWeight.w700)),
          ),
          if (h.at != null) Text(DateFormat('d MMM yyyy').format(h.at!), style: CrmTokens.body(size: 12, color: CrmTokens.muted)),
        ]),
        const SizedBox(height: 10),
        Text("${h.fromName}'s areas", style: CrmTokens.body(size: 12, color: CrmTokens.muted)),
        const SizedBox(height: 4),
        chips(h.areas),
        const SizedBox(height: 10),
        if (to == null) ...[
          Text('No booker named "${h.toName}" was found. Who took over?',
              style: CrmTokens.body(size: 12, color: CrmTokens.red)),
          const SizedBox(height: 6),
          DropdownButton<AppUser>(
            isExpanded: true,
            hint: const Text('Choose booker'),
            value: null,
            items: [for (final b in _bookers) DropdownMenuItem(value: b, child: Text(b.display))],
            onChanged: (b) {
              if (b != null) setState(() => _picked[i] = b);
            },
          ),
        ] else ...[
          Text('${to.display} has now', style: CrmTokens.body(size: 12, color: CrmTokens.muted)),
          const SizedBox(height: 4),
          chips(to.uid == h.to?.uid ? h.toAreas : const []),
          const SizedBox(height: 12),
          if (h.areas.isEmpty)
            Text('No areas were recorded for ${h.fromName}. Allocate them in Allocate Areas.',
                style: CrmTokens.body(size: 12, color: CrmTokens.muted))
          else if (missing.isEmpty)
            Row(children: [
              const Icon(Icons.check_circle, size: 18, color: CrmTokens.green),
              const SizedBox(width: 6),
              Text('${to.display} has all of these areas', style: CrmTokens.body(size: 13, color: CrmTokens.green)),
            ])
          else
            SizedBox(
              width: double.infinity,
              child: ElevatedButton.icon(
                style: ElevatedButton.styleFrom(backgroundColor: CrmTokens.amber, elevation: 0),
                onPressed: _busy.contains(i) ? null : () => _give(i, h, to),
                icon: _busy.contains(i)
                    ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
                    : const Icon(Icons.add_location_alt_outlined, color: CrmTokens.navyDark),
                label: Text('Give ${missing.length} area${missing.length == 1 ? '' : 's'} to ${to.display}',
                    style: CrmTokens.body(color: CrmTokens.navyDark, w: FontWeight.w700)),
              ),
            ),
        ],
      ]),
    );
  }
}
