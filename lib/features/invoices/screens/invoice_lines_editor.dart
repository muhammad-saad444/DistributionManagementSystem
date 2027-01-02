// The product lines of an invoice, for the office's Edit invoice: pick a product from a search list
// and its size and trade price fill in at the shop's price (B2B, B2R or B2C), the quantity, and the
// free goods (FOC), filled from the product's scheme when it has one. Edits [items] in place, the
// same fields Book Order saves: Product Name, Size, TP, QTY, BNS, Gross Total (and perCarton, GST).
import 'package:flutter/material.dart';
import 'package:flutter_typeahead/flutter_typeahead.dart';

import 'package:an_agency/features/inventory/data/inventory_data.dart';
import 'package:an_agency/features/products/data/packs.dart';
import 'package:an_agency/features/schemes/data/schemes.dart';
import 'package:an_agency/core/ui/app_theme.dart';
import 'package:an_agency/features/invoices/data/invoice_lines.dart';

double _n(dynamic v) => (num.tryParse('${v ?? ''}'.trim()) ?? 0).toDouble();
String _q(double v) => v == v.roundToDouble() ? v.toInt().toString() : v.toString();

class InvoiceLinesEditor extends StatefulWidget {
  final List<Map<String, dynamic>> items;
  final String tier; // the shop's price: b2b, b2r or b2c
  final DateTime day; // the invoice's sales date (schemes have dates)
  final VoidCallback onChanged;
  const InvoiceLinesEditor({super.key, required this.items, required this.tier, required this.day, required this.onChanged});

  @override
  State<InvoiceLinesEditor> createState() => _InvoiceLinesEditorState();
}

class _InvoiceLinesEditorState extends State<InvoiceLinesEditor> {
  // One set of boxes per line, kept while typing (by the line itself, so deleting a line is safe).
  final _boxes = Map<Map<String, dynamic>, ({TextEditingController tp, TextEditingController qty, TextEditingController foc})>.identity();
  final _schemes = Map<Map<String, dynamic>, TradeScheme>.identity();

  @override
  void initState() {
    super.initState();
    loadProductIndex(); // warms the search list
    // Lines already on the invoice: pick up their products' schemes for the FOC box.
    loadSchemes().then((schemes) {
      for (final it in widget.items) {
        productNamed('${it['Product Name'] ?? ''}').then((p) {
          final s = pickScheme(schemes, p, widget.tier, widget.day, productName: '${it['Product Name'] ?? ''}');
          if (s != null && mounted) setState(() => _schemes[it] = s);
        });
      }
    });
  }

  @override
  void dispose() {
    for (final b in _boxes.values) {
      b.tp.dispose();
      b.qty.dispose();
      b.foc.dispose();
    }
    super.dispose();
  }

  ({TextEditingController tp, TextEditingController qty, TextEditingController foc}) _boxesOf(Map<String, dynamic> it) =>
      _boxes.putIfAbsent(
        it,
        () => (
          tp: TextEditingController(text: '${it['TP'] ?? ''}'),
          qty: TextEditingController(text: '${it['QTY'] ?? ''}'),
          foc: TextEditingController(text: _n(it['BNS'] ?? it['FOC']) == 0 ? '' : _q(_n(it['BNS'] ?? it['FOC']))),
        ),
      );

  void _changed(Map<String, dynamic> it) {
    it['Gross Total'] = grossOf(it);
    setState(() {});
    widget.onChanged();
  }

  /// Free goods from the line's scheme, for its quantity.
  void _fillFree(Map<String, dynamic> it) {
    final s = _schemes[it];
    if (s == null) return;
    final free = s.freeFor(_n(it['QTY']));
    it['BNS'] = '$free';
    _boxesOf(it).foc.text = free > 0 ? '$free' : '';
    _markScheme(it);
  }

  /// A line with free goods under a saved scheme names it (claims count the principal's ones).
  void _markScheme(Map<String, dynamic> it) {
    if (_n(it['BNS']) <= 0) {
      it.remove('scheme');
      it.remove('schemeFunded');
      return;
    }
    final fields = _schemes[it]?.lineFields ?? const {};
    if (fields.isNotEmpty) it.addAll(fields);
  }

  Future<void> _pick(Map<String, dynamic> it, String name) async {
    final product = await productNamed(name);
    if (!mounted) return;
    if (product == null || !fillFromProduct(it, product, widget.tier)) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('$name has no price for this shop yet. Set it on the product.')));
      return;
    }
    _boxesOf(it).tp.text = '${it['TP']}';
    final s = pickScheme(await loadSchemes(), product, widget.tier, widget.day, productName: name);
    if (!mounted) return;
    if (s != null) {
      _schemes[it] = s;
      _fillFree(it);
    } else {
      _schemes.remove(it);
      it.remove('scheme'); // another product: the old one's scheme no longer applies
      it.remove('schemeFunded');
    }
    _changed(it);
  }

  Future<List<String>> _search(String query) async {
    final q = query.trim().toLowerCase();
    if (q.isEmpty) return const [];
    final products = (await loadProductIndex()).all.where((p) => p.active);
    final starts = <String>[], inside = <String>[];
    for (final p in products) {
      final n = p.name.toLowerCase();
      if (n.startsWith(q)) {
        starts.add(p.name);
      } else if (n.contains(q)) {
        inside.add(p.name);
      }
    }
    return [...starts, ...inside].take(20).toList();
  }

  InputDecoration _dec(String label, {String? suffix, String? helper}) => InputDecoration(
        labelText: label,
        suffixText: suffix,
        helperText: helper,
        suffixStyle: const TextStyle(fontSize: 12, color: AppColors.green, fontWeight: FontWeight.w700),
      );

  @override
  Widget build(BuildContext context) {
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      for (final it in widget.items) _line(it),
      const SizedBox(height: 4),
      OutlinedButton.icon(
        icon: const Icon(Icons.add, color: AppColors.navy),
        label: const Text('Add product', style: TextStyle(color: AppColors.navy, fontWeight: FontWeight.w600)),
        onPressed: () {
          widget.items.add({'Product Name': '', 'Size': '', 'TP': '', 'QTY': '', 'BNS': '0', 'Gross Total': '0'});
          setState(() {});
          widget.onChanged();
        },
      ),
    ]);
  }

  Widget _line(Map<String, dynamic> it) {
    final b = _boxesOf(it);
    final scheme = _schemes[it];
    final per = perCartonOf(it);
    final qty = _n(it['QTY']);
    final returned = _n(it['returnQty']);
    return Container(
      margin: const EdgeInsets.symmetric(vertical: 6),
      padding: const EdgeInsets.fromLTRB(12, 12, 4, 8),
      decoration: BoxDecoration(color: AppColors.bg, borderRadius: BorderRadius.circular(10), border: Border.all(color: AppColors.border)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(children: [
          Expanded(
            child: TypeAheadField<String>(
              debounceDuration: const Duration(milliseconds: 200),
              suggestionsCallback: _search,
              builder: (context, ctrl, focus) {
                if (ctrl.text.isEmpty && '${it['Product Name'] ?? ''}'.isNotEmpty && !focus.hasFocus) {
                  ctrl.text = '${it['Product Name']}';
                }
                return TextField(
                  controller: ctrl,
                  focusNode: focus,
                  decoration: _dec('Product', helper: '${it['Size'] ?? ''}'.isEmpty ? null : 'Size: ${it['Size']}'),
                  onChanged: (v) => it['Product Name'] = v,
                );
              },
              itemBuilder: (context, name) => ListTile(dense: true, title: Text(name)),
              onSelected: (name) => _pick(it, name),
              emptyBuilder: (context) => const Padding(padding: EdgeInsets.all(10), child: Text('No products found')),
            ),
          ),
          IconButton(
            tooltip: 'Remove this line',
            icon: const Icon(Icons.delete_outline, color: AppColors.red),
            onPressed: () {
              widget.items.remove(it);
              _schemes.remove(it);
              setState(() {});
              widget.onChanged();
            },
          ),
        ]),
        const SizedBox(height: 10),
        Padding(
          padding: const EdgeInsets.only(right: 8),
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Expanded(
              child: TextField(
                controller: b.tp,
                keyboardType: const TextInputType.numberWithOptions(decimal: true),
                decoration: _dec('TP', helper: 'from the product'),
                onChanged: (v) {
                  it['TP'] = v.trim();
                  _changed(it);
                },
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: TextField(
                controller: b.qty,
                keyboardType: const TextInputType.numberWithOptions(decimal: true),
                decoration: _dec('QTY', suffix: per > 1 ? cartonShort(qty, per) : null),
                onChanged: (v) {
                  it['QTY'] = v.trim();
                  _fillFree(it);
                  _changed(it);
                },
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: TextField(
                controller: b.foc,
                keyboardType: const TextInputType.numberWithOptions(decimal: true),
                decoration: _dec('FOC', suffix: scheme?.label, helper: scheme == null ? 'free goods' : 'scheme ${scheme.label}'),
                onChanged: (v) {
                  final f = _n(v);
                  it['BNS'] = _q(f);
                  _markScheme(it);
                  _changed(it);
                },
              ),
            ),
          ]),
        ),
        const SizedBox(height: 6),
        Text(
          'Gross: Rs ${it['Gross Total'] ?? '0'}${returned > 0 ? '  ·  ${_q(returned)} returned' : ''}',
          style: const TextStyle(fontSize: 13, color: AppColors.green, fontWeight: FontWeight.w700),
        ),
      ]),
    );
  }
}
