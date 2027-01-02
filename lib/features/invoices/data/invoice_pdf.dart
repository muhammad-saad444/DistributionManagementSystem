// The printed invoice, the same for the office and the booker: the company's details (name,
// address, NTN, STRN), the shop's (area, contact, NTN or CNIC), the goods, the discount, sales
// tax when the invoice has it, the amount in words, the company's note and signature lines.
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:intl/intl.dart';

import 'package:an_agency/core/account/account.dart';
import 'package:an_agency/features/khata/data/khata_data.dart' show shopNameSpellings;
import 'package:an_agency/features/company/data/company_profile.dart';
import 'package:an_agency/features/invoices/data/invoice_tax.dart';
import 'package:an_agency/features/products/data/packs.dart';

/// The shop as the invoice shows it (from the customers list).
class Buyer {
  final String name;
  final String contact;
  final String ntn;
  final String cnic;
  final double creditLimit; // Rs; 0 = no limit
  const Buyer({this.name = '', this.contact = '', this.ntn = '', this.cnic = '', this.creditLimit = 0});
}

/// [v] when it's a real number of at least [digits] digits. The shop form insists on a phone, CNIC
/// and NTN, so many shops were saved with fillers ("0", "ooo", "no", "00000-0000000-0").
String _realNumber(dynamic v, int digits) {
  final t = '${v ?? ''}'.trim();
  final d = t.replaceAll(RegExp(r'\D'), '');
  return d.length >= digits && d.split('').toSet().length > 1 ? t : '';
}

String _same(dynamic v) => '${v ?? ''}'.trim().replaceAll(RegExp(r'\s+'), ' ').toLowerCase();

/// The shop an invoice was made for, from [shops] with its name. Several shops can share a name:
/// the booker's own ([userId] or [booker]) come first, then those in the invoice's [area]. A
/// detail they still differ on is left out, so one shop's CNIC is never printed for another.
Buyer? pickBuyer(List<Map<String, dynamic>> shops, {String userId = '', String booker = '', String area = ''}) {
  if (shops.isEmpty) return null;
  var left = shops;
  void prefer(bool Function(Map<String, dynamic>) test) {
    final some = left.where(test).toList();
    if (some.isNotEmpty) left = some;
  }

  prefer((m) => (userId.isNotEmpty && m['salesmanUid'] == userId) || (booker.trim().isNotEmpty && _same(m['salesman']) == _same(booker)));
  if (area.trim().isNotEmpty) prefer((m) => _same(m['area']) == _same(area));

  String agreed(String Function(Map<String, dynamic>) value) {
    final found = {for (final m in left) value(m)}..remove('');
    return found.length == 1 ? found.first : '';
  }

  return Buyer(
    name: '${left.first['name'] ?? ''}'.trim(),
    contact: agreed((m) => _realNumber(m['contact'], 7)),
    ntn: agreed((m) => _realNumber(m['ntn'], 5)),
    cnic: agreed((m) => _realNumber(m['cnic'], 13)),
    creditLimit: _n(agreed((m) => _n(m['creditLimit']) > 0 ? '${m['creditLimit']}' : '')),
  );
}

final Map<String, List<Map<String, dynamic>>> _shops = {}; // by name
DateTime _shopsSince = DateTime(0);

/// The shop called [name] in the customers list, if it's there (see [pickBuyer]).
Future<Buyer?> loadBuyer(String name, {String userId = '', String booker = '', String area = ''}) async {
  final key = name.trim();
  if (key.isEmpty) return null;
  // Kept for a few minutes (printing many invoices at once), so a new credit limit or phone shows.
  if (DateTime.now().difference(_shopsSince) > const Duration(minutes: 5)) {
    _shops.clear();
    _shopsSince = DateTime.now();
  }
  try {
    // Most shops were saved with a space after their name.
    final shops = _shops[key] ??= [
      for (final d in (await companyCol('customers').where('name', whereIn: shopNameSpellings(key)).get()).docs) d.data(),
    ];
    return pickBuyer(shops, userId: userId, booker: booker, area: area);
  } catch (_) {
    return null; // e.g. no access: print without the shop's details
  }
}

/// Everything an invoice needs printed, read once. [booker]: who booked it, by name.
Future<(CompanyProfile, Buyer?)> invoicePrintDetails(Map invoice, {String booker = ''}) async => (
      await loadCompanyProfile(printing: true),
      await loadBuyer('${invoice['customer'] ?? ''}',
          userId: '${invoice['userId'] ?? ''}', booker: booker, area: '${invoice['area'] ?? ''}'),
    );

double _n(dynamic v) => (num.tryParse('${v ?? 0}') ?? 0).toDouble();
final _money = NumberFormat('#,##0.00');
String _q(double v) => v == v.roundToDouble() ? v.toInt().toString() : v.toString();
String _pct(double v) => '${_q(v)}%';

const _navy = PdfColor.fromInt(0xFF1F3A5F);
const _muted = PdfColor.fromInt(0xFF6B7280);
const _line = PdfColor.fromInt(0xFFE2E5EA);

/// "17-10-2026" as "Sat, 17-10-2026"; anything else as it is.
String dayWithWeekday(String date) {
  final p = date.trim().split('-').map(int.tryParse).toList();
  if (p.length != 3 || p.contains(null) || p[2]! < 1000) return date;
  final d = DateTime(p[2]!, p[1]!, p[0]!);
  if (d.month != p[1] || d.day != p[0]) return date;
  return '${DateFormat('EEE').format(d)}, ${date.trim()}';
}

/// The page edges of a printed invoice. The top is as small as home and office printers can
/// print (5 mm), so little paper is left empty above the header.
const invoiceMargin = pw.EdgeInsets.fromLTRB(32, 14, 32, 30);

/// The top of every printed invoice, as A.N Agency's printed bills look: the company in the
/// middle, then the customer's details on the left and the invoice's on the right.
pw.Widget invoiceHeader(
  Map invoice, {
  required CompanyProfile profile,
  Buyer? buyer,
  String booker = '',
  String area = '',
  String title = 'SALES INVOICE',
}) {
  final plain = pw.Font.times(), bold = pw.Font.timesBold();
  final center = pw.TextStyle(font: plain, fontSize: 9);
  pw.Widget heading(String t) => pw.Padding(
        padding: const pw.EdgeInsets.only(bottom: 1.5),
        child: pw.Text(t, style: pw.TextStyle(font: pw.Font.timesBoldItalic(), fontSize: 9.5, decoration: pw.TextDecoration.underline)),
      );
  pw.Widget row(String k, String v, double labelWidth) => pw.Padding(
        padding: const pw.EdgeInsets.only(left: 10, bottom: .5),
        child: pw.Row(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
          pw.SizedBox(width: labelWidth, child: pw.Text('$k:', style: pw.TextStyle(font: plain, fontSize: 9))),
          pw.Expanded(child: pw.Text(v.trim(), style: pw.TextStyle(font: bold, fontSize: 9))),
        ]),
      );

  final limit = buyer?.creditLimit ?? 0;
  final taxNumbers = [
    if (profile.ntn.isNotEmpty) 'NTN: ${profile.ntn}',
    if (profile.strn.isNotEmpty) 'STRN: ${profile.strn}',
  ].join('   ');

  return pw.Container(
    decoration: pw.BoxDecoration(border: pw.Border.all(width: .8)),
    child: pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.stretch, children: [
      pw.Padding(
        padding: const pw.EdgeInsets.fromLTRB(10, 3, 10, 2),
        child: pw.Column(children: [
          pw.Text(title, style: pw.TextStyle(font: plain, fontSize: 8.5, decoration: pw.TextDecoration.underline)),
          pw.FittedBox(
            fit: pw.BoxFit.scaleDown,
            // sides: room for the slant of the last letter, which would be cut off;
            // top: takes back the empty space above big letters, so the name sits close under the title
            child: pw.Padding(
              padding: const pw.EdgeInsets.fromLTRB(6, -1.5, 6, 0),
              child: pw.Text(profile.name.toUpperCase(),
                style: pw.TextStyle(font: pw.Font.helveticaBoldOblique(), fontSize: 22, letterSpacing: .5, renderingMode: PdfTextRenderingMode.fillAndStroke)),
            ),
          ),
          pw.SizedBox(height: 1),
          if (profile.address.isNotEmpty) pw.Text(profile.address, style: center, textAlign: pw.TextAlign.center),
          if (profile.phone.isNotEmpty) pw.Text('CELL: ${profile.phone}', style: center),
          if (profile.email.isNotEmpty) pw.Text(profile.email, style: center),
          if (taxNumbers.isNotEmpty) pw.Text(taxNumbers, style: center),
        ]),
      ),
      pw.Container(height: .8, color: PdfColors.black),
      pw.Padding(
        padding: const pw.EdgeInsets.fromLTRB(4, 3, 4, 3),
        child: pw.Row(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
          pw.Expanded(
            child: pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
              heading('Customer Details:'),
              row('Customer Name', '${invoice['customer'] ?? ''}'.toUpperCase(), 76),
              row('Customer Contact', buyer?.contact ?? '', 76),
              row('Customer Address', area.toUpperCase(), 76), // the area only, as the client asked
              row('Customer CNIC', buyer?.cnic ?? '', 76),
              row('Customer NTN', buyer?.ntn ?? '', 76),
            ]),
          ),
          pw.SizedBox(width: 10),
          pw.Expanded(
            child: pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
              heading('Invoice Details:'),
              row('Invoice Number', '${invoice['invoiceNumber'] ?? ''}', 72),
              row('Invoice Date', dayWithWeekday('${invoice['salesDate'] ?? ''}'), 72),
              row('Booker Name', booker.contains('@') ? booker : booker.toUpperCase(), 72),
              row('Credit Limit', limit > 0 ? 'Rs ${NumberFormat('#,##0').format(limit)}' : 'N/A', 72),
            ]),
          ),
        ]),
      ),
    ]),
  );
}

/// Width of the "#" column: three digits at 9 pt (15) and the cell's padding (10), with room to spare.
const invoiceNumberColumn = 28.0;

/// One invoice as pages. [booker]: who booked it (name or email).
pw.MultiPage invoicePdfPage(Map invoice, {required CompanyProfile profile, Buyer? buyer, String booker = '', String area = ''}) {
  final items = [for (final it in (invoice['items'] as List? ?? const [])) if (it is Map) it];
  final tax = savedInvoiceTax(invoice);
  final grand = _n(invoice['grandTotal'] ?? invoice['total']);
  final goods = items.fold<double>(0, (s, it) => s + lineValue(it));
  final net = tax?.net ?? grand;
  final discount = goods - net;
  final hasReturns = items.any((it) => _n(it['returnQty']) > 0);
  final mixedRates = tax != null && items.any((it) => lineRate(it, tax.rate) != tax.rate);

  pw.Widget small(String t, {PdfColor color = _muted, pw.FontWeight? weight}) =>
      pw.Text(t, style: pw.TextStyle(fontSize: 8.5, color: color, fontWeight: weight));
  pw.Widget totalRow(String k, String v, {bool strong = false, PdfColor? color}) => pw.Padding(
        padding: const pw.EdgeInsets.symmetric(vertical: 2),
        child: pw.Row(children: [
          pw.Expanded(child: pw.Text(k, style: pw.TextStyle(fontSize: strong ? 10.5 : 9, fontWeight: strong ? pw.FontWeight.bold : null, color: color))),
          pw.Text(v, style: pw.TextStyle(fontSize: strong ? 10.5 : 9, fontWeight: strong ? pw.FontWeight.bold : null, color: color)),
        ]),
      );

  final headers = ['#', 'Product', 'Size', 'Qty', 'Free', if (hasReturns) 'Ret', 'Rate', if (mixedRates) 'Tax', 'Amount'];
  final rows = <List<String>>[
    for (var i = 0; i < items.length; i++)
      [
        '${i + 1}',
        '${items[i]['Product Name'] ?? ''}',
        '${items[i]['Size'] ?? ''}',
        cartonLabel(_n(items[i]['QTY']) - _n(items[i]['returnQty']), perCartonOf(items[i])),
        _q(_n(items[i]['BNS'] ?? items[i]['FOC'])),
        if (hasReturns) _q(_n(items[i]['returnQty'])),
        _money.format(_n(items[i]['TP'])),
        if (mixedRates) _pct(lineRate(items[i], tax.rate)),
        _money.format(lineValue(items[i])),
      ],
  ];
  final right = <int>{3, 4, if (hasReturns) 5, headers.indexOf('Rate'), if (mixedRates) headers.indexOf('Tax'), headers.length - 1};

  return pw.MultiPage(
    pageFormat: PdfPageFormat.a4,
    margin: invoiceMargin,
    footer: (c) => pw.Row(children: [
      pw.Expanded(child: small('Computer-generated invoice · depotOS')),
      small('Page ${c.pageNumber} of ${c.pagesCount}'),
    ]),
    build: (c) => [
      invoiceHeader(
        invoice,
        profile: profile,
        buyer: buyer,
        booker: booker,
        area: area.isNotEmpty ? area : '${invoice['area'] ?? ''}',
        title: tax != null ? 'SALES TAX INVOICE' : 'SALES INVOICE',
      ),
      pw.SizedBox(height: 8),

      // ---- the goods
      pw.TableHelper.fromTextArray(
        headers: headers,
        data: rows,
        border: null,
        headerStyle: pw.TextStyle(fontSize: 8.5, fontWeight: pw.FontWeight.bold, color: PdfColors.white),
        headerDecoration: const pw.BoxDecoration(color: _navy),
        cellStyle: const pw.TextStyle(fontSize: 9),
        cellPadding: const pw.EdgeInsets.symmetric(horizontal: 5, vertical: 4),
        rowDecoration: const pw.BoxDecoration(border: pw.Border(bottom: pw.BorderSide(color: _line, width: .6))),
        // The number column must hold "100" on one line: at 20 wide, "10" broke into "1" over "0".
        columnWidths: {0: const pw.FixedColumnWidth(invoiceNumberColumn), 1: const pw.FlexColumnWidth(3)},
        cellAlignments: {for (final i in right) i: pw.Alignment.centerRight},
        headerAlignments: {for (var i = 0; i < headers.length; i++) i: right.contains(i) ? pw.Alignment.centerRight : pw.Alignment.centerLeft},
      ),
      pw.SizedBox(height: 10),

      // ---- totals
      pw.Row(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
        pw.Expanded(
          child: pw.Padding(
            padding: const pw.EdgeInsets.only(right: 24, top: 2),
            child: pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
              small('AMOUNT IN WORDS', weight: pw.FontWeight.bold),
              pw.SizedBox(height: 2),
              pw.Text(rupeesInWords(grand), style: const pw.TextStyle(fontSize: 9)),
              if (tax != null && tax.inclusive) ...[
                pw.SizedBox(height: 6),
                small('Prices include sales tax.'),
              ],
            ]),
          ),
        ),
        pw.SizedBox(
          width: 220,
          child: pw.Column(children: [
            totalRow('Total', _money.format(goods)),
            if (discount.abs() >= 0.5)
              totalRow(
                  'Discount${invoice['discountType'] == 'percent' ? ' (${_q(_n(invoice['discountPercent']))}%)' : ''}',
                  '- ${_money.format(discount)}'),
            if (tax != null) ...[
              totalRow('Value excluding sales tax', _money.format(tax.taxable)),
              for (final b in tax.bands)
                totalRow(b.rate == 0 ? 'Sales tax (exempt)' : 'Sales tax @ ${_pct(b.rate)}', _money.format(b.tax)),
            ],
            pw.Divider(color: _navy, thickness: 1, height: 8),
            totalRow('Total payable (Rs)', _money.format(grand), strong: true, color: _navy),
          ]),
        ),
      ]),

      // ---- note and signatures
      if (profile.invoiceNote.isNotEmpty) ...[
        pw.SizedBox(height: 14),
        pw.Container(
          width: double.infinity,
          padding: const pw.EdgeInsets.all(8),
          decoration: pw.BoxDecoration(border: pw.Border.all(color: _line), borderRadius: pw.BorderRadius.circular(4)),
          child: pw.Text(profile.invoiceNote, style: const pw.TextStyle(fontSize: 8.5, color: _muted)),
        ),
      ],
      pw.SizedBox(height: 36),
      pw.Row(children: [
        pw.Expanded(child: _signature('Received by (shop stamp and signature)')),
        pw.SizedBox(width: 40),
        pw.Expanded(child: _signature('For ${profile.name}')),
      ]),
    ],
  );
}

pw.Widget _signature(String label) => pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
      pw.Container(height: .8, color: PdfColors.grey600),
      pw.SizedBox(height: 3),
      pw.Text(label, style: const pw.TextStyle(fontSize: 8.5, color: _muted)),
    ]);
