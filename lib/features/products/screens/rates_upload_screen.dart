// DP and TP by Excel: pick the sheet, choose the start day, see what changes, save.
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';

import 'package:an_agency/core/export/excel_export.dart';
import 'package:an_agency/core/ui/app_theme.dart';
import 'package:an_agency/core/ui/crm_ui.dart';
import 'package:an_agency/features/audit/data/audit.dart';
import 'package:an_agency/features/inventory/data/inventory_data.dart';
import 'package:an_agency/features/inventory/data/stock_upload_data.dart';
import 'package:an_agency/features/products/data/rates_upload.dart';

String _rs(num v) => v == v.roundToDouble() ? v.toInt().toString() : v.toStringAsFixed(2);

class RatesUploadScreen extends StatefulWidget {
  const RatesUploadScreen({super.key});

  @override
  State<RatesUploadScreen> createState() => _RatesUploadScreenState();
}

class _RatesUploadScreenState extends State<RatesUploadScreen> {
  ProductIndex? _products;
  Object? _error;
  DateTime _from = DateTime.now();
  String _fileName = '';
  List<RateRow>? _rows;
  List<String> _problems = const [];
  RatesPlan? _plan;
  bool _addNew = true;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => _error = null);
    try {
      final p = await loadProductIndex(fresh: true);
      if (mounted) setState(() => _products = p);
    } catch (e) {
      debugPrint('Rates upload: $e');
      if (mounted) setState(() => _error = e);
    }
  }

  void _replan() => _plan = _rows == null ? null : planRates(_rows!, _products!.all, _from, problems: _problems);

  Future<void> _pick() async {
    final f = await FilePicker.pickFile(type: FileType.custom, allowedExtensions: const ['xlsx', 'csv']);
    if (f == null) return;
    setState(() => _busy = true);
    try {
      final (rows, problems) = parseRatesSheet(readSheetCells(await f.readAsBytes(), f.name));
      if (!mounted) return;
      setState(() {
        _fileName = f.name;
        _rows = rows;
        _problems = problems;
        _replan();
      });
      if (rows.isEmpty) crmSnack(context, 'No row has a DP. Fill in the DP column and try again.', error: true);
    } on StockSheetError catch (e) {
      if (mounted) crmSnack(context, e.message, error: true);
    } catch (e) {
      debugPrint('Rates upload: $e');
      if (mounted) crmSnack(context, "Couldn't read this file. Save it from Excel as .xlsx and try again.", error: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _pickDay() async {
    final n = DateTime.now();
    final d = await showDatePicker(
        context: context, initialDate: _from, firstDate: DateTime(2023), lastDate: DateTime(n.year + 1, n.month, n.day));
    if (d == null) return;
    setState(() {
      _from = d;
      _replan();
    });
  }

  Future<void> _save() async {
    final plan = _plan!;
    if (plan.changed.isNotEmpty && !await ensureOpenPeriod(context, _from)) return;
    if (!mounted) return;
    setState(() => _busy = true);
    try {
      final (changed, added) = await applyRates(plan, addNew: _addNew, fileName: _fileName);
      if (!mounted) return;
      crmSnack(context, ['DP and TP saved for $changed product${changed == 1 ? '' : 's'}', if (added > 0) '$added added'].join(' · '));
      Navigator.pop(context);
    } catch (e) {
      debugPrint('Rates upload: $e');
      if (!mounted) return;
      setState(() => _busy = false);
      crmSnack(context, "Couldn't save all the rates. Check your connection and upload the sheet again.", error: true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final plan = _plan;
    final count = plan == null ? 0 : plan.changed.length + (_addNew ? plan.added.length : 0);
    return Scaffold(
      backgroundColor: CrmTokens.bg,
      appBar: AppBar(
        title: Text('DP & TP from Excel', style: CrmTokens.display(size: 18, color: AppColors.text, w: FontWeight.w600)),
        actions: [
          TextButton.icon(
            onPressed: _products == null
                ? null
                : () => exportToExcel(context,
                    fileName: exportFileName('dp-and-tp'),
                    title: 'DP and TP',
                    subtitle: 'Fill in the DP and TP columns and upload it back. Rows with no DP are left alone.',
                    sheets: [ratesTemplate(_products!.all)]),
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
                      backgroundColor: AppColors.amberFill, elevation: 0, padding: const EdgeInsets.symmetric(vertical: 14)),
                  onPressed: _busy || count == 0 ? null : _save,
                  child: _busy
                      ? SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2, color: CrmTokens.navyDark))
                      : Text(count == 0 ? 'Nothing to change' : 'Save rates for $count product${count == 1 ? '' : 's'}',
                          style: CrmTokens.body(size: 14, color: count == 0 ? CrmTokens.muted : CrmTokens.navyDark, w: FontWeight.w700)),
                ),
              ),
            ),
      body: _products == null
          ? Center(
              child: _error == null
                  ? CircularProgressIndicator(color: CrmTokens.navy)
                  : OutlinedButton(onPressed: _load, child: Text('Try again', style: CrmTokens.body(color: CrmTokens.navy))),
            )
          : ListView(padding: const EdgeInsets.all(14), children: [
              CrmCard(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text('The company\'s rates', style: CrmTokens.display(size: 15)),
                  const SizedBox(height: 4),
                  Text(
                    'Download the Template: it lists your products. Fill in DP and TP (B2B and B2C only if you use them), then '
                    'choose the file here. Those products become "Fixed DP & TP". Rows with no DP are left alone.',
                    style: CrmTokens.body(size: 12.5, color: CrmTokens.muted),
                  ),
                  const SizedBox(height: 12),
                  Wrap(spacing: 10, runSpacing: 10, crossAxisAlignment: WrapCrossAlignment.center, children: [
                    OutlinedButton.icon(
                      onPressed: _busy ? null : _pickDay,
                      icon: Icon(Icons.event_outlined, size: 18, color: CrmTokens.navy),
                      label: Text('Start from ${crmDay.format(_from)}', style: CrmTokens.body(color: CrmTokens.navy, w: FontWeight.w600)),
                    ),
                    ElevatedButton.icon(
                      style: ElevatedButton.styleFrom(backgroundColor: AppColors.navyFill, elevation: 0),
                      onPressed: _busy ? null : _pick,
                      icon: const Icon(Icons.upload_file, color: Colors.white, size: 18),
                      label: Text(_rows == null ? 'Choose file' : 'Choose another file', style: CrmTokens.body(color: Colors.white, w: FontWeight.w600)),
                    ),
                    if (_fileName.isNotEmpty) Text(_fileName, style: CrmTokens.body(size: 12.5, color: CrmTokens.muted)),
                  ]),
                  const SizedBox(height: 8),
                  Text('Sales before the start day keep their old cost and price.', style: CrmTokens.body(size: 12, color: CrmTokens.muted)),
                ]),
              ),
              if (plan != null) ..._preview(plan),
            ]),
    );
  }

  List<Widget> _preview(RatesPlan plan) => [
        const SizedBox(height: 12),
        Text('${plan.changed.length} will change  ·  ${plan.same} already right  ·  ${plan.added.length} not in your products yet',
            style: CrmTokens.body(w: FontWeight.w600)),
        if (plan.problems.isNotEmpty) ...[
          const SizedBox(height: 10),
          CrmCard(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('${plan.problems.length} row${plan.problems.length == 1 ? '' : 's'} left out',
                  style: CrmTokens.body(w: FontWeight.w700, color: CrmTokens.red)),
              for (final p in plan.problems.take(20)) Text(p, style: CrmTokens.body(size: 12, color: CrmTokens.muted)),
              if (plan.problems.length > 20) Text('and ${plan.problems.length - 20} more', style: CrmTokens.body(size: 12, color: CrmTokens.muted)),
            ]),
          ),
        ],
        if (plan.added.isNotEmpty)
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            value: _addNew,
            onChanged: (v) => setState(() => _addNew = v),
            title: Text('Add the ${plan.added.length} new product${plan.added.length == 1 ? '' : 's'}', style: CrmTokens.body(w: FontWeight.w600)),
            subtitle: Text('Check the spelling first: a wrongly spelled name also counts as new.', style: CrmTokens.body(size: 12, color: CrmTokens.muted)),
          ),
        const SizedBox(height: 8),
        for (final l in [...plan.changed, if (_addNew) ...plan.added]) _line(l),
      ];

  Widget _line(RateLine l) {
    final r = l.rate;
    final profit = r.tp - r.dp;
    final old = l.was;
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: CrmCard(
        child: Row(children: [
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(l.product?.name ?? l.row.name, style: CrmTokens.body(w: FontWeight.w600)),
              Text(
                'DP ${old == null ? '' : '${_rs(old.dp)} → '}${_rs(r.dp)}  ·  TP ${l.product == null || l.product!.salePrice == r.tp ? '' : '${_rs(old?.tp ?? l.product!.salePrice)} → '}${_rs(r.tp)}',
                style: CrmTokens.body(size: 12, color: CrmTokens.muted),
              ),
              Text(
                profit > 0 ? 'profit Rs ${_rs(profit)} (${(profit / r.dp * 100).toStringAsFixed(1)}%)' : profit == 0 ? 'no profit' : 'loss Rs ${_rs(-profit)}',
                style: CrmTokens.body(size: 12, color: profit > 0 ? CrmTokens.green : CrmTokens.red, w: FontWeight.w600),
              ),
            ]),
          ),
          if (l.isNew) CrmPill('New', color: CrmTokens.amber, background: CrmTokens.amberBg),
        ]),
      ),
    );
  }
}
