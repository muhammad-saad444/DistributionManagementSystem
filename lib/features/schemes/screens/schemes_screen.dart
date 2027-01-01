// Admin → Schemes: the trade schemes the company runs, each on its own: from which principal, who
// pays for the free goods, the deal, the dates, the kinds of shop and the products. Running,
// upcoming and ended schemes are kept, so there is a history of what ran when.
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import 'package:an_agency/core/ui/crm_ui.dart';
import 'package:an_agency/core/ui/app_theme.dart';
import 'package:an_agency/features/inventory/data/inventory_data.dart';
import 'package:an_agency/features/products/data/price_tiers.dart';
import 'package:an_agency/features/schemes/data/schemes.dart';

String _dates(Scheme s) {
  final f = DateFormat('dd MMM yyyy');
  if (s.from == null && s.to == null) return 'No end date';
  if (s.from == null) return 'Until ${f.format(s.to!)}';
  if (s.to == null) return 'From ${f.format(s.from!)}';
  return '${f.format(s.from!)} – ${f.format(s.to!)}';
}

(String, Color, IconData) _stateLook(SchemeState st) => switch (st) {
      SchemeState.running => ('Running', CrmTokens.green, Icons.play_circle_outline),
      SchemeState.upcoming => ('Upcoming', CrmTokens.blue, Icons.schedule),
      SchemeState.ended => ('Ended', CrmTokens.muted, Icons.stop_circle_outlined),
    };

class SchemesScreen extends StatefulWidget {
  const SchemesScreen({super.key});

  @override
  State<SchemesScreen> createState() => _SchemesScreenState();
}

class _SchemesScreenState extends State<SchemesScreen> {
  List<Scheme>? _schemes;
  List<StockProduct> _products = const [];
  List<Supplier> _suppliers = const [];
  Object? _error;
  String _show = 'Running';
  bool _moved = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final r = await Future.wait<Object>([loadProductIndex(), loadSuppliers()]);
      _products = (r[0] as ProductIndex).all;
      _suppliers = r[1] as List<Supplier>;
      // Schemes still set on products the old way move here, once.
      if (!_moved) {
        _moved = true;
        try {
          final n = await moveProductSchemes({for (final s in _suppliers) s.name.trim().toLowerCase(): s.id});
          if (n > 0 && mounted) {
            ScaffoldMessenger.of(context).showSnackBar(SnackBar(
              content: Text('Moved $n scheme${n == 1 ? '' : 's'} from the products into Schemes. Check who pays for each.'),
            ));
          }
        } catch (e) {
          debugPrint('Schemes: moving product schemes failed: $e'); // they keep working from the product
        }
      }
      final schemes = await loadSchemes(fresh: true);
      if (mounted) setState(() => (_schemes = schemes, _error = null));
    } catch (e) {
      debugPrint('Schemes: loading failed: $e');
      if (mounted) setState(() => _error = e);
    }
  }

  Future<void> _edit([Scheme? s]) async {
    final saved = await Navigator.push<bool>(
      context,
      MaterialPageRoute(
        builder: (_) => SchemeFormScreen(scheme: s, products: _products, suppliers: _suppliers, others: _schemes ?? const []),
      ),
    );
    if (saved == true) _load();
  }

  @override
  Widget build(BuildContext context) {
    final schemes = _schemes;
    final today = DateTime.now();
    return Scaffold(
      backgroundColor: CrmTokens.bg,
      appBar: AppBar(
        elevation: 0,
        automaticallyImplyLeading: false,
        title: Text('Schemes', style: CrmTokens.display(size: 18, color: AppColors.text, w: FontWeight.w600)),
        actions: [IconButton(tooltip: 'Refresh', onPressed: _load, icon: const Icon(Icons.refresh, color: AppColors.text))],
      ),
      floatingActionButton: FloatingActionButton.extended(
        backgroundColor: CrmTokens.amber,
        foregroundColor: CrmTokens.navyDark,
        onPressed: schemes == null ? null : () => _edit(),
        icon: const Icon(Icons.local_offer_outlined),
        label: Text('New scheme', style: CrmTokens.body(size: 13, color: CrmTokens.navyDark, w: FontWeight.w700)),
      ),
      body: schemes == null
          ? Center(
              child: _error == null
                  ? const CircularProgressIndicator(color: CrmTokens.navy)
                  : Column(mainAxisSize: MainAxisSize.min, children: [
                      const CrmEmpty(icon: Icons.cloud_off, text: "Couldn't load schemes. Check your connection."),
                      OutlinedButton(onPressed: _load, child: Text('Try again', style: CrmTokens.body(color: CrmTokens.navy))),
                    ]),
            )
          : _list(schemes, today),
    );
  }

  Widget _list(List<Scheme> schemes, DateTime today) {
    int count(SchemeState st) => schemes.where((s) => s.stateOn(today) == st).length;
    final shown = schemes.where((s) => switch (_show) {
          'Running' => s.stateOn(today) == SchemeState.running,
          'Upcoming' => s.stateOn(today) == SchemeState.upcoming,
          'Ended' => s.stateOn(today) == SchemeState.ended,
          _ => true,
        }).toList()
      ..sort((a, b) => (b.from ?? DateTime(2000)).compareTo(a.from ?? DateTime(2000)));
    return RefreshIndicator(
      onRefresh: _load,
      child: ListView(
        padding: const EdgeInsets.fromLTRB(14, 14, 14, 96),
        children: [
          Text(
            'A scheme gives free goods in Book Order on its products while it runs. Say who pays for them: '
            'the principal\'s schemes are counted when you lodge a claim in Purchases → Claims.',
            style: CrmTokens.body(size: 12, color: CrmTokens.muted),
          ),
          const SizedBox(height: 10),
          Wrap(spacing: 6, runSpacing: 6, children: [
            for (final (label, n) in [
              ('Running', count(SchemeState.running)),
              ('Upcoming', count(SchemeState.upcoming)),
              ('Ended', count(SchemeState.ended)),
              ('All', schemes.length),
            ])
              ChoiceChip(
                label: Text('$label ($n)', style: CrmTokens.body(size: 12, w: FontWeight.w600, color: _show == label ? Colors.white : CrmTokens.navy)),
                selected: _show == label,
                selectedColor: CrmTokens.navy,
                backgroundColor: Colors.white,
                showCheckmark: false,
                side: const BorderSide(color: CrmTokens.border),
                onSelected: (_) => setState(() => _show = label),
              ),
          ]),
          const SizedBox(height: 12),
          if (schemes.isEmpty)
            const CrmEmpty(icon: Icons.local_offer_outlined, text: 'No schemes yet. Tap New scheme when a principal starts one, e.g. 12 + 1 on their soaps.')
          else if (shown.isEmpty)
            CrmEmpty(icon: Icons.task_alt, text: 'No ${_show.toLowerCase()} schemes.')
          else
            for (final s in shown)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: _SchemeTile(scheme: s, today: today, onTap: () => _open(s)),
              ),
        ],
      ),
    );
  }

  Future<void> _open(Scheme s) async {
    final st = s.stateOn(DateTime.now());
    final (label, color, _) = _stateLook(st);
    Future<void> act(BuildContext ctx, Future<void> Function() f, String done) async {
      final m = ScaffoldMessenger.of(context);
      try {
        await f();
        if (ctx.mounted) Navigator.pop(ctx);
        m.showSnackBar(SnackBar(content: Text(done)));
        _load();
      } catch (e) {
        m.showSnackBar(SnackBar(content: Text("Couldn't save. ($e)")));
      }
    }

    await showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(16))),
      builder: (ctx) => SafeArea(
        child: ConstrainedBox(
          constraints: BoxConstraints(maxHeight: MediaQuery.of(ctx).size.height * 0.85),
          child: ListView(
            shrinkWrap: true,
            padding: const EdgeInsets.all(18),
            children: [
              Row(children: [
                Expanded(child: Text(s.name, style: CrmTokens.display(size: 17))),
                CrmPill(label, color: color, background: color.withValues(alpha: 0.1)),
              ]),
              const SizedBox(height: 6),
              Text('Buy ${s.buy}, get ${s.free} free  ·  ${_dates(s)}', style: CrmTokens.body(w: FontWeight.w600)),
              const SizedBox(height: 4),
              Text(
                [
                  if (s.supplierName.isNotEmpty) 'From ${s.supplierName}',
                  s.byPrincipal ? 'Paid by ${s.supplierName.isEmpty ? 'the principal' : s.supplierName} (claimable)' : 'Paid by us (not claimed)',
                  s.tiers.isEmpty ? 'All shops' : s.tiers.map(tierShort).join(', '),
                ].join('  ·  '),
                style: CrmTokens.body(size: 12, color: CrmTokens.muted),
              ),
              if (s.note.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 6), child: Text(s.note, style: CrmTokens.body(color: CrmTokens.muted))),
              const SizedBox(height: 12),
              Text('${s.products.length} product${s.products.length == 1 ? '' : 's'}',
                  style: CrmTokens.body(size: 12, color: CrmTokens.muted, w: FontWeight.w700)),
              for (final p in s.products) Padding(padding: const EdgeInsets.symmetric(vertical: 3), child: Text(p, style: CrmTokens.body())),
              const SizedBox(height: 16),
              SizedBox(
                width: double.infinity,
                child: OutlinedButton.icon(
                  onPressed: () {
                    Navigator.pop(ctx);
                    _edit(s);
                  },
                  icon: const Icon(Icons.edit_outlined, size: 18),
                  label: const Text('Edit'),
                ),
              ),
              if (st != SchemeState.ended)
                SizedBox(
                  width: double.infinity,
                  child: TextButton.icon(
                    onPressed: () async {
                      final ok = await _confirm(ctx, 'End this scheme now?',
                          st == SchemeState.upcoming ? 'It won\'t start.' : 'Book Order stops giving its free goods from today. It stays in the list as history.');
                      if (ok && ctx.mounted) await act(ctx, () => endScheme(s), 'Scheme ended');
                    },
                    icon: const Icon(Icons.stop_circle_outlined, size: 18, color: CrmTokens.red),
                    label: Text('End now', style: CrmTokens.body(color: CrmTokens.red)),
                  ),
                ),
              if (st == SchemeState.upcoming)
                SizedBox(
                  width: double.infinity,
                  child: TextButton.icon(
                    onPressed: () async {
                      final ok = await _confirm(ctx, 'Delete this scheme?', 'It hasn\'t started, so no invoice used it.');
                      if (ok && ctx.mounted) await act(ctx, () => deleteScheme(s), 'Scheme deleted');
                    },
                    icon: const Icon(Icons.delete_outline, size: 18, color: CrmTokens.red),
                    label: Text('Delete', style: CrmTokens.body(color: CrmTokens.red)),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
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

class _SchemeTile extends StatelessWidget {
  final Scheme scheme;
  final DateTime today;
  final VoidCallback onTap;
  const _SchemeTile({required this.scheme, required this.today, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final s = scheme;
    final (label, color, icon) = _stateLook(s.stateOn(today));
    return CrmCard(
      onTap: onTap,
      padding: const EdgeInsets.all(12),
      child: Row(children: [
        Container(
          width: 52,
          padding: const EdgeInsets.symmetric(vertical: 8),
          decoration: BoxDecoration(color: CrmTokens.amberBg, borderRadius: BorderRadius.circular(10)),
          child: Text(s.label, textAlign: TextAlign.center, style: CrmTokens.body(size: 13, w: FontWeight.w800, color: AppColors.amberDark)),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(s.name, style: CrmTokens.body(size: 14, w: FontWeight.w600)),
            const SizedBox(height: 2),
            Text(
              [_dates(s), '${s.products.length} product${s.products.length == 1 ? '' : 's'}'].join('  ·  '),
              style: CrmTokens.body(size: 12, color: CrmTokens.muted),
            ),
            const SizedBox(height: 4),
            Wrap(spacing: 4, runSpacing: 4, children: [
              CrmPill(label, color: color, background: color.withValues(alpha: 0.1), icon: icon),
              s.byPrincipal
                  ? CrmPill('Paid by ${s.supplierName.isEmpty ? 'principal' : s.supplierName}', color: CrmTokens.navy, background: CrmTokens.bg)
                  : const CrmPill('Paid by us', color: AppColors.amberDark, background: CrmTokens.amberBg),
            ]),
          ]),
        ),
        const Icon(Icons.chevron_right, color: CrmTokens.muted),
      ]),
    );
  }
}

// -----------------------------------------------------------------------------
// New / edit
// -----------------------------------------------------------------------------

class SchemeFormScreen extends StatefulWidget {
  final Scheme? scheme;
  final List<StockProduct> products;
  final List<Supplier> suppliers;
  final List<Scheme> others; // to warn when a product is already in a scheme at the same time
  const SchemeFormScreen({super.key, this.scheme, required this.products, required this.suppliers, this.others = const []});

  @override
  State<SchemeFormScreen> createState() => _SchemeFormScreenState();
}

class _SchemeFormScreenState extends State<SchemeFormScreen> {
  late final _name = TextEditingController(text: widget.scheme?.name ?? '');
  late final _buy = TextEditingController(text: widget.scheme == null ? '' : '${widget.scheme!.buy}');
  late final _free = TextEditingController(text: widget.scheme == null ? '' : '${widget.scheme!.free}');
  late final _note = TextEditingController(text: widget.scheme?.note ?? '');
  final _search = TextEditingController();
  late String _supplierId = widget.scheme?.supplierId ?? '';
  late String _supplierName = widget.scheme?.supplierName ?? '';
  late String _funded = widget.scheme?.fundedBy ?? schemeByPrincipal;
  late DateTime? _from = widget.scheme?.from ?? DateTime.now();
  late DateTime? _to = widget.scheme?.to;
  late final Set<String> _tiers = {...?widget.scheme?.tiers};
  late final Set<String> _chosen = {for (final p in widget.scheme?.products ?? const <String>[]) p.trim().toLowerCase()};
  bool _allProducts = false;
  bool _saving = false;

  int get _buyN => int.tryParse(_buy.text.trim()) ?? 0;
  int get _freeN => int.tryParse(_free.text.trim()) ?? 0;

  List<StockProduct> get _supplierProducts => _supplierName.isEmpty
      ? widget.products
      : widget.products.where((p) => p.supplier.trim().toLowerCase() == _supplierName.trim().toLowerCase()).toList();

  void _say(String t) => ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(t)));

  /// Products already in another scheme whose dates overlap this one's.
  Map<String, String> get _clashes {
    final out = <String, String>{};
    final from = _from ?? DateTime(2000), to = _to ?? DateTime(2100);
    for (final o in widget.others) {
      if (o.id == widget.scheme?.id) continue;
      final of = o.from ?? DateTime(2000), ot = o.to ?? DateTime(2100);
      if (of.isAfter(to) || ot.isBefore(from)) continue;
      for (final p in o.products) {
        final k = p.trim().toLowerCase();
        if (_chosen.contains(k)) out[p] = '${o.name} (${o.label})';
      }
    }
    return out;
  }

  Future<void> _save() async {
    if (_name.text.trim().isEmpty) return _say('Give the scheme a name, e.g. "Lever Dec 12+1"');
    if (_buyN <= 0 || _freeN <= 0) return _say('Enter how many to buy and how many free');
    if (_funded == schemeByPrincipal && _supplierName.isEmpty) return _say('Choose the principal who pays for it');
    if (_chosen.isEmpty) return _say('Choose the products it runs on');
    if (_from != null && _to != null && _to!.isBefore(_from!)) return _say('It ends before it starts');
    final names = [
      for (final p in widget.products)
        if (_chosen.contains(p.name.trim().toLowerCase())) p.name,
    ];
    // Products in the scheme that are no longer in the product list keep their names.
    for (final p in widget.scheme?.products ?? const <String>[]) {
      if (_chosen.contains(p.trim().toLowerCase()) && !names.any((n) => n.trim().toLowerCase() == p.trim().toLowerCase())) names.add(p);
    }
    setState(() => _saving = true);
    try {
      await saveScheme(Scheme(
        id: widget.scheme?.id ?? '',
        name: _name.text.trim(),
        supplierId: _supplierId,
        supplierName: _supplierName,
        fundedBy: _funded,
        buy: _buyN,
        free: _freeN,
        from: _from,
        to: _to,
        tiers: _tiers,
        products: names,
        note: _note.text.trim(),
      ));
      if (mounted) Navigator.pop(context, true);
    } catch (e) {
      _say("Couldn't save the scheme. ($e)");
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _pickDate(bool start) async {
    final now = DateTime.now();
    final d = await showDatePicker(
      context: context,
      initialDate: (start ? _from : _to) ?? now,
      firstDate: DateTime(2020),
      lastDate: DateTime(now.year + 3),
    );
    if (d != null) setState(() => start ? _from = d : _to = d);
  }

  Widget _label(String t) => Padding(
        padding: const EdgeInsets.only(top: 14, bottom: 6),
        child: Text(t, style: CrmTokens.body(size: 12, color: CrmTokens.muted, w: FontWeight.w700)),
      );

  @override
  Widget build(BuildContext context) {
    final suppliers = widget.suppliers.where((s) => s.active || s.id == _supplierId).toList()
      ..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
    final q = _search.text.trim().toLowerCase();
    final pool = (_allProducts ? widget.products : _supplierProducts).where((p) => p.active || _chosen.contains(p.name.toLowerCase()));
    final list = pool.where((p) => q.isEmpty || p.name.toLowerCase().contains(q)).toList();
    final clashes = _clashes;
    final example = _buyN > 0 && _freeN > 0 ? 'Sell ${_buyN * 2} → ${_freeN * 2} free; sell ${_buyN * 2 - 1} → $_freeN free.' : '';
    return Scaffold(
      backgroundColor: CrmTokens.bg,
      appBar: AppBar(
        title: Text(widget.scheme == null ? 'New scheme' : 'Edit scheme',
            style: CrmTokens.display(size: 18, color: AppColors.text, w: FontWeight.w600)),
      ),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 760),
          child: ListView(
            padding: const EdgeInsets.fromLTRB(14, 10, 14, 40),
            children: [
              CrmCard(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  TextField(controller: _name, decoration: const InputDecoration(labelText: 'Scheme name, e.g. Lever Dec 12+1')),
                  const SizedBox(height: 10),
                  DropdownButtonFormField<String>(
                    initialValue: _supplierId.isEmpty ? null : _supplierId,
                    isExpanded: true,
                    decoration: const InputDecoration(labelText: 'Principal (supplier)'),
                    items: [
                      for (final s in suppliers) DropdownMenuItem(value: s.id, child: Text(s.display, overflow: TextOverflow.ellipsis)),
                    ],
                    onChanged: (id) => setState(() {
                      final s = suppliers.firstWhere((x) => x.id == id);
                      _supplierId = s.id;
                      _supplierName = s.name;
                    }),
                  ),
                  _label('Who pays for the free goods?'),
                  SegmentedButton<String>(
                    segments: [
                      ButtonSegment(value: schemeByPrincipal, label: Text(_supplierName.isEmpty ? 'The principal' : _supplierName)),
                      const ButtonSegment(value: schemeByUs, label: Text('We do')),
                    ],
                    selected: {_funded},
                    onSelectionChanged: (v) => setState(() => _funded = v.first),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    _funded == schemeByPrincipal
                        ? 'The free goods are claimed back from the principal (Purchases → Claims).'
                        : 'Our own offer: the free goods are not claimed.',
                    style: CrmTokens.body(size: 12, color: CrmTokens.muted),
                  ),
                ]),
              ),
              const SizedBox(height: 12),
              CrmCard(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Row(children: [
                    Expanded(
                      child: TextField(
                        controller: _buy,
                        keyboardType: TextInputType.number,
                        decoration: const InputDecoration(labelText: 'Buy (units)'),
                        onChanged: (_) => setState(() {}),
                      ),
                    ),
                    const Padding(padding: EdgeInsets.symmetric(horizontal: 10), child: Text('+', style: TextStyle(fontSize: 20))),
                    Expanded(
                      child: TextField(
                        controller: _free,
                        keyboardType: TextInputType.number,
                        decoration: const InputDecoration(labelText: 'Get free (units)'),
                        onChanged: (_) => setState(() {}),
                      ),
                    ),
                  ]),
                  if (example.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.only(top: 6),
                      child: Text(example, style: CrmTokens.body(size: 12, color: CrmTokens.green, w: FontWeight.w600)),
                    ),
                  _label('When does it run?'),
                  Row(children: [
                    Expanded(
                      child: OutlinedButton(
                        onPressed: () => _pickDate(true),
                        child: Text(_from == null ? 'Starts: any time' : 'Starts ${crmDay.format(_from!)}'),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: OutlinedButton(
                        onPressed: () => _pickDate(false),
                        child: Text(_to == null ? 'Ends: not set' : 'Ends ${crmDay.format(_to!)}'),
                      ),
                    ),
                    if (_to != null)
                      IconButton(tooltip: 'No end date', onPressed: () => setState(() => _to = null), icon: const Icon(Icons.close, size: 18)),
                  ]),
                  _label('For which shops? (none ticked: all)'),
                  Wrap(spacing: 8, children: [
                    for (final t in priceTiers)
                      FilterChip(
                        label: Text(tierLabel(t)),
                        selected: _tiers.contains(t),
                        onSelected: (on) => setState(() => on ? _tiers.add(t) : _tiers.remove(t)),
                      ),
                  ]),
                ]),
              ),
              const SizedBox(height: 12),
              CrmCard(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Row(children: [
                    Expanded(child: Text('Products (${_chosen.length} chosen)', style: CrmTokens.display(size: 14, w: FontWeight.w600))),
                    if (list.isNotEmpty)
                      TextButton(
                        onPressed: () => setState(() {
                          final all = list.every((p) => _chosen.contains(p.name.toLowerCase()));
                          for (final p in list) {
                            all ? _chosen.remove(p.name.toLowerCase()) : _chosen.add(p.name.toLowerCase());
                          }
                        }),
                        child: Text(list.every((p) => _chosen.contains(p.name.toLowerCase())) ? 'Untick these' : 'Tick all these'),
                      ),
                  ]),
                  TextField(
                    controller: _search,
                    decoration: const InputDecoration(prefixIcon: Icon(Icons.search), hintText: 'Search products', isDense: true),
                    onChanged: (_) => setState(() {}),
                  ),
                  if (_supplierName.isNotEmpty)
                    SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      dense: true,
                      title: Text("Show other suppliers' products too", style: CrmTokens.body()),
                      value: _allProducts,
                      onChanged: (v) => setState(() => _allProducts = v),
                    ),
                  if (list.isEmpty)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 12),
                      child: Text(
                        _supplierName.isNotEmpty && !_allProducts
                            ? 'No products have $_supplierName as their supplier. Turn on "Show other suppliers\' products".'
                            : 'No products match.',
                        style: CrmTokens.body(color: CrmTokens.muted),
                      ),
                    ),
                  for (final p in list.take(300))
                    CheckboxListTile(
                      contentPadding: EdgeInsets.zero,
                      dense: true,
                      controlAffinity: ListTileControlAffinity.leading,
                      value: _chosen.contains(p.name.toLowerCase()),
                      onChanged: (v) => setState(() => v == true ? _chosen.add(p.name.toLowerCase()) : _chosen.remove(p.name.toLowerCase())),
                      title: Text(p.name, style: CrmTokens.body(w: FontWeight.w600)),
                      subtitle: Text([p.size, if (_allProducts) p.supplier].where((x) => x.isNotEmpty).join('  ·  '),
                          style: CrmTokens.body(size: 11, color: CrmTokens.muted)),
                    ),
                ]),
              ),
              if (clashes.isNotEmpty) ...[
                const SizedBox(height: 12),
                Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(color: CrmTokens.amberBg, borderRadius: BorderRadius.circular(10)),
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text('Already in another scheme at the same time', style: CrmTokens.body(w: FontWeight.w700)),
                    for (final e in clashes.entries) Text('${e.key}: ${e.value}', style: CrmTokens.body(size: 12)),
                    const SizedBox(height: 4),
                    Text('Book Order gives whichever is more generous on the day.', style: CrmTokens.body(size: 12, color: CrmTokens.muted)),
                  ]),
                ),
              ],
              const SizedBox(height: 12),
              CrmCard(child: TextField(controller: _note, decoration: const InputDecoration(labelText: 'Note (optional), e.g. circular no.'))),
              const SizedBox(height: 16),
              SizedBox(
                width: double.infinity,
                child: ElevatedButton(
                  style: ElevatedButton.styleFrom(backgroundColor: CrmTokens.navy, elevation: 0, padding: const EdgeInsets.symmetric(vertical: 14)),
                  onPressed: _saving ? null : _save,
                  child: Text(_saving ? 'Saving…' : 'Save scheme', style: CrmTokens.body(color: Colors.white, w: FontWeight.w700)),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
