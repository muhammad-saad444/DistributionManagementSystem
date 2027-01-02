// Upload stock from Excel: pick the sheet, see what will change, then update the stock.
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:an_agency/core/ui/app_theme.dart';

import 'package:an_agency/core/ui/crm_ui.dart';
import 'package:an_agency/core/export/excel_export.dart';
import 'package:an_agency/features/inventory/data/inventory_data.dart';
import 'package:an_agency/features/inventory/data/stock_upload_data.dart';

String _qty(num v) => v == v.roundToDouble() ? v.toInt().toString() : v.toStringAsFixed(2);

class StockUploadScreen extends StatefulWidget {
  const StockUploadScreen({super.key});

  @override
  State<StockUploadScreen> createState() => _StockUploadScreenState();
}

class _StockUploadScreenState extends State<StockUploadScreen> {
  List<Warehouse> _warehouses = const [];
  String _warehouse = mainWarehouseId;
  bool _tracking = true;
  ProductIndex? _products;
  Object? _error;

  String _fileName = '';
  StockSheet? _sheet;
  UploadPlan? _plan;
  bool _reading = false;
  bool _saving = false;
  bool _addNew = true;
  bool _zeroMissing = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => _error = null);
    try {
      final r = await Future.wait<Object?>([loadWarehouses(activeOnly: true, fresh: true), loadProductIndex(fresh: true), stockStartedAt(fresh: true)]);
      if (!mounted) return;
      setState(() {
        _warehouses = r[0] as List<Warehouse>;
        _products = r[1] as ProductIndex;
        _tracking = r[2] != null;
        _replan();
      });
    } catch (e) {
      debugPrint('Stock upload: loading failed: $e');
      if (mounted) setState(() => _error = e);
    }
  }

  // Before stock is tracked the sheet is the opening stock, which goes into Main.
  String get _target => _tracking ? _warehouse : mainWarehouseId;

  void _replan() {
    final s = _sheet, p = _products;
    _plan = s == null || p == null ? null : planUpload(s, p.all, _target);
  }

  Future<void> _pick() async {
    final f = await FilePicker.pickFile(type: FileType.custom, allowedExtensions: const ['xlsx', 'csv']);
    if (f == null) return;
    setState(() => _reading = true);
    try {
      final bytes = await f.readAsBytes();
      final sheet = parseStockSheet(readSheetCells(bytes, f.name));
      if (!mounted) return;
      setState(() {
        _fileName = f.name;
        _sheet = sheet;
        _replan();
      });
      if (sheet.rows.isEmpty) crmSnack(context, 'No product rows found under the headings.', error: true);
    } on StockSheetError catch (e) {
      if (mounted) crmSnack(context, e.message, error: true);
    } catch (e) {
      debugPrint('Stock upload: reading failed: $e');
      if (mounted) crmSnack(context, "Couldn't read this file. Save it from Excel as .xlsx and try again.", error: true);
    } finally {
      if (mounted) setState(() => _reading = false);
    }
  }

  Future<void> _template() async {
    final p = _products;
    if (p == null) return;
    final name = _warehouses.firstWhere((w) => w.id == _target, orElse: () => const Warehouse(id: '', name: '')).name;
    await exportToExcel(
      context,
      fileName: exportFileName('stock-sheet'),
      title: 'Stock sheet',
      subtitle: [if (name.isNotEmpty) name, 'Change the Quantity column and upload it back'].join(' · '),
      sheets: [stockTemplateSheet(p.all, _target)],
    );
  }

  Future<void> _save() async {
    final plan = _plan;
    if (plan == null) return;
    final changes = plan.changed.length + (_addNew ? plan.added.length : 0) + (_zeroMissing ? plan.missing.where((p) => p.inWarehouse(_target) != 0).length : 0);
    final ok = await showDialog<bool>(
      context: context,
      builder: (d) => AlertDialog(
        title: Text('Update stock?', style: CrmTokens.display(size: 17)),
        content: Text(
          [
            '${plan.changed.length} product${plan.changed.length == 1 ? '' : 's'} will be set to the count in the sheet.',
            if (_addNew && plan.added.isNotEmpty) '${plan.added.length} new product${plan.added.length == 1 ? '' : 's'} will be added.',
            if (_zeroMissing && plan.missing.isNotEmpty) 'Products not in the sheet will be set to 0.',
            if (!_tracking) 'This becomes your opening stock, and stock is tracked from now on.',
            'Each change is kept in the product\'s stock history and the audit log.',
          ].join('\n\n'),
          style: CrmTokens.body(color: CrmTokens.muted),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(d, false), child: const Text('Cancel')),
          ElevatedButton(
            style: ElevatedButton.styleFrom(backgroundColor: AppColors.amberFill, elevation: 0),
            onPressed: () => Navigator.pop(d, true),
            child: Text('Update stock', style: CrmTokens.body(color: CrmTokens.navyDark, w: FontWeight.w700)),
          ),
        ],
      ),
    );
    if (ok != true || changes == 0 && _tracking) {
      if (ok == true && mounted) crmSnack(context, 'Nothing to change: the stock already matches the sheet.');
      return;
    }
    setState(() => _saving = true);
    try {
      final r = await applyStockUpload(plan, warehouseId: _target, addNew: _addNew, zeroMissing: _zeroMissing, fileName: _fileName);
      if (!mounted) return;
      crmSnack(context, [
        'Stock updated for ${r.changed} product${r.changed == 1 ? '' : 's'}',
        if (r.added > 0) '${r.added} added',
      ].join(' · '));
      Navigator.pop(context, true);
    } catch (e) {
      debugPrint('Stock upload: saving failed: $e');
      if (mounted) {
        setState(() => _saving = false);
        crmSnack(context, "Couldn't update the stock. Check your connection and try again; nothing half-done is lost.", error: true);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final plan = _plan;
    return Scaffold(
      backgroundColor: CrmTokens.bg,
      appBar: AppBar(
        title: Text('Upload stock from Excel', style: CrmTokens.display(size: 18, color: AppColors.text, w: FontWeight.w600)),
        actions: [
          TextButton.icon(
            onPressed: _products == null ? null : _template,
            icon: const Icon(Icons.download_outlined, size: 18),
            label: const Text('Template'),
          ),
          const SizedBox(width: 6),
        ],
      ),
      bottomNavigationBar: plan == null
          ? null
          : SafeArea(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(14, 8, 14, 12),
                child: ElevatedButton(
                  style: ElevatedButton.styleFrom(
                    backgroundColor: AppColors.amberFill,
                    elevation: 0,
                    padding: const EdgeInsets.symmetric(vertical: 14),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                  ),
                  onPressed: _saving || plan.lines.isEmpty ? null : _save,
                  child: _saving
                      ? SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2, color: CrmTokens.navyDark))
                      : Text('Update stock', style: CrmTokens.body(size: 14, color: CrmTokens.navyDark, w: FontWeight.w700)),
                ),
              ),
            ),
      body: _products == null
          ? Center(
              child: _error == null
                  ? CircularProgressIndicator(color: CrmTokens.navy)
                  : OutlinedButton(onPressed: _load, child: Text('Try again', style: CrmTokens.body(color: CrmTokens.navy))),
            )
          : ListView(
              padding: const EdgeInsets.all(14),
              children: [
                CrmCard(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text('Your stock sheet', style: CrmTokens.display(size: 15)),
                    const SizedBox(height: 4),
                    Text(
                      'An Excel (.xlsx) or CSV file with a Product column and a Quantity (or Stock) column. '
                      'Code, DP, TP and Cost columns are used for new products when they are there. Each product\'s stock is set to the '
                      'quantity in the sheet, and bookers sell from that.',
                      style: CrmTokens.body(size: 12.5, color: CrmTokens.muted),
                    ),
                    if (_tracking && _warehouses.length > 1) ...[
                      const SizedBox(height: 12),
                      DropdownButtonFormField<String>(
                        initialValue: _warehouse,
                        decoration: const InputDecoration(labelText: 'Warehouse', isDense: true, border: OutlineInputBorder()),
                        items: [for (final w in _warehouses) DropdownMenuItem(value: w.id, child: Text(w.name))],
                        onChanged: (v) => setState(() {
                          _warehouse = v ?? mainWarehouseId;
                          _replan();
                        }),
                      ),
                    ],
                    const SizedBox(height: 12),
                    Row(children: [
                      ElevatedButton.icon(
                        style: ElevatedButton.styleFrom(backgroundColor: AppColors.navyFill, elevation: 0),
                        onPressed: _reading || _saving ? null : _pick,
                        icon: _reading
                            ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                            : const Icon(Icons.upload_file, color: Colors.white, size: 18),
                        label: Text(_sheet == null ? 'Choose file' : 'Choose another file',
                            style: CrmTokens.body(color: Colors.white, w: FontWeight.w600)),
                      ),
                      const SizedBox(width: 10),
                      if (_fileName.isNotEmpty)
                        Expanded(
                          child: Text(_fileName, overflow: TextOverflow.ellipsis, style: CrmTokens.body(size: 12.5, color: CrmTokens.muted)),
                        ),
                    ]),
                  ]),
                ),
                if (plan != null) ..._preview(plan),
              ],
            ),
    );
  }

  List<Widget> _preview(UploadPlan plan) {
    final problems = _sheet?.problems ?? const [];
    Widget stat(String label, int n, Color color) => Expanded(
          child: CrmCard(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('$n', style: CrmTokens.display(size: 20, color: color)),
              Text(label, style: CrmTokens.body(size: 11.5, color: CrmTokens.muted)),
            ]),
          ),
        );
    return [
      const SizedBox(height: 12),
      Row(children: [
        stat('will change', plan.changed.length, CrmTokens.navy),
        const SizedBox(width: 8),
        stat('already right', plan.unchanged.length, CrmTokens.green),
        const SizedBox(width: 8),
        stat('new products', plan.added.length, CrmTokens.amber),
      ]),
      if (problems.isNotEmpty) ...[
        const SizedBox(height: 10),
        CrmCard(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('${problems.length} row${problems.length == 1 ? '' : 's'} left out', style: CrmTokens.body(w: FontWeight.w700, color: CrmTokens.red)),
            const SizedBox(height: 4),
            for (final p in problems.take(20)) Text(p, style: CrmTokens.body(size: 12, color: CrmTokens.muted)),
            if (problems.length > 20) Text('and ${problems.length - 20} more', style: CrmTokens.body(size: 12, color: CrmTokens.muted)),
          ]),
        ),
      ],
      const SizedBox(height: 10),
      CrmCard(
        child: Column(children: [
          if (plan.added.isNotEmpty)
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              value: _addNew,
              onChanged: (v) => setState(() => _addNew = v),
              title: Text('Add the ${plan.added.length} new product${plan.added.length == 1 ? '' : 's'}', style: CrmTokens.body(w: FontWeight.w600)),
              subtitle: Text('With the TP and cost from the sheet. Off: those rows are left out.',
                  style: CrmTokens.body(size: 12, color: CrmTokens.muted)),
            ),
          if (plan.missing.isNotEmpty)
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              value: _zeroMissing,
              onChanged: (v) => setState(() => _zeroMissing = v),
              title: Text('Set the ${plan.missing.length} product${plan.missing.length == 1 ? '' : 's'} not in the sheet to 0',
                  style: CrmTokens.body(w: FontWeight.w600)),
              subtitle: Text('Off: they keep the stock they have now.', style: CrmTokens.body(size: 12, color: CrmTokens.muted)),
            ),
          if (!_tracking)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 6),
              child: Text('Stock isn\'t tracked yet: this sheet becomes your opening stock, in the Main warehouse.',
                  style: CrmTokens.body(size: 12.5, color: CrmTokens.navy)),
            ),
        ]),
      ),
      const SizedBox(height: 10),
      for (final l in plan.lines) _line(l),
      const SizedBox(height: 20),
    ];
  }

  Widget _line(UploadLine l) {
    final change = l.change;
    final (String tag, Color color) = l.isNew
        ? ('New', CrmTokens.amber)
        : change == 0
            ? ('Same', CrmTokens.green)
            : ('${change > 0 ? '+' : ''}${_qty(change)}', change > 0 ? CrmTokens.green : CrmTokens.red);
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: CrmCard(
        child: Row(children: [
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(l.product?.name ?? l.row.name, style: CrmTokens.body(w: FontWeight.w600)),
              Text(
                l.isNew
                    ? [
                        'Not in your products yet',
                        if (l.row.dp != null) 'DP Rs. ${_qty(l.row.dp!)}',
                        if (l.row.price != null) 'TP Rs. ${_qty(l.row.price!)}',
                        if (!_addNew) 'left out',
                      ].join('  ·  ')
                    : 'Now ${_qty(l.now)}  →  ${_qty(l.row.qty)}',
                style: CrmTokens.body(size: 12, color: CrmTokens.muted),
              ),
            ]),
          ),
          if (l.isNew) Text(_qty(l.row.qty), style: CrmTokens.body(w: FontWeight.w700)),
          const SizedBox(width: 8),
          CrmPill(tag, color: color, background: color.withValues(alpha: 0.12)),
        ]),
      ),
    );
  }
}
