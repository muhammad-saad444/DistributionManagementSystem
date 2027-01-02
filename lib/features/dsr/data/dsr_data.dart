// A booker's own DSR (Daily Sales Report) for one Sales Date: worked out from that day's invoices,
// saved, and read again. The office's "Compute" is in day_reports.dart.
import 'package:cloud_firestore/cloud_firestore.dart';

import 'package:an_agency/core/data/fast_firestore.dart';
import 'package:an_agency/core/providers/shared_lists.dart';
import 'package:an_agency/features/areas/data/report_areas.dart';
import 'package:an_agency/features/dsr/data/saved_reports.dart';

class InvoiceDsrRow {
  final String customer, area;
  final String invoiceNumber; // '' on reports saved before invoice numbers were recorded
  final Map<String, int> productQty, returnQty;
  final Map<String, double> bonusQty; // bonus units per product (free goods, not priced into sales)
  final double totalSale, discount, netSale;

  InvoiceDsrRow({required this.customer, required this.area, this.invoiceNumber = '', required this.productQty, required this.returnQty, this.bonusQty = const {}, required this.totalSale, required this.discount, required this.netSale});

  Map<String, dynamic> toMap() => {'customer': customer, 'area': area, 'invoiceNumber': invoiceNumber, 'productQty': productQty, 'returnQty': returnQty, 'productBns': bonusQty, 'totalSale': totalSale, 'discount': discount, 'netSale': netSale};

  static InvoiceDsrRow fromMap(Map<String, dynamic> m) => InvoiceDsrRow(
      customer: m['customer'], area: m['area'] ?? '',
      invoiceNumber: m['invoiceNumber']?.toString() ?? '',
      productQty: Map<String, int>.from(m['productQty'] ?? {}),
      returnQty: Map<String, int>.from(m['returnQty'] ?? {}),
      bonusQty: {for (final e in Map<String, dynamic>.from(m['productBns'] ?? {}).entries) e.key: (e.value as num).toDouble()},
      totalSale: (m['totalSale'] ?? 0).toDouble(), discount: (m['discount'] ?? 0).toDouble(), netSale: (m['netSale'] ?? 0).toDouble());
}

class InvoiceDsrReport {
  final String dateStr;
  final Timestamp generatedAt;
  final List<InvoiceDsrRow> rows;
  final String userId;
  final String? userEmail;

  InvoiceDsrReport({required this.dateStr, required this.generatedAt, required this.rows, required this.userId, this.userEmail});

  Map<String, dynamic> toFirestore() => {'dateStr': dateStr, 'generatedAt': generatedAt, 'userId': userId, 'userEmail': userEmail, 'rows': rows.map((e) => e.toMap()).toList()};

  static InvoiceDsrReport fromFirestore(Map<String, dynamic> m) => InvoiceDsrReport(
      dateStr: m['dateStr'], generatedAt: m['generatedAt'], userId: m['userId'], userEmail: m['userEmail'],
      rows: (m['rows'] as List).map((e) => InvoiceDsrRow.fromMap(Map<String, dynamic>.from(e))).toList());

  /// A saved report whatever its age, for showing and printing: missing parts are left empty.
  static InvoiceDsrReport fromSaved(Map<String, dynamic> data) => InvoiceDsrReport(
        dateStr: '${data['dateStr'] ?? ''}',
        generatedAt: data['generatedAt'] is Timestamp ? data['generatedAt'] as Timestamp : Timestamp.now(),
        userId: '${data['userId'] ?? ''}',
        userEmail: data['userEmail']?.toString(),
        rows: [
          for (final r in (data['rows'] as List? ?? const []))
            if (r is Map) InvoiceDsrRow.fromMap({...Map<String, dynamic>.from(r), 'customer': '${r['customer'] ?? 'N/A'}'}),
        ],
      );
}

/// The DSR's rows from a day's [invoices] (id → fields), in invoice order. [areaOf]: each
/// invoice's area, by id.
List<InvoiceDsrRow> buildDsrRows(Map<String, Map<String, dynamic>> invoices, Map<String, String> areaOf) {
  final rows = <InvoiceDsrRow>[];
  for (final MapEntry(key: id, value: data) in invoices.entries) {
    final items = (data['items'] as List?) ?? [];
    final pQty = <String, int>{};
    final rQty = <String, int>{};
    final bQty = <String, double>{};
    num n(dynamic v) => num.tryParse(v?.toString() ?? '') ?? 0;

    for (var it in items) {
      if (it is! Map) continue;
      final name = it['Product Name']?.toString() ?? '';
      if (name.isEmpty) continue;
      // += : the same product can be entered on two rows of one invoice
      pQty[name] = (pQty[name] ?? 0) + n(it['QTY']).toInt();
      rQty[name] = (rQty[name] ?? 0) + n(it['returnQty'] ?? it['returnedQty']).toInt();
      bQty[name] = (bQty[name] ?? 0) + n(it['BNS'] ?? it['FOC']).toDouble();
    }

    final ts = (data['total'] ?? 0).toDouble();
    final ns = (data['grandTotal'] ?? ts).toDouble();

    rows.add(InvoiceDsrRow(
      invoiceNumber: data['invoiceNumber']?.toString() ?? '',
      customer: data['customer'] ?? 'Unknown',
      area: areaOf[id] ?? '',
      productQty: pQty,
      returnQty: rQty,
      bonusQty: bQty,
      totalSale: ts,
      discount: ts - ns,
      netSale: ns,
    ));
  }
  rows.sort((a, b) => (int.tryParse(a.invoiceNumber) ?? 0).compareTo(int.tryParse(b.invoiceNumber) ?? 0));
  return rows;
}

/// Works out the booker's DSR for [day]: the invoices whose Sales Date is that day. An invoice dated
/// tomorrow belongs to tomorrow's DSR, even if it was entered today.
///
/// The invoices come from the server's list, or from this phone's copy (which has every invoice
/// booked on it) on a slow signal.
Future<InvoiceDsrReport> computeDsr({required String userId, String? userEmail, required DateTime day}) async {
  final invoices = await bookerInvoicesOn(userId, salesDayText(day));
  final rows = buildDsrRows({for (final d in invoices) d.id: d.data()}, await invoiceAreas(invoices));
  return InvoiceDsrReport(dateStr: reportDay(day), generatedAt: Timestamp.now(), rows: rows, userId: userId, userEmail: userEmail);
}

/// Saves it over that day's earlier one. Stored on the phone at once; false when it's still on its
/// way to the server (see quickWrite).
Future<bool> saveDsr(InvoiceDsrReport r) =>
    quickWrite(reportRef(ReportKind.dsr, r.dateStr, r.userId).set(r.toFirestore()), what: 'The DSR for ${salesDateOf(r.dateStr)}');

/// The booker's saved DSR for [day], or null.
Future<InvoiceDsrReport?> readSavedDsr(String userId, DateTime day) async {
  final m = (await quickDoc(reportRef(ReportKind.dsr, reportDay(day), userId))).data();
  return m == null ? null : InvoiceDsrReport.fromFirestore(m);
}
