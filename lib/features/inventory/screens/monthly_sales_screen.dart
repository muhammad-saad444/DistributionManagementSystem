// Monthly sales report: what each product sold in a month, best sellers first.
import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:intl/intl.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

import 'package:an_agency/features/company/data/company_profile.dart';
import 'package:an_agency/core/export/print_preview.dart';
import 'package:an_agency/core/ui/app_theme.dart';
import 'package:an_agency/features/inventory/data/inventory_data.dart';
import 'package:an_agency/features/inventory/data/monthly_sales.dart';
import 'package:an_agency/core/providers/shared_lists.dart';

class _T {
  static TextStyle display({double size = 18, Color? color, FontWeight w = FontWeight.w700}) =>
      GoogleFonts.inter(fontSize: size, fontWeight: w, color: color ?? AppColors.text);
  static TextStyle body({double size = 13, Color? color, FontWeight w = FontWeight.w400}) =>
      GoogleFonts.inter(fontSize: size, fontWeight: w, color: color ?? AppColors.text);
}

enum _SortBy { units, value, profit }

class MonthlySalesScreen extends StatefulWidget {
  const MonthlySalesScreen({super.key});

  @override
  State<MonthlySalesScreen> createState() => _MonthlySalesScreenState();
}

class _MonthlySalesScreenState extends State<MonthlySalesScreen> {
  final _money = NumberFormat('#,##0');
  final _monthName = DateFormat('MMMM yyyy');

  DateTime _month = DateTime(DateTime.now().year, DateTime.now().month);
  List<Map<String, dynamic>>? _invoices; // every invoice, read once; months are worked out from it
  Map<String, num> _costByName = const {};
  List<StockProduct> _products = const [];
  Object? _error;
  _SortBy _sortBy = _SortBy.units;
  String _search = '';

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => _error = null);
    try {
      final results = await Future.wait<Object>([
        sharedDocs(invoicesList),
        loadProductIndex(),
      ]);
      final invoices = results[0] as List<SharedDoc>;
      final products = (results[1] as ProductIndex).all;
      if (!mounted) return;
      setState(() {
        _invoices = [
          for (final d in invoices) {...d.data(), 'id': d.id}
        ];
        _products = products;
        _costByName = {for (final p in products) p.name.toLowerCase(): p.costPrice};
      });
    } catch (e) {
      debugPrint('Monthly sales load failed: $e');
      if (mounted) setState(() => _error = e);
    }
  }

  MonthlySalesReport get _report => monthlyProductSales(_invoices ?? const [], _month, costByName: _costByName);

  List<ProductMonthSales> _sorted(MonthlySalesReport r) {
    final q = _search.trim().toLowerCase();
    final list = r.products.where((p) => q.isEmpty || p.name.toLowerCase().contains(q)).toList();
    switch (_sortBy) {
      case _SortBy.units:
        break; // already most units first
      case _SortBy.value:
        list.sort((a, b) => b.value.compareTo(a.value));
      case _SortBy.profit:
        list.sort((a, b) => b.profit.compareTo(a.profit));
    }
    return list;
  }

  /// Active products with no sale in the month.
  List<StockProduct> _notSold(MonthlySalesReport r) {
    final sold = {for (final p in r.products) p.name.toLowerCase()};
    return _products.where((p) => p.active && !sold.contains(p.name.toLowerCase())).toList();
  }

  void _shiftMonth(int by) => setState(() => _month = DateTime(_month.year, _month.month + by));

  bool get _isCurrentMonth {
    final now = DateTime.now();
    return _month.year == now.year && _month.month == now.month;
  }

  String _num(num v) => v == v.roundToDouble() ? v.toInt().toString() : v.toStringAsFixed(2);

  @override
  Widget build(BuildContext context) {
    final loading = _invoices == null && _error == null;
    final report = _invoices == null ? null : _report;
    return Scaffold(
      backgroundColor: AppColors.bg,
      appBar: AppBar(
        title: Text('Monthly sales report', style: _T.display(size: 17)),
        centerTitle: false,
        elevation: 0,
        actions: [
          if (report != null && report.products.isNotEmpty)
            IconButton(
              tooltip: 'Print',
              icon: const Icon(Icons.print_outlined, color: AppColors.text),
              onPressed: () => _print(report),
            ),
          IconButton(
            tooltip: 'Refresh',
            icon: const Icon(Icons.refresh, color: AppColors.text),
            onPressed: _load,
          ),
        ],
      ),
      body: loading
          ? const Center(child: CircularProgressIndicator(color: AppColors.navy))
          : _error != null
              ? _errorState()
              : RefreshIndicator(
                  color: AppColors.navy,
                  onRefresh: _load,
                  child: ListView(
                    padding: const EdgeInsets.fromLTRB(16, 12, 16, 32),
                    children: [
                      _monthBar(),
                      const SizedBox(height: 14),
                      ..._body(report!),
                    ],
                  ),
                ),
    );
  }

  Widget _errorState() => Center(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Text("Couldn't load sales", style: _T.body(color: AppColors.red)),
          const SizedBox(height: 8),
          OutlinedButton(onPressed: _load, child: const Text('Try again')),
        ]),
      );

  Widget _monthBar() => Container(
        decoration: _card(),
        padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 4),
        child: Row(children: [
          IconButton(icon: const Icon(Icons.chevron_left), onPressed: () => _shiftMonth(-1)),
          Expanded(
            child: InkWell(
              onTap: _pickMonth,
              child: Column(children: [
                Text(_monthName.format(_month), style: _T.display(size: 16)),
                if (_isCurrentMonth) Text('so far this month', style: _T.body(size: 11, color: AppColors.muted)),
              ]),
            ),
          ),
          IconButton(
            icon: const Icon(Icons.chevron_right),
            onPressed: _isCurrentMonth ? null : () => _shiftMonth(1),
          ),
        ]),
      );

  Future<void> _pickMonth() async {
    final picked = await showDatePicker(
      context: context,
      initialDate: _month,
      firstDate: DateTime(2020),
      lastDate: DateTime.now(),
      helpText: 'Pick any day in the month',
    );
    if (picked != null) setState(() => _month = DateTime(picked.year, picked.month));
  }

  List<Widget> _body(MonthlySalesReport r) {
    if (r.products.isEmpty) {
      return [
        Container(
          decoration: _card(),
          padding: const EdgeInsets.all(28),
          child: Column(children: [
            const Icon(Icons.bar_chart, size: 40, color: AppColors.muted),
            const SizedBox(height: 8),
            Text('No sales in ${_monthName.format(_month)}', style: _T.body(color: AppColors.muted)),
          ]),
        ),
      ];
    }
    final rows = _sorted(r);
    final maxUnits = r.products.first.units;
    final notSold = _notSold(r);
    return [
      _summary(r),
      const SizedBox(height: 14),
      _bestSellers(r),
      const SizedBox(height: 20),
      Row(children: [
        Expanded(child: Text('All products', style: _T.display(size: 15))),
        _sortChip('Units', _SortBy.units),
        const SizedBox(width: 6),
        _sortChip('Sales', _SortBy.value),
        const SizedBox(width: 6),
        _sortChip('Profit', _SortBy.profit),
      ]),
      const SizedBox(height: 10),
      TextField(
        onChanged: (v) => setState(() => _search = v),
        decoration: InputDecoration(
          hintText: 'Search product',
          prefixIcon: const Icon(Icons.search, size: 20),
          isDense: true,
          filled: true,
          fillColor: Colors.white,
          border: OutlineInputBorder(
            borderRadius: BorderRadius.circular(AppRadius.field),
            borderSide: const BorderSide(color: AppColors.border),
          ),
          enabledBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(AppRadius.field),
            borderSide: const BorderSide(color: AppColors.border),
          ),
        ),
      ),
      const SizedBox(height: 10),
      for (final p in rows) _productRow(p, r.products.indexOf(p) + 1, maxUnits, r.units),
      if (rows.isEmpty)
        Padding(
          padding: const EdgeInsets.all(16),
          child: Center(child: Text('No product matches "$_search"', style: _T.body(color: AppColors.muted))),
        ),
      if (notSold.isNotEmpty && _search.isEmpty) ...[
        const SizedBox(height: 20),
        Text('Not sold this month (${notSold.length})', style: _T.display(size: 15)),
        const SizedBox(height: 8),
        Container(
          decoration: _card(),
          padding: const EdgeInsets.all(12),
          child: Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              for (final p in notSold)
                Chip(
                  label: Text(p.name, style: _T.body(size: 12)),
                  backgroundColor: AppColors.bg,
                  side: const BorderSide(color: AppColors.border),
                  visualDensity: VisualDensity.compact,
                ),
            ],
          ),
        ),
      ],
    ];
  }

  Widget _summary(MonthlySalesReport r) {
    final tiles = [
      ('Units sold', _num(r.units), r.foc > 0 ? '+ ${_num(r.foc)} free' : null),
      ('Sales value', 'Rs ${_money.format(r.value)}', 'before discounts'),
      ('Products sold', '${r.products.length}', null),
      ('Invoices', '${r.invoiceCount}', '${r.shopCount} shops'),
      if (r.cost > 0) ('Est. profit', 'Rs ${_money.format(r.value - r.cost)}', r.costKnown ? null : 'some costs missing'),
    ];
    return LayoutBuilder(builder: (context, c) {
      final perRow = c.maxWidth > 700 ? 5 : (c.maxWidth > 420 ? 3 : 2);
      final w = (c.maxWidth - (perRow - 1) * 10) / perRow;
      return Wrap(spacing: 10, runSpacing: 10, children: [
        for (final t in tiles)
          Container(
            width: w,
            decoration: _card(),
            padding: const EdgeInsets.all(12),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(t.$1, style: _T.body(size: 12, color: AppColors.muted)),
              const SizedBox(height: 4),
              Text(t.$2, style: _T.display(size: 17), overflow: TextOverflow.ellipsis),
              if (t.$3 != null) Text(t.$3!, style: _T.body(size: 11, color: AppColors.muted)),
            ]),
          ),
      ]);
    });
  }

  Widget _bestSellers(MonthlySalesReport r) {
    final byUnits = r.topByUnits!;
    final byValue = r.topByValue!;
    Widget tile(String label, ProductMonthSales p, String figure) => Expanded(
          child: Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: AppColors.amberBg,
              borderRadius: BorderRadius.circular(AppRadius.card),
              border: Border.all(color: AppColors.amber.withValues(alpha: 0.4)),
            ),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Row(children: [
                const Icon(Icons.emoji_events, size: 16, color: AppColors.amberDark),
                const SizedBox(width: 6),
                Flexible(child: Text(label, style: _T.body(size: 12, color: AppColors.amberDark, w: FontWeight.w600))),
              ]),
              const SizedBox(height: 6),
              Text(p.name, style: _T.display(size: 15), maxLines: 2, overflow: TextOverflow.ellipsis),
              const SizedBox(height: 2),
              Text(figure, style: _T.body(size: 12, color: AppColors.muted)),
            ]),
          ),
        );
    return Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
      tile('Highest selling (units)', byUnits, '${_num(byUnits.units)} units'),
      const SizedBox(width: 10),
      tile('Highest selling (sales)', byValue, 'Rs ${_money.format(byValue.value)}'),
    ]);
  }

  Widget _sortChip(String label, _SortBy by) => ChoiceChip(
        label: Text(label, style: _T.body(size: 12, color: _sortBy == by ? Colors.white : AppColors.text)),
        selected: _sortBy == by,
        selectedColor: AppColors.navy,
        backgroundColor: Colors.white,
        side: const BorderSide(color: AppColors.border),
        showCheckmark: false,
        visualDensity: VisualDensity.compact,
        onSelected: (_) => setState(() => _sortBy = by),
      );

  Widget _productRow(ProductMonthSales p, int rank, num maxUnits, num totalUnits) {
    final share = totalUnits > 0 ? p.units / totalUnits * 100 : 0;
    final change = p.changePct;
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      decoration: _card(),
      padding: const EdgeInsets.all(12),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Container(
            width: 26,
            height: 26,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: rank <= 3 ? AppColors.amber : AppColors.bg,
              borderRadius: BorderRadius.circular(13),
            ),
            child: Text('$rank', style: _T.body(size: 12, w: FontWeight.w700, color: rank <= 3 ? Colors.white : AppColors.text)),
          ),
          const SizedBox(width: 10),
          Expanded(child: Text(p.name, style: _T.body(size: 14, w: FontWeight.w600), overflow: TextOverflow.ellipsis)),
          Text('${_num(p.units)} units', style: _T.body(size: 14, w: FontWeight.w700)),
        ]),
        const SizedBox(height: 8),
        ClipRRect(
          borderRadius: BorderRadius.circular(3),
          child: LinearProgressIndicator(
            value: maxUnits > 0 ? (p.units / maxUnits).clamp(0, 1).toDouble() : 0,
            minHeight: 6,
            color: rank == 1 ? AppColors.amber : AppColors.navyMid,
            backgroundColor: AppColors.bg,
          ),
        ),
        const SizedBox(height: 8),
        Wrap(spacing: 14, runSpacing: 4, children: [
          _fact('Sales', 'Rs ${_money.format(p.value)}'),
          if (p.cost > 0) _fact('Profit', 'Rs ${_money.format(p.profit)}', color: p.profit >= 0 ? AppColors.green : AppColors.red),
          if (p.foc > 0) _fact('Free', _num(p.foc)),
          _fact('Share', '${share.toStringAsFixed(1)}%'),
          _fact('Shops', '${p.shops.length}'),
          _fact('Invoices', '${p.invoices.length}'),
          if (change != null)
            _fact('vs last month', '${change >= 0 ? '+' : ''}${change.toStringAsFixed(0)}%',
                color: change >= 0 ? AppColors.green : AppColors.red)
          else if (p.units > 0)
            _fact('vs last month', 'new', color: AppColors.blue),
        ]),
      ]),
    );
  }

  Widget _fact(String label, String value, {Color? color}) => Text.rich(TextSpan(children: [
        TextSpan(text: '$label ', style: _T.body(size: 12, color: AppColors.muted)),
        TextSpan(text: value, style: _T.body(size: 12, w: FontWeight.w600, color: color)),
      ]));

  BoxDecoration _card() => BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(AppRadius.card),
        border: Border.all(color: AppColors.border),
      );

  Future<void> _print(MonthlySalesReport r) async {
    final profile = await loadCompanyProfile();
    if (!mounted) return;
    final month = _monthName.format(_month);
    await showPrintPreview(
      context,
      title: 'Sales report: $month',
      fileName: 'Sales_report_${DateFormat('yyyy_MM').format(_month)}.pdf',
      buildPdf: () {
        final doc = pw.Document();
        final showProfit = r.cost > 0;
        final headers = ['#', 'Product', 'Units', 'Free', 'Sales (Rs)', if (showProfit) 'Profit (Rs)', 'Share', 'Shops'];
        final data = [
          for (var i = 0; i < r.products.length; i++)
            [
              '${i + 1}',
              r.products[i].name,
              _num(r.products[i].units),
              _num(r.products[i].foc),
              _money.format(r.products[i].value),
              if (showProfit) _money.format(r.products[i].profit),
              r.units > 0 ? '${(r.products[i].units / r.units * 100).toStringAsFixed(1)}%' : '',
              '${r.products[i].shops.length}',
            ],
        ];
        doc.addPage(pw.MultiPage(
          pageFormat: PdfPageFormat.a4,
          margin: const pw.EdgeInsets.all(28),
          build: (_) => [
            pw.Text(profile.name, style: pw.TextStyle(fontSize: 16, fontWeight: pw.FontWeight.bold)),
            pw.SizedBox(height: 2),
            pw.Text('Product sales report - $month'),
            pw.SizedBox(height: 10),
            pw.Text('Units sold: ${_num(r.units)}    Sales: Rs ${_money.format(r.value)}    '
                'Products: ${r.products.length}    Invoices: ${r.invoiceCount}    Shops: ${r.shopCount}'),
            pw.SizedBox(height: 4),
            pw.Text('Highest selling: ${r.topByUnits!.name} (${_num(r.topByUnits!.units)} units); '
                'by sales: ${r.topByValue!.name} (Rs ${_money.format(r.topByValue!.value)})'),
            pw.SizedBox(height: 12),
            pw.TableHelper.fromTextArray(
              headers: headers,
              data: data,
              headerStyle: pw.TextStyle(fontWeight: pw.FontWeight.bold, fontSize: 9),
              cellStyle: const pw.TextStyle(fontSize: 9),
              headerDecoration: const pw.BoxDecoration(color: PdfColors.grey300),
              cellAlignments: {
                for (var c = 2; c < headers.length; c++) c: pw.Alignment.centerRight,
              },
            ),
          ],
        ));
        return doc.save();
      },
    );
  }
}
