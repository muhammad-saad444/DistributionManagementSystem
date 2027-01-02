// ignore_for_file: prefer_const_constructors, prefer_const_literals_to_create_immutables

import 'package:an_agency/core/ui/app_theme.dart';
import 'package:an_agency/core/account/signed_in.dart';
import 'package:an_agency/core/export/print_preview.dart';
import 'package:an_agency/features/dsr/data/dsr_data.dart';
import 'package:an_agency/features/dsr/data/dsr_pdf.dart';
import 'package:an_agency/features/dsr/data/saved_reports.dart';
import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:pdf/widgets.dart' as pw;

// Delete this block and import your shared _Tokens file if you already have one.
class _Tokens {
  static Color get navy => AppColors.navy;
  static Color get navyDark => AppColors.navyDark;
  static Color get amber => AppColors.amber;
  static Color get bg => AppColors.bg;
  static Color get border => AppColors.border;
  static Color get textDark => AppColors.text;
  static Color get muted => AppColors.muted;
  static Color get error => AppColors.red;
}

class DsrReportsPage extends StatefulWidget {
  const DsrReportsPage({super.key});
  @override
  State<DsrReportsPage> createState() => _DsrReportsPageState();
}

class _DsrReportsPageState extends State<DsrReportsPage> {
  InvoiceDsrReport? _todayReport;
  bool _busy = false;

  // The day being reported on. Defaults to today; the calendar button picks another day, e.g. tomorrow,
  // when invoices are entered in advance with a later Sales Date.
  DateTime _reportDate = DateTime.now();

  bool get _isToday {
    final n = DateTime.now();
    return _reportDate.year == n.year && _reportDate.month == n.month && _reportDate.day == n.day;
  }

  Future<void> _pickReportDate() async {
    final now = DateTime.now();
    final picked = await showDatePicker(
      context: context,
      initialDate: _reportDate,
      firstDate: DateTime(2023),
      lastDate: now.add(const Duration(days: 365)),
      helpText: "Report for which Sales Date?",
    );
    if (picked == null || !mounted) return;
    setState(() { _reportDate = picked; _todayReport = null; });
    await _loadTodayReport(); // show that day's saved report if there is one
  }

  @override
  Widget build(BuildContext context) {
    final todayStr = _todayStr();

    return Scaffold(
      backgroundColor: _Tokens.bg,
      appBar: AppBar(
        elevation: 0,
        centerTitle: false,
        title: Text(
          'Daily Sales Report — $todayStr',
          style: GoogleFonts.inter(
            fontWeight: FontWeight.w600,
            fontSize: 18,
            color: AppColors.text,
          ),
        ),
        actions: [
          IconButton(
            tooltip: "Change date",
            icon: const Icon(Icons.calendar_month_outlined),
            color: AppColors.text,
            onPressed: _busy ? null : _pickReportDate,
          ),
          IconButton(
            tooltip: 'Load saved DSR',
            icon: const Icon(Icons.cloud_download_outlined),
            color: AppColors.text,
            onPressed: _busy ? null : _loadTodayReport,
          ),
          IconButton(
            tooltip: 'Print Preview',
            icon: const Icon(Icons.print_outlined),
            color: AppColors.text,
            onPressed: (_todayReport == null || _busy) ? null : _showPrintPreview,
          ),
          const SizedBox(width: 4),
        ],
      ),
      floatingActionButton: _busy
          ? null
          : Container(
        margin: const EdgeInsets.only(bottom: 6, right: 4),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(14),
          boxShadow: [
            BoxShadow(
              color: Brand.navy.withOpacity(0.18),
              blurRadius: 14,
              offset: const Offset(0, 6),
            ),
          ],
        ),
        child: FloatingActionButton.extended(
          backgroundColor: AppColors.amberFill,
          foregroundColor: _Tokens.navyDark,
          elevation: 0,
          icon: const Icon(Icons.calculate_outlined),
          label: Text(
            _isToday ? 'Compute Today' : 'Compute ${_todaySalesDate()}',
            style: GoogleFonts.inter(fontWeight: FontWeight.w600),
          ),
          onPressed: _computeTodayAndShow,
        ),
      ),
      body: _busy
          ? Center(child: CircularProgressIndicator(color: _Tokens.navy))
          : _todayReport == null
          ? _empty()
          // One vertical scroll for the whole page: the summary first, then the full table (all rows,
          // BONUS and TOTAL included) however many entries the day has. The table scrolls sideways in its card.
          : SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(14, 14, 14, 90),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _summaryCard(_todayReport!),
            const SizedBox(height: 16),
            _reportView(_todayReport!),
          ],
        ),
      ),
    );
  }

  Widget _empty() => Center(
    child: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          padding: const EdgeInsets.all(18),
          decoration: BoxDecoration(
            color: _Tokens.navy.withOpacity(0.06),
            shape: BoxShape.circle,
          ),
          child: Icon(Icons.summarize_outlined,
              size: 40, color: _Tokens.navy.withOpacity(0.6)),
        ),
        const SizedBox(height: 16),
        Text(
          "No DSR loaded",
          style: GoogleFonts.inter(
            fontWeight: FontWeight.w600,
            fontSize: 15,
            color: _Tokens.textDark,
          ),
        ),
        const SizedBox(height: 6),
        Text(
          "Compute or load the report for ${_todaySalesDate()}.\nUse the calendar button for another day.",
          textAlign: TextAlign.center,
          style: GoogleFonts.inter(fontSize: 13, color: _Tokens.muted),
        ),
      ],
    ),
  );

  // ----------------------
  // DSR TABLE VIEW
  // ----------------------
  Widget _reportView(InvoiceDsrReport report) {
    final rows = report.rows;
    final allProducts = <String>{};
    for (var r in rows) allProducts.addAll(r.productQty.keys);
    final productList = allProducts.toList()..sort();

    return Container(
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: _Tokens.border),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withOpacity(0.04),
            blurRadius: 10,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      padding: const EdgeInsets.all(16),
      child: _FullWidthScroll(
        child: DataTable(
          headingRowColor: MaterialStateProperty.all(_Tokens.navy.withOpacity(0.06)),
          columnSpacing: 22,
          headingTextStyle: GoogleFonts.inter(
            fontWeight: FontWeight.w600,
            color: _Tokens.navy,
            fontSize: 13,
          ),
          dataTextStyle: GoogleFonts.inter(fontSize: 13, color: _Tokens.textDark),
          columns: [
            const DataColumn(label: Text("Invoice #")),
            const DataColumn(label: Text("Customer")),
            ...productList.map((p) => DataColumn(label: Text(p), numeric: true)),
            const DataColumn(label: Text("Total Sale"), numeric: true),
            const DataColumn(label: Text("Discount"), numeric: true),
            const DataColumn(label: Text("Net Sale"), numeric: true),
          ],
          rows: List.generate(rows.length, (i) {
            final r = rows[i];
            return DataRow(
              cells: [
                DataCell(Text(r.invoiceNumber.isEmpty ? "-" : r.invoiceNumber)),
                DataCell(Text(r.customer)),
                ...productList.map((p) {
                  int q = r.productQty[p] ?? 0;
                  int ret = r.returnQty[p] ?? 0;
                  String display = ret > 0 ? "$q (R:$ret)" : "$q";
                  return DataCell(
                    Text(
                      display,
                      style: GoogleFonts.inter(
                        fontSize: 13,
                        color: ret > 0 ? _Tokens.error : _Tokens.textDark,
                        fontWeight: ret > 0 ? FontWeight.w600 : FontWeight.normal,
                      ),
                    ),
                  );
                }),
                DataCell(Text(_formatInt(r.totalSale))),
                DataCell(Text(_formatInt(r.discount))),
                DataCell(Text(
                  _formatInt(r.netSale),
                  style: GoogleFonts.inter(fontWeight: FontWeight.w600, color: _Tokens.navy),
                )),
              ],
            );
          })
            ..addAll(_summaryRows(rows, productList)),
        ),
      ),
    );
  }

  // ----------------------
  // SUMMARY CARD
  // ----------------------
  Widget _summaryCard(InvoiceDsrReport report) {
    final totalSale = _formatInt(report.rows.fold<double>(0, (a, b) => a + b.totalSale));
    final netSale = _formatInt(report.rows.fold<double>(0, (a, b) => a + b.netSale));

    return Container(
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: _Tokens.border),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withOpacity(0.04),
            blurRadius: 10,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      padding: const EdgeInsets.all(18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            _isToday ? "Today's Summary" : "Summary · ${_todaySalesDate()}",
            style: GoogleFonts.inter(
              fontWeight: FontWeight.w700,
              fontSize: 16,
              color: _Tokens.navy,
            ),
          ),
          const SizedBox(height: 14),
          Row(
            children: [
              _summaryBox("Total Invoices", "${report.rows.length}", Icons.receipt_long_outlined),
              const SizedBox(width: 12),
              _summaryBox("Total Sale", totalSale, Icons.point_of_sale_outlined),
              const SizedBox(width: 12),
              _summaryBox("Net Sale", netSale, Icons.payments_outlined, highlight: true),
            ],
          ),
        ],
      ),
    );
  }

  Widget _summaryBox(String title, String value, IconData icon, {bool highlight = false}) {
    return Expanded(
      child: Container(
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: highlight ? _Tokens.amber.withOpacity(0.14) : _Tokens.navy.withOpacity(0.05),
          borderRadius: BorderRadius.circular(12),
          border: Border.all(
            color: highlight ? _Tokens.amber.withOpacity(0.4) : _Tokens.border,
          ),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(icon, size: 18, color: highlight ? _Tokens.amber : _Tokens.navy),
            const SizedBox(height: 10),
            Text(
              title,
              style: GoogleFonts.inter(fontSize: 12, fontWeight: FontWeight.w600, color: _Tokens.muted),
            ),
            const SizedBox(height: 6),
            Text(
              value,
              style: GoogleFonts.inter(fontSize: 17, fontWeight: FontWeight.w700, color: _Tokens.textDark),
            ),
          ],
        ),
      ),
    );
  }

  /// BONUS (free units per product) and TOTAL rows under the invoices. Net sale comes from the
  /// invoices' priced quantities only; bonus units are never added to it.
  List<DataRow> _summaryRows(List<InvoiceDsrRow> rows, List<String> productList) {
    final bold = GoogleFonts.inter(fontSize: 13, fontWeight: FontWeight.w700, color: _Tokens.textDark);
    return [
      DataRow(
        color: MaterialStateProperty.all(_Tokens.amber.withOpacity(0.12)),
        cells: [
          const DataCell(Text("")),
          DataCell(Text("FOC", style: bold)),
          ...productList.map((p) => DataCell(Text(_fmtQty(rows.fold<double>(0, (s, r) => s + (r.bonusQty[p] ?? 0))), style: bold))),
          const DataCell(Text("")), const DataCell(Text("")), const DataCell(Text("")),
        ],
      ),
      DataRow(
        color: MaterialStateProperty.all(_Tokens.navy.withOpacity(0.05)),
        cells: [
          const DataCell(Text("")),
          DataCell(Text("TOTAL", style: bold)),
          ...productList.map((p) => DataCell(Text("${rows.fold<int>(0, (s, r) => s + (r.productQty[p] ?? 0))}", style: bold))),
          DataCell(Text(_formatInt(rows.fold(0.0, (a, b) => a + b.totalSale)), style: bold)),
          DataCell(Text(_formatInt(rows.fold(0.0, (a, b) => a + b.discount)), style: bold)),
          DataCell(Text(_formatInt(rows.fold(0.0, (a, b) => a + b.netSale)),
              style: GoogleFonts.inter(fontSize: 13, fontWeight: FontWeight.w700, color: _Tokens.navy))),
        ],
      ),
    ];
  }

  // ----------------------
  // PDF BUILDER (unchanged logic)
  // ----------------------
  Future<pw.Document> _buildPdf(InvoiceDsrReport rep) => buildDsrPdf(rep);

  // ----------------------
  // PRINT PREVIEW MODAL
  // ----------------------
  void _showPrintPreview() {
    final report = _todayReport;
    if (report == null) return;
    showPrintPreview(
      context,
      title: "DSR Print Preview",
      buildPdf: () async => (await _buildPdf(report)).save(),
      fileName: "DSR_${_todayStr()}.pdf",
    );
  }

  // ----------------------
  // Core Flows (unchanged logic)
  // ----------------------
  Future<void> _computeTodayAndShow() async {
    setState(() => _busy = true);
    try {
      final user = signedIn;
      if (user == null) throw Exception("Not logged in");
      final rep = await computeDsr(userId: user.uid, userEmail: user.email, day: _reportDate);
      _todayReport = rep;
      final reached = await saveDsr(rep);
      setState(() {});
      _toast(reached
          ? 'Computed & saved DSR for ${_todaySalesDate()}'
          : 'DSR for ${_todaySalesDate()} saved on this phone. It will sync when the signal allows.');
    } catch (e) {
      _toast('Compute failed: $e', err: true);
    } finally {
      setState(() => _busy = false);
    }
  }

  Future<void> _loadTodayReport() async {
    setState(() => _busy = true);
    try {
      final user = signedIn;
      if (user == null) return;
      final saved = await readSavedDsr(user.uid, _reportDate);
      if (saved != null) {
        setState(() => _todayReport = saved);
        _toast("Loaded saved DSR");
      } else {
        _toast("No DSR saved for ${_todaySalesDate()} yet. Tap Compute.");
      }
    } finally {
      setState(() => _busy = false);
    }
  }

  /// The report date as yyyy-MM-dd (saved report ID, title, PDF name).
  String _todayStr() => reportDay(_reportDate);

  /// The report date in the invoices' Sales Date format (dd-MM-yyyy).
  String _todaySalesDate() => salesDayText(_reportDate);

  String _formatInt(double v) => v.toInt().toString();
  /// Bonus can be fractional: 2 -> "2", 2.5 -> "2.5".
  String _fmtQty(num v) => v == v.roundToDouble() ? v.toInt().toString() : v.toStringAsFixed(2).replaceFirst(RegExp(r'0+$'), '');
  void _toast(String msg, {bool err = false}) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(msg, style: GoogleFonts.inter()),
        backgroundColor: err ? AppColors.redFill : AppColors.navyFill,
        behavior: SnackBarBehavior.floating,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
      ),
    );
  }
}

/// Lets a table fill the width of its card, and scroll sideways only when it is wider than the card.
class _FullWidthScroll extends StatelessWidget {
  final Widget child;
  const _FullWidthScroll({required this.child});

  @override
  Widget build(BuildContext context) => LayoutBuilder(
        builder: (context, constraints) => SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: ConstrainedBox(constraints: BoxConstraints(minWidth: constraints.maxWidth), child: child),
        ),
      );
}
