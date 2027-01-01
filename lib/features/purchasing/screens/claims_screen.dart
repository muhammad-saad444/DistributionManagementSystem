// Purchases → Claims: what principals owe us back (scheme free goods, damaged / expired goods,
// discounts), what they have given against it, and what is still to come.
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import 'package:an_agency/core/ui/crm_ui.dart';
import 'package:an_agency/core/ui/app_theme.dart';
import 'package:an_agency/features/purchasing/data/claims_data.dart';
import 'package:an_agency/features/inventory/data/inventory_data.dart';

String _qty(num v) => v == v.roundToDouble() ? v.toInt().toString() : v.toStringAsFixed(2);

Widget _tag(String text, Color color, [IconData? icon]) => Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
      decoration: BoxDecoration(color: color.withValues(alpha: 0.1), borderRadius: BorderRadius.circular(8)),
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        if (icon != null) ...[Icon(icon, size: 11, color: color), const SizedBox(width: 3)],
        Text(text, style: CrmTokens.body(size: 10, color: color, w: FontWeight.w700)),
      ]),
    );

(Color, IconData) _statusLook(Claim c) => switch (c.status) {
      'Received' => (CrmTokens.green, Icons.check_circle_outline),
      'Closed short' => (CrmTokens.muted, Icons.block),
      'Part received' => (CrmTokens.amber, Icons.timelapse),
      _ => (CrmTokens.red, Icons.schedule),
    };

String _period(Claim c) {
  if (c.from == null || c.to == null) return '';
  final f = DateFormat('dd MMM');
  return c.from!.year == c.to!.year
      ? '${f.format(c.from!)} – ${crmDay.format(c.to!)}'
      : '${crmDay.format(c.from!)} – ${crmDay.format(c.to!)}';
}

class ClaimsTab extends StatefulWidget {
  final PayablesBook book;
  final VoidCallback onChanged; // a claim adjusted against our account changes supplier balances
  const ClaimsTab({super.key, required this.book, required this.onChanged});

  @override
  State<ClaimsTab> createState() => _ClaimsTabState();
}

class _ClaimsTabState extends State<ClaimsTab> {
  List<Claim>? _claims;
  Object? _error;
  String _show = 'Open';

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final c = await loadClaims();
      if (mounted) setState(() => (_claims = c, _error = null));
      _loadUnclaimed(c);
    } catch (e) {
      debugPrint('Claims: loading failed: $e');
      if (mounted) setState(() => _error = e);
    }
  }

  List<Unclaimed>? _unclaimed;
  bool _unclaimedFailed = false;

  /// What could be claimed but isn't yet (reads recent sales, so it comes in after the list).
  Future<void> _loadUnclaimed(List<Claim> claims) async {
    try {
      final u = await loadUnclaimed(widget.book.suppliers, claims);
      if (mounted) setState(() => (_unclaimed = u, _unclaimedFailed = false));
    } catch (e) {
      debugPrint('Claims: working out unclaimed failed: $e');
      if (mounted) setState(() => _unclaimedFailed = true);
    }
  }

  Future<void> _lodge(Unclaimed u) async {
    final saved = await Navigator.push<bool>(
      context,
      MaterialPageRoute(
        builder: (_) => ClaimFormScreen(
          suppliers: widget.book.suppliers,
          claims: _claims ?? const [],
          supplier: u.supplier,
          kind: u.kind,
          from: u.from,
          to: u.to,
        ),
      ),
    );
    if (saved == true) _changed();
  }

  Widget _unclaimedSection() {
    final u = _unclaimed;
    if (_unclaimedFailed) return const SizedBox.shrink();
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      CrmSectionTitle('Not claimed yet',
          trailing: u == null ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2, color: CrmTokens.navy)) : null),
      if (u != null && u.isEmpty)
        Text('Nothing waiting: every free good and damaged return so far is in a claim.',
            style: CrmTokens.body(size: 12, color: CrmTokens.muted)),
      if (u != null)
        for (final x in u)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: CrmCard(
              padding: const EdgeInsets.fromLTRB(12, 10, 8, 10),
              child: Row(children: [
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(x.supplier.name, style: CrmTokens.body(size: 14, w: FontWeight.w600)),
                    Text(
                      '${x.kind.label}  ·  ${_qty(x.units)} units since ${crmDay.format(x.from)}',
                      style: CrmTokens.body(size: 12, color: CrmTokens.muted),
                    ),
                  ]),
                ),
                Text(crmRs(x.amount), style: CrmTokens.body(size: 14, w: FontWeight.w700, color: AppColors.amberDark)),
                const SizedBox(width: 6),
                TextButton(onPressed: () => _lodge(x), child: const Text('Claim')),
              ]),
            ),
          ),
    ]);
  }

  void _changed() {
    _load();
    widget.onChanged();
  }

  Future<void> _new() async {
    final saved = await Navigator.push<bool>(
      context,
      MaterialPageRoute(builder: (_) => ClaimFormScreen(suppliers: widget.book.suppliers, claims: _claims ?? const [])),
    );
    if (saved == true) _changed();
  }

  @override
  Widget build(BuildContext context) {
    final claims = _claims;
    if (claims == null) {
      if (_error != null) {
        return Center(
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            const CrmEmpty(icon: Icons.cloud_off, text: "Couldn't load claims. You need Accounts or Stock access."),
            OutlinedButton(onPressed: _load, child: Text('Try again', style: CrmTokens.body(color: CrmTokens.navy))),
          ]),
        );
      }
      return const Center(child: CircularProgressIndicator(color: CrmTokens.navy));
    }
    final open = claims.where((c) => !c.isClosed).toList();
    final year = DateTime(DateTime.now().year);
    final receivedThisYear = claims.fold<num>(
        0, (t, c) => t + c.settlements.where((s) => !s.date.isBefore(year)).fold<num>(0, (u, s) => u + s.amount));
    final shown = claims.where((c) => switch (_show) {
          'Open' => !c.isClosed,
          'Received' => c.status == 'Received',
          'Closed short' => c.status == 'Closed short',
          _ => true,
        });

    // What is still due, per supplier, biggest first.
    final bySupplier = <String, num>{};
    for (final c in open) {
      bySupplier[c.supplierName] = (bySupplier[c.supplierName] ?? 0) + c.due;
    }
    final dueList = bySupplier.entries.toList()..sort((a, b) => b.value.compareTo(a.value));

    return RefreshIndicator(
      onRefresh: _load,
      child: ListView(
        padding: const EdgeInsets.fromLTRB(14, 14, 14, 96),
        children: [
          Row(children: [
            Expanded(
              child: CrmStat(
                label: 'Due from principals',
                value: crmRs(open.fold<num>(0, (t, c) => t + c.due)),
                color: open.isEmpty ? CrmTokens.green : CrmTokens.amber,
              ),
            ),
            const SizedBox(width: 8),
            Expanded(child: CrmStat(label: 'Open claims', value: '${open.length}')),
            const SizedBox(width: 8),
            Expanded(child: CrmStat(label: 'Received this year', value: crmRs(receivedThisYear), color: CrmTokens.green)),
          ]),
          const SizedBox(height: 10),
          Align(
            alignment: Alignment.centerLeft,
            child: ElevatedButton.icon(
              style: ElevatedButton.styleFrom(backgroundColor: CrmTokens.navy, elevation: 0),
              onPressed: _new,
              icon: const Icon(Icons.add, color: Colors.white, size: 18),
              label: Text('New claim', style: CrmTokens.body(color: Colors.white, w: FontWeight.w600)),
            ),
          ),
          _unclaimedSection(),
          if (dueList.length > 1) ...[
            const CrmSectionTitle('Still due, by principal'),
            CrmCard(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
              child: Column(children: [
                for (final e in dueList)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 5),
                    child: Row(children: [
                      Expanded(child: Text(e.key, style: CrmTokens.body(w: FontWeight.w600))),
                      Text(crmRs(e.value), style: CrmTokens.body(w: FontWeight.w700, color: CrmTokens.amber)),
                    ]),
                  ),
              ]),
            ),
          ],
          const SizedBox(height: 10),
          Wrap(spacing: 6, runSpacing: 6, children: [
            for (final (label, count) in [
              ('Open', open.length),
              ('Received', claims.where((c) => c.status == 'Received').length),
              ('Closed short', claims.where((c) => c.status == 'Closed short').length),
              ('All', claims.length),
            ])
              ChoiceChip(
                label: Text('$label ($count)',
                    style: CrmTokens.body(size: 12, w: FontWeight.w600, color: _show == label ? Colors.white : CrmTokens.navy)),
                selected: _show == label,
                selectedColor: CrmTokens.navy,
                backgroundColor: Colors.white,
                showCheckmark: false,
                side: const BorderSide(color: CrmTokens.border),
                onSelected: (_) => setState(() => _show = label),
              ),
          ]),
          const CrmSectionTitle('Claims'),
          if (claims.isEmpty)
            const CrmEmpty(
              icon: Icons.request_quote_outlined,
              text: 'No claims yet. Lodge one for the free goods you gave under a scheme, or for damaged and expired goods taken back from shops.',
            )
          else if (shown.isEmpty)
            CrmEmpty(icon: Icons.task_alt, text: 'Nothing under $_show.')
          else
            for (final c in shown)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: _ClaimTile(claim: c, onTap: () => showClaim(context, c, onChanged: _changed)),
              ),
        ],
      ),
    );
  }
}

class _ClaimTile extends StatelessWidget {
  final Claim claim;
  final VoidCallback onTap;
  const _ClaimTile({required this.claim, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final c = claim;
    final (color, icon) = _statusLook(c);
    return CrmCard(
      onTap: onTap,
      padding: const EdgeInsets.all(12),
      child: Row(children: [
        CircleAvatar(
          radius: 18,
          backgroundColor: CrmTokens.amberBg,
          child: Icon(c.kind == ClaimKind.damage ? Icons.broken_image_outlined : Icons.request_quote_outlined,
              size: 18, color: AppColors.amberDark),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(c.supplierName, style: CrmTokens.body(size: 14, w: FontWeight.w600)),
            const SizedBox(height: 2),
            Text(
              [c.title, if (_period(c).isNotEmpty) _period(c) else crmDay.format(c.date), if (c.ref.isNotEmpty) 'Ref ${c.ref}']
                  .join('  ·  '),
              style: CrmTokens.body(size: 12, color: CrmTokens.muted),
            ),
          ]),
        ),
        Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
          Text(crmRs(c.amount), style: CrmTokens.body(size: 14, w: FontWeight.w700, color: CrmTokens.navy)),
          const SizedBox(height: 3),
          _tag(c.status == 'Part received' ? '${crmRs(c.due)} due' : c.status, color, icon),
        ]),
      ]),
    );
  }
}

// -----------------------------------------------------------------------------
// One claim
// -----------------------------------------------------------------------------

Future<void> showClaim(BuildContext context, Claim c, {required VoidCallback onChanged}) async {
  final (color, _) = _statusLook(c);
  Future<void> run(BuildContext ctx, Future<void> Function() action, String done) async {
    final messenger = ScaffoldMessenger.of(context);
    try {
      await action();
      if (ctx.mounted) Navigator.pop(ctx);
      messenger.showSnackBar(SnackBar(content: Text(done)));
      onChanged();
    } catch (e) {
      messenger.showSnackBar(SnackBar(content: Text("Couldn't save. ($e)")));
    }
  }

  await showModalBottomSheet(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.white,
    shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(16))),
    builder: (ctx) => SafeArea(
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: MediaQuery.of(ctx).size.height * 0.88),
        child: ListView(
          shrinkWrap: true,
          padding: const EdgeInsets.all(18),
          children: [
            Text('${c.title} claim', style: CrmTokens.display(size: 17)),
            const SizedBox(height: 4),
            Text(
              [
                c.supplierName,
                if (_period(c).isNotEmpty) 'for ${_period(c)}',
                'lodged ${crmDay.format(c.date)}',
                if (c.ref.isNotEmpty) 'Ref ${c.ref}',
              ].join('  ·  '),
              style: CrmTokens.body(size: 12, color: CrmTokens.muted),
            ),
            const SizedBox(height: 12),
            for (final l in c.lines)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 4),
                child: Row(children: [
                  Expanded(child: Text(l.product, style: CrmTokens.body(w: FontWeight.w600))),
                  Text('${_qty(l.qty)} × ${crmRs(l.rate)}', style: CrmTokens.body(color: CrmTokens.muted)),
                  const SizedBox(width: 12),
                  SizedBox(width: 100, child: Text(crmRs(l.amount), textAlign: TextAlign.right, style: CrmTokens.body(w: FontWeight.w600))),
                ]),
              ),
            if (c.lines.isNotEmpty) const Divider(height: 20),
            Row(children: [
              Expanded(child: Text('Claimed', style: CrmTokens.body(w: FontWeight.w700))),
              Text(crmRs(c.amount), style: CrmTokens.display(size: 16, color: CrmTokens.navy)),
            ]),
            if (c.note.isNotEmpty) ...[
              const SizedBox(height: 8),
              Text(c.note, style: CrmTokens.body(color: CrmTokens.muted)),
            ],
            const SizedBox(height: 12),
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(color: color.withValues(alpha: 0.1), borderRadius: BorderRadius.circular(10)),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(
                  c.isClosed
                      ? (c.writtenOff >= 1 ? 'Closed: ${crmRs(c.writtenOff)} written off' : 'Received in full')
                      : '${crmRs(c.due)} still to come from ${c.supplierName}',
                  style: CrmTokens.body(w: FontWeight.w700),
                ),
                if (c.received >= 1) Text('Received so far ${crmRs(c.received)} of ${crmRs(c.amount)}', style: CrmTokens.body(size: 12)),
                if (c.writeOffReason.isNotEmpty) Text('Why: ${c.writeOffReason}', style: CrmTokens.body(size: 12)),
              ]),
            ),
            if (c.settlements.isNotEmpty) ...[
              const SizedBox(height: 10),
              Text('What they gave', style: CrmTokens.body(size: 12, color: CrmTokens.muted, w: FontWeight.w700)),
              for (final (i, s) in c.settlements.indexed)
                ListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  leading: Icon(s.adjusted ? Icons.swap_horiz : Icons.payments_outlined, color: CrmTokens.green),
                  title: Text('${crmRs(s.amount)}  ·  ${crmDay.format(s.date)}', style: CrmTokens.body(w: FontWeight.w600)),
                  subtitle: Text(
                    [s.adjusted ? 'Adjusted against what we owe them' : s.how, s.reference, s.note].where((x) => x.isNotEmpty).join('  ·  '),
                    style: CrmTokens.body(size: 12, color: CrmTokens.muted),
                  ),
                  trailing: IconButton(
                    tooltip: 'Remove (recorded by mistake)',
                    icon: const Icon(Icons.close, size: 18, color: CrmTokens.muted),
                    onPressed: () async {
                      final ok = await _confirm(ctx, 'Remove this receipt?',
                          '${crmRs(s.amount)} on ${crmDay.format(s.date)} will no longer count against the claim.');
                      if (ok && ctx.mounted) await run(ctx, () => removeClaimSettlement(c, i), 'Receipt removed');
                    },
                  ),
                ),
            ],
            const SizedBox(height: 14),
            if (!c.isClosed) ...[
              SizedBox(
                width: double.infinity,
                child: ElevatedButton.icon(
                  style: ElevatedButton.styleFrom(backgroundColor: CrmTokens.amber, elevation: 0, padding: const EdgeInsets.symmetric(vertical: 12)),
                  onPressed: () async {
                    final s = await _askSettlement(ctx, c);
                    if (s != null && ctx.mounted) await run(ctx, () => addClaimSettlement(c, s), 'Recorded ${crmRs(s.amount)} against the claim');
                  },
                  icon: const Icon(Icons.call_received, color: CrmTokens.navyDark),
                  label: Text('Record what they gave', style: CrmTokens.body(color: CrmTokens.navyDark, w: FontWeight.w700)),
                ),
              ),
              const SizedBox(height: 6),
              SizedBox(
                width: double.infinity,
                child: OutlinedButton(
                  onPressed: () async {
                    final reason = await _askReason(ctx, c);
                    if (reason != null && ctx.mounted) await run(ctx, () => writeOffClaim(c, reason), 'Claim closed');
                  },
                  child: Text('They refused the rest: write it off', style: CrmTokens.body(color: CrmTokens.navy)),
                ),
              ),
            ],
            if (c.settlements.isEmpty)
              TextButton.icon(
                onPressed: () async {
                  final ok = await _confirm(ctx, 'Delete this claim?', 'Nothing has been received against it.');
                  if (ok && ctx.mounted) await run(ctx, () => deleteClaim(c), 'Claim deleted');
                },
                icon: const Icon(Icons.delete_outline, color: CrmTokens.red, size: 18),
                label: Text('Delete claim', style: CrmTokens.body(color: CrmTokens.red)),
              ),
          ],
        ),
      ),
    ),
  );
}

Future<bool> _confirm(BuildContext context, String title, String text) async =>
    await showDialog<bool>(
      context: context,
      builder: (d) => AlertDialog(
        title: Text(title),
        content: Text(text),
        actions: [
          TextButton(onPressed: () => Navigator.pop(d, false), child: const Text('Cancel')),
          TextButton(onPressed: () => Navigator.pop(d, true), child: const Text('Yes')),
        ],
      ),
    ) ??
    false;

Future<String?> _askReason(BuildContext context, Claim c) async {
  final ctrl = TextEditingController();
  return showDialog<String>(
    context: context,
    builder: (d) => AlertDialog(
      title: const Text('Write off the rest'),
      content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text('${crmRs(c.due)} will no longer be expected from ${c.supplierName}.'),
        const SizedBox(height: 10),
        TextField(controller: ctrl, decoration: const InputDecoration(labelText: 'Why? (e.g. outside the scheme dates)')),
      ]),
      actions: [
        TextButton(onPressed: () => Navigator.pop(d), child: const Text('Cancel')),
        TextButton(
          onPressed: () => ctrl.text.trim().isEmpty ? null : Navigator.pop(d, ctrl.text.trim()),
          child: const Text('Write off'),
        ),
      ],
    ),
  );
}

Future<ClaimSettlement?> _askSettlement(BuildContext context, Claim c) => showDialog<ClaimSettlement>(
      context: context,
      builder: (_) => _SettlementDialog(claim: c),
    );

class _SettlementDialog extends StatefulWidget {
  final Claim claim;
  const _SettlementDialog({required this.claim});

  @override
  State<_SettlementDialog> createState() => _SettlementDialogState();
}

class _SettlementDialogState extends State<_SettlementDialog> {
  late final _amount = TextEditingController(text: _qty(widget.claim.due.round()));
  final _ref = TextEditingController();
  final _note = TextEditingController();
  String _how = claimAdjusted;
  DateTime _date = DateTime.now();
  String? _problem;

  void _save() {
    final amount = num.tryParse(_amount.text.replaceAll(',', '').trim()) ?? 0;
    if (amount <= 0) return setState(() => _problem = 'Enter an amount above zero');
    if (amount > widget.claim.due + 1) return setState(() => _problem = 'Only ${crmRs(widget.claim.due)} is still due');
    if (_how != 'Cash' && _ref.text.trim().isEmpty) {
      return setState(() => _problem = _how == claimAdjusted ? 'Enter their credit note number' : 'Enter the reference');
    }
    Navigator.pop(context, ClaimSettlement(_date, amount, _how, reference: _ref.text.trim(), note: _note.text.trim()));
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Record what they gave'),
      content: SingleChildScrollView(
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('${crmRs(widget.claim.due)} is still due.', style: CrmTokens.body(color: CrmTokens.muted)),
          const SizedBox(height: 10),
          Wrap(spacing: 6, runSpacing: 6, children: [
            for (final m in claimSettleMethods)
              ChoiceChip(
                label: Text(m == claimAdjusted ? 'Credit note (lowers our bill)' : m,
                    style: CrmTokens.body(size: 12, w: FontWeight.w600, color: _how == m ? Colors.white : CrmTokens.navy)),
                selected: _how == m,
                selectedColor: CrmTokens.navy,
                backgroundColor: Colors.white,
                showCheckmark: false,
                side: const BorderSide(color: CrmTokens.border),
                onSelected: (_) => setState(() => _how = m),
              ),
          ]),
          const SizedBox(height: 6),
          Text(
            _how == claimAdjusted
                ? 'What we owe ${widget.claim.supplierName} goes down by this amount.'
                : 'Shows as money in, in the cash book.',
            style: CrmTokens.body(size: 12, color: CrmTokens.muted),
          ),
          TextField(
            controller: _amount,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            decoration: const InputDecoration(labelText: 'Amount (Rs.)'),
          ),
          TextField(
            controller: _ref,
            decoration: InputDecoration(
              labelText: switch (_how) {
                claimAdjusted => 'Credit note number',
                'Cheque' => 'Cheque number',
                'Bank transfer' => 'Transaction ID',
                _ => 'Receipt number (optional)',
              },
            ),
          ),
          TextField(controller: _note, decoration: const InputDecoration(labelText: 'Note (optional)')),
          const SizedBox(height: 8),
          TextButton.icon(
            onPressed: () async {
              final d = await showDatePicker(context: context, initialDate: _date, firstDate: DateTime(2020), lastDate: DateTime.now());
              if (d != null) setState(() => _date = d);
            },
            icon: const Icon(Icons.event, size: 18),
            label: Text('Date: ${crmDay.format(_date)}'),
          ),
          if (_problem != null) Text(_problem!, style: CrmTokens.body(color: CrmTokens.red, w: FontWeight.w600)),
        ]),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
        TextButton(onPressed: _save, child: const Text('Save')),
      ],
    );
  }
}

// -----------------------------------------------------------------------------
// New claim
// -----------------------------------------------------------------------------

class ClaimFormScreen extends StatefulWidget {
  final List<Supplier> suppliers;
  final List<Claim> claims; // to warn about claiming the same period twice
  // Filled in from "Not claimed yet": the claim is worked out straight away.
  final Supplier? supplier;
  final ClaimKind? kind;
  final DateTime? from;
  final DateTime? to;
  const ClaimFormScreen({super.key, required this.suppliers, required this.claims, this.supplier, this.kind, this.from, this.to});

  @override
  State<ClaimFormScreen> createState() => _ClaimFormScreenState();
}

class _Line {
  final TextEditingController product;
  final TextEditingController qty;
  final TextEditingController rate;
  _Line(String p, num q, num r)
      : product = TextEditingController(text: p),
        qty = TextEditingController(text: _qty(q)),
        rate = TextEditingController(text: r == 0 ? '' : r.toStringAsFixed(r == r.roundToDouble() ? 0 : 2));

  num get _q => num.tryParse(qty.text.trim()) ?? 0;
  num get _r => num.tryParse(rate.text.replaceAll(',', '').trim()) ?? 0;
  num get amount => _q * _r;
  ClaimLine get line => ClaimLine(product.text.trim(), _q, _r);
}

class _ClaimFormScreenState extends State<ClaimFormScreen> {
  Supplier? _supplier;
  ClaimKind _kind = ClaimKind.scheme;
  late DateTime _from;
  late DateTime _to;
  final _lines = <_Line>[];
  final _amount = TextEditingController(); // discount / other without lines
  final _ref = TextEditingController();
  final _note = TextEditingController();
  bool _working = false;
  bool _workedOut = false;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    final now = DateTime.now();
    _from = DateTime(now.year, now.month - 1, 1); // last month, the usual claim period
    _to = DateTime(now.year, now.month, 0);
    final active = widget.suppliers.where((s) => s.active).toList();
    if (active.length == 1) _supplier = active.single;
    if (widget.supplier != null) {
      _supplier = widget.supplier;
      _kind = widget.kind ?? _kind;
      _from = widget.from ?? _from;
      _to = widget.to ?? _to;
      if (_kind.fromSales) WidgetsBinding.instance.addPostFrameCallback((_) => _workOut());
    }
  }

  num get _total => _lines.isEmpty ? (num.tryParse(_amount.text.replaceAll(',', '').trim()) ?? 0) : _lines.fold<num>(0, (t, l) => t + l.amount);

  List<Claim> get _overlaps =>
      _supplier == null ? const [] : overlapping(widget.claims, _supplier!.id, _kind, _from, _to);

  Future<void> _workOut() async {
    final s = _supplier;
    if (s == null) return _say('Choose the principal first');
    setState(() => _working = true);
    try {
      final lines = await workOutClaim(_kind, s.name, _from, _to);
      setState(() {
        _lines
          ..clear()
          ..addAll([for (final l in lines) _Line(l.product, l.qty, l.rate)]);
        _workedOut = true;
      });
      if (lines.isEmpty) {
        _say(_kind == ClaimKind.scheme
            ? 'No free goods of ${s.name}\'s products were given in this period'
            : 'No damaged or expired ${s.name} goods came back in this period');
      }
    } catch (e) {
      _say("Couldn't read the sales. ($e)");
    } finally {
      if (mounted) setState(() => _working = false);
    }
  }

  void _say(String text) => ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));

  Future<void> _save() async {
    final s = _supplier;
    if (s == null) return _say('Choose the principal');
    final lines = [for (final l in _lines) l.line].where((l) => l.product.isNotEmpty && l.qty > 0).toList();
    if (lines.any((l) => l.rate <= 0)) return _say('Every line needs a rate');
    final amount = lines.isEmpty ? _total : lines.fold<num>(0, (t, l) => t + l.amount);
    if (amount < 1) return _say(_kind.fromSales ? 'Work out the claim from sales, or add its lines' : 'Enter the amount claimed');
    setState(() => _saving = true);
    try {
      await saveClaim(Claim(
        supplierId: s.id,
        supplierName: s.name,
        kind: _kind,
        from: _from,
        to: _to,
        date: DateTime.now(),
        ref: _ref.text.trim(),
        lines: lines,
        amount: double.parse(amount.toStringAsFixed(2)),
        note: _note.text.trim(),
      ));
      if (mounted) Navigator.pop(context, true);
    } catch (e) {
      _say("Couldn't save the claim. ($e)");
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _pick(bool from) async {
    final d = await showDatePicker(
      context: context,
      initialDate: from ? _from : _to,
      firstDate: DateTime(2020),
      lastDate: DateTime.now().add(const Duration(days: 365)),
    );
    if (d == null) return;
    setState(() {
      if (from) {
        _from = d;
        if (_to.isBefore(d)) _to = d;
      } else {
        _to = d;
        if (_from.isAfter(d)) _from = d;
      }
      _workedOut = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    final suppliers = widget.suppliers.where((s) => s.active || s.id == _supplier?.id).toList()
      ..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
    final overlaps = _overlaps;
    return Scaffold(
      backgroundColor: CrmTokens.bg,
      appBar: AppBar(title: Text('New claim', style: CrmTokens.display(size: 18, color: AppColors.text, w: FontWeight.w600))),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(14, 14, 14, 40),
        children: [
          CrmCard(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              DropdownButtonFormField<String>(
                initialValue: _supplier?.id,
                isExpanded: true,
                decoration: const InputDecoration(labelText: 'Principal (supplier)'),
                items: [for (final s in suppliers) DropdownMenuItem(value: s.id, child: Text(s.display, overflow: TextOverflow.ellipsis))],
                onChanged: (id) => setState(() {
                  _supplier = suppliers.firstWhere((s) => s.id == id);
                  _workedOut = false;
                }),
              ),
              const SizedBox(height: 14),
              Text('What is it for?', style: CrmTokens.body(size: 12, color: CrmTokens.muted, w: FontWeight.w700)),
              const SizedBox(height: 6),
              Wrap(spacing: 6, runSpacing: 6, children: [
                for (final k in ClaimKind.values)
                  ChoiceChip(
                    label: Text(k.label, style: CrmTokens.body(size: 12, w: FontWeight.w600, color: _kind == k ? Colors.white : CrmTokens.navy)),
                    selected: _kind == k,
                    selectedColor: CrmTokens.navy,
                    backgroundColor: Colors.white,
                    showCheckmark: false,
                    side: const BorderSide(color: CrmTokens.border),
                    onSelected: (_) => setState(() {
                      _kind = k;
                      _workedOut = false;
                      _lines.clear();
                    }),
                  ),
              ]),
              const SizedBox(height: 14),
              Text('For the period', style: CrmTokens.body(size: 12, color: CrmTokens.muted, w: FontWeight.w700)),
              Row(children: [
                Expanded(child: OutlinedButton(onPressed: () => _pick(true), child: Text(crmDay.format(_from)))),
                const Padding(padding: EdgeInsets.symmetric(horizontal: 8), child: Text('to')),
                Expanded(child: OutlinedButton(onPressed: () => _pick(false), child: Text(crmDay.format(_to)))),
              ]),
              if (overlaps.isNotEmpty) ...[
                const SizedBox(height: 10),
                Container(
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(color: CrmTokens.amberBg, borderRadius: BorderRadius.circular(8)),
                  child: Text(
                    'Already claimed: ${overlaps.map((c) => '${_period(c)} (${crmRs(c.amount)})').join(', ')}. '
                    'Make sure the same goods aren\'t claimed twice.',
                    style: CrmTokens.body(size: 12, w: FontWeight.w600),
                  ),
                ),
              ],
            ]),
          ),
          const SizedBox(height: 12),
          CrmCard(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Row(children: [
                Expanded(child: Text('Lines', style: CrmTokens.display(size: 14, w: FontWeight.w600))),
                if (_kind.fromSales)
                  ElevatedButton.icon(
                    style: ElevatedButton.styleFrom(backgroundColor: CrmTokens.amber, elevation: 0),
                    onPressed: _working ? null : _workOut,
                    icon: _working
                        ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2, color: CrmTokens.navyDark))
                        : const Icon(Icons.calculate_outlined, color: CrmTokens.navyDark, size: 18),
                    label: Text('Work out from sales', style: CrmTokens.body(color: CrmTokens.navyDark, w: FontWeight.w700)),
                  ),
              ]),
              const SizedBox(height: 4),
              Text(
                switch (_kind) {
                  ClaimKind.scheme => 'Free units given to shops on ${_supplier?.name ?? 'the principal'}\'s products, at what you paid for them. You can change any rate.',
                  ClaimKind.damage => 'Damaged and expired units taken back from shops, at what you paid for them.',
                  _ => 'Enter the amount below, or add lines if the principal wants a breakdown.',
                },
                style: CrmTokens.body(size: 12, color: CrmTokens.muted),
              ),
              if (_workedOut && _lines.isEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Text('Nothing found for this period.', style: CrmTokens.body(color: CrmTokens.red, w: FontWeight.w600)),
                ),
              for (final (i, l) in _lines.indexed)
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Row(children: [
                    Expanded(
                      flex: 5,
                      child: TextField(
                        controller: l.product,
                        decoration: const InputDecoration(labelText: 'Product', isDense: true),
                      ),
                    ),
                    const SizedBox(width: 6),
                    Expanded(
                      flex: 2,
                      child: TextField(
                        controller: l.qty,
                        keyboardType: const TextInputType.numberWithOptions(decimal: true),
                        decoration: const InputDecoration(labelText: 'Units', isDense: true),
                        onChanged: (_) => setState(() {}),
                      ),
                    ),
                    const SizedBox(width: 6),
                    Expanded(
                      flex: 3,
                      child: TextField(
                        controller: l.rate,
                        keyboardType: const TextInputType.numberWithOptions(decimal: true),
                        decoration: const InputDecoration(labelText: 'Rate', isDense: true),
                        onChanged: (_) => setState(() {}),
                      ),
                    ),
                    IconButton(
                      tooltip: 'Remove line',
                      onPressed: () => setState(() => _lines.removeAt(i)),
                      icon: const Icon(Icons.close, size: 18, color: CrmTokens.muted),
                    ),
                  ]),
                ),
              const SizedBox(height: 6),
              TextButton.icon(
                onPressed: () => setState(() => _lines.add(_Line('', 1, 0))),
                icon: const Icon(Icons.add, size: 18),
                label: const Text('Add a line'),
              ),
              if (_lines.isEmpty && !_kind.fromSales)
                TextField(
                  controller: _amount,
                  keyboardType: const TextInputType.numberWithOptions(decimal: true),
                  decoration: const InputDecoration(labelText: 'Amount claimed (Rs.)'),
                  onChanged: (_) => setState(() {}),
                ),
              const Divider(height: 22),
              Row(children: [
                Expanded(child: Text('Total claimed', style: CrmTokens.body(w: FontWeight.w700))),
                Text(crmRs(_total), style: CrmTokens.display(size: 16, color: CrmTokens.navy)),
              ]),
            ]),
          ),
          const SizedBox(height: 12),
          CrmCard(
            child: Column(children: [
              TextField(controller: _ref, decoration: const InputDecoration(labelText: "Principal's claim number (optional)")),
              TextField(controller: _note, decoration: const InputDecoration(labelText: 'Note (optional)')),
            ]),
          ),
          const SizedBox(height: 16),
          SizedBox(
            width: double.infinity,
            child: ElevatedButton(
              style: ElevatedButton.styleFrom(backgroundColor: CrmTokens.navy, elevation: 0, padding: const EdgeInsets.symmetric(vertical: 14)),
              onPressed: _saving ? null : _save,
              child: Text(_saving ? 'Saving…' : 'Save claim', style: CrmTokens.body(color: Colors.white, w: FontWeight.w700)),
            ),
          ),
        ],
      ),
    );
  }
}
