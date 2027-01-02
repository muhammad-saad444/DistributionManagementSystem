import 'package:an_agency/core/ui/app_theme.dart';
import 'package:an_agency/core/account/account.dart';
import 'package:an_agency/features/areas/data/report_areas.dart';
import 'package:an_agency/core/export/print_preview.dart';
import 'package:an_agency/core/account/signed_in.dart';
import 'package:an_agency/features/dsr/data/saved_reports.dart';
import 'package:an_agency/features/load_sheets/data/load_sheet_data.dart';
import 'package:an_agency/features/load_sheets/data/load_sheet_pdf.dart';
import 'package:an_agency/features/users/data/logins.dart';
import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:pdf/widgets.dart' as pw;

// If you already have a shared _Tokens class (as used in your other screens),
// delete this block and just import that file instead — keep the same names.
class _Tokens {
  static Color get navy => AppColors.navy;
  static Color get navyDark => AppColors.navyDark;
  static Color get amber => AppColors.amber;
  static Color get bg => AppColors.bg;
  static Color get border => AppColors.border;
  static Color get textDark => AppColors.text;
  static Color get muted => AppColors.muted;
}

class LoadSheetPage extends StatefulWidget {
  const LoadSheetPage({super.key});

  @override
  State<LoadSheetPage> createState() => _LoadSheetPageState();
}

class _LoadSheetPageState extends State<LoadSheetPage> {
  LoadSheet? _todaySheet;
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
    setState(() { _reportDate = picked; _todaySheet = null; });
    await _loadToday(); // show that day's saved report if there is one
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
          "Load Sheet — $todayStr",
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
            tooltip: "Load Saved Sheet",
            icon: const Icon(Icons.cloud_download_outlined),
            color: AppColors.text,
            onPressed: _busy ? null : _loadToday,
          ),
          IconButton(
            tooltip: "Print Preview",
            icon: const Icon(Icons.print_outlined),
            color: AppColors.text,
            onPressed: (_todaySheet == null || _busy) ? null : _printToday,
          ),
          const SizedBox(width: 4),
        ],
      ),
      floatingActionButton: _busy
          ? null
          : Container(
        margin: const EdgeInsets.only(bottom: 20, right: 10),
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
          onPressed: _computeToday,
          icon: const Icon(Icons.calculate_outlined),
          label: Text(
            _isToday ? "Compute Today" : "Compute ${_todaySalesDate()}",
            style: GoogleFonts.inter(fontWeight: FontWeight.w600),
          ),
        ),
      ),
      body: _busy
          ? Center(
        child: CircularProgressIndicator(color: _Tokens.navy),
      )
          : _todaySheet == null
          ? _empty()
          // One vertical scroll for the whole page: the summary first, then the full table (all rows,
          // BONUS and TOTAL included) however many entries the day has. The table scrolls sideways in its card.
          : SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(14, 14, 14, 140),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _summaryCard(_todaySheet!),
            const SizedBox(height: 16),
            _sheetView(_todaySheet!),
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
          child: Icon(Icons.receipt_long_outlined,
              size: 40, color: _Tokens.navy.withOpacity(0.6)),
        ),
        const SizedBox(height: 16),
        Text(
          "No load sheet yet",
          style: GoogleFonts.inter(
            fontWeight: FontWeight.w600,
            fontSize: 15,
            color: _Tokens.textDark,
          ),
        ),
        const SizedBox(height: 6),
        Text(
          "Tap Compute to generate the load sheet for ${_todaySalesDate()}.\nUse the calendar button for another day.",
          textAlign: TextAlign.center,
          style: GoogleFonts.inter(fontSize: 13, color: _Tokens.muted),
        ),
      ],
    ),
  );

  Widget _sheetView(LoadSheet s) {
    final rows = [...s.items]..sort((a, b) => a.productName.compareTo(b.productName));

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
          columnSpacing: 24,
          headingRowColor: MaterialStateProperty.all(_Tokens.navy.withOpacity(0.06)),
          headingTextStyle: GoogleFonts.inter(
            fontWeight: FontWeight.w600,
            color: _Tokens.navy,
            fontSize: 13,
          ),
          dataTextStyle: GoogleFonts.inter(
            fontSize: 13,
            color: _Tokens.textDark,
          ),
          columns: const [
            DataColumn(label: Text("Product")),
            DataColumn(label: Text("Qty"), numeric: true),
            DataColumn(label: Text("FOC"), numeric: true),
            DataColumn(label: Text("Amount (PKR)"), numeric: true),
          ],
          rows: rows
              .map(
                (r) => DataRow(cells: [
              DataCell(Text(r.productName)),
              DataCell(Text("${r.qty}")),
              DataCell(Text(_fmtQty(r.bns))),
              DataCell(Text(_fmtMoney(r.amount))),
            ]),
          )
              .toList(),
        ),
      ),
    );
  }

  Widget _summaryCard(LoadSheet s) {
    final tiles = [
      _summaryBox("Unique Products", "${s.totals.uniqueProducts}", Icons.category_outlined),
      _summaryBox("Total Qty", "${s.totals.sumQty}", Icons.inventory_2_outlined),
      _summaryBox("Total FOC", _fmtQty(s.totals.sumBns), Icons.card_giftcard_outlined),
      _summaryBox("Total Sale", _fmtMoney(s.totals.sumAmount), Icons.payments_outlined,
          highlight: true),
    ];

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
      padding: const EdgeInsets.symmetric(vertical: 20, horizontal: 18),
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
          const SizedBox(height: 16),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: tiles
                .map((t) => Expanded(
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 6),
                child: t,
              ),
            ))
                .toList(),
          ),
        ],
      ),
    );
  }

  Widget _summaryBox(String title, String value, IconData icon, {bool highlight = false}) {
    return Container(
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
            style: GoogleFonts.inter(
              fontSize: 12,
              fontWeight: FontWeight.w600,
              color: _Tokens.muted,
            ),
          ),
          const SizedBox(height: 6),
          Text(
            value,
            style: GoogleFonts.inter(
              fontSize: 20,
              fontWeight: FontWeight.w700,
              color: _Tokens.textDark,
            ),
          ),
        ],
      ),
    );
  }

  // -------------------- CORE ACTIONS (unchanged logic) --------------------

  Future<void> _computeToday() async {
    setState(() => _busy = true);
    try {
      final user = signedIn;
      if (user == null) throw Exception("Not logged in");
      final sheet = await computeLoadSheet(userId: user.uid, userEmail: user.email, day: _reportDate);
      _todaySheet = sheet;

      final reached = await saveLoadSheet(sheet);

      setState(() {});
      _toast(reached
          ? "Computed & saved load sheet for ${_todaySalesDate()}"
          : "Load sheet for ${_todaySalesDate()} saved on this phone. It will sync when the signal allows.");
    } catch (e) {
      _toast("Compute failed: $e", err: true);
    } finally {
      setState(() => _busy = false);
    }
  }

  Future<void> _loadToday() async {
    setState(() => _busy = true);
    try {
      final user = signedIn;
      if (user == null) return;

      final saved = await readSavedLoadSheet(user.uid, _reportDate);

      if (saved == null) {
        _toast("No load sheet saved for ${_todaySalesDate()} yet. Tap Compute.");
        return;
      }

      _todaySheet = saved;
      setState(() {});
      _toast("Loaded saved load sheet");
    } finally {
      setState(() => _busy = false);
    }
  }

  Future<void> _printToday() async {
    final s = _todaySheet;
    if (s == null) return;

    try {
      final doc = await _buildPdf(s);
      if (!mounted) return;
      await showPrintPreview(
        context,
        title: "Load Sheet Preview",
        buildPdf: doc.save,
        fileName: "LoadSheet_${s.dateStr}.pdf",
      );
    } catch (e) {
      _toast("Print failed: $e", err: true);
    }
  }

  Future<String> _getUsernameFromSessionsByEmail(String? email) async {
    try {
      final login = await readLoginByEmail(email, quick: true);
      return login == null ? "Unknown" : (login["username"] ?? "").toString().trim();
    } catch (_) {
      return "Unknown"; // print without the name rather than not at all
    }
  }

  Future<String> _getAreasForTodayByUser(String userId) => bookerDayAreas(userId, _todaySalesDate());

  // -------------------- PDF (unchanged logic) --------------------

  Future<pw.Document> _buildPdf(LoadSheet s) async {
    final pdf = pw.Document();
    // The sheet keeps its areas from when it was computed; older saved sheets may not have them.
    final username = _getUsernameFromSessionsByEmail(s.userEmail); // read alongside the areas
    final printedAreas = s.areas.trim().isNotEmpty && s.areas != '-'
        ? s.areas
        : (s.userId == null ? "-" : await _getAreasForTodayByUser(s.userId!));
    final printedUsername = await username;
    pdf.addPage(
      pw.MultiPage(
        pageFormat: loadSheetPageFormat,
        build: (context) => loadSheetPdfContent(
          company: Account.companyName,
          dateStr: s.dateStr,
          booker: "$printedUsername (${s.userEmail ?? "-"})",
          areas: printedAreas,
          rows: s.items.map((r) => LoadSheetPdfRow(product: r.productName, qty: r.qty, bonus: r.bns, amount: r.amount)).toList(),
          netAmount: s.totals.sumAmount,
        ),
      ),
    );

    return pdf;
  }

  // -------------------- UTILS (unchanged logic) --------------------

  /// The report date as yyyy-MM-dd (saved report ID, title, PDF name).
  String _todayStr() => reportDay(_reportDate);

  /// The report date in the invoices' Sales Date format (dd-MM-yyyy).
  String _todaySalesDate() => salesDayText(_reportDate);

  String _fmtMoney(double v) => v.toInt().toString();

  /// Whole numbers without ".0", fractions to at most 2 decimals (2 -> "2", 2.5 -> "2.5").
  String _fmtQty(num v) {
    if (v == v.roundToDouble()) return v.toInt().toString();
    return v.toStringAsFixed(2).replaceFirst(RegExp(r'0+$'), '');
  }

  void _toast(String msg, {bool err = false}) {
    if (!mounted) return;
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
