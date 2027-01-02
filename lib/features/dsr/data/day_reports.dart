// The office's "Compute": a booker's DSR (`dsr_reports`) and load sheet (`load_sheets`) for one
// Sales Date, worked out again from that day's invoices.
//
// Reports are grouped by the invoices' Sales Date, the same way the booker's "Compute Today" does,
// so an invoice dated the 25th never lands in the 24th's reports.
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:intl/intl.dart';

import 'package:an_agency/core/account/account.dart';
import 'package:an_agency/features/areas/data/report_areas.dart';

/// The DSR's rows, and the load sheet's items, areas and totals, as they are saved.
typedef DayReports = ({
  List<Map<String, dynamic>> rows,
  List<Map<String, dynamic>> items,
  String areas,
  Map<String, dynamic> totals,
});

/// Works both reports out from a day's [invoices] (id → fields). [areaOf]: each invoice's area, by id.
DayReports buildDayReports(Map<String, Map<String, dynamic>> invoices, Map<String, String> areaOf) {
  final List<Map<String, dynamic>> dsrRows = [];
  final Map<String, Map<String, dynamic>> productAggregation = {};
  int totalSumQty = 0;
  int totalSumAmount = 0;
  double totalInvoiceDiscounts = 0; // load sheet total is saved after invoice discounts, as in the booker app

  for (final MapEntry(key: id, value: data) in invoices.entries) {
    final items = List.from(data['items'] ?? []);
    double tSale = (num.tryParse(data['total']?.toString() ?? "0") ?? 0).toDouble();
    double nSale = (num.tryParse(data['grandTotal']?.toString() ?? "0") ?? 0).toDouble();
    totalInvoiceDiscounts += tSale - nSale;

    final Map<String, int> prodQtyMap = {};
    final Map<String, double> prodBnsMap = {}; // bonus units (free goods), shown on the DSR's BONUS row

    for (var it in items) {
      final String name = it['Product Name'] ?? 'Unknown';
      int qty = (num.tryParse(it['QTY']?.toString() ?? "0") ?? 0).toInt();
      int ret = (num.tryParse(it['returnQty']?.toString() ?? "0") ?? 0).toInt();
      int actualQty = qty - ret;

      double bns = (num.tryParse((it['BNS'] ?? it['FOC'])?.toString() ?? "0") ?? 0).toDouble(); // bonus can be fractional
      double tp = (num.tryParse(it['TP']?.toString() ?? "0") ?? 0).toDouble();
      int actualGross = (actualQty * tp).toInt();

      if (name.isNotEmpty) {
        prodQtyMap[name] = (prodQtyMap[name] ?? 0) + actualQty;
        prodBnsMap[name] = (prodBnsMap[name] ?? 0) + bns;

        if (!productAggregation.containsKey(name)) {
          productAggregation[name] = {"productName": name, "qty": 0, "bns": 0.0, "amount": 0};
        }
        productAggregation[name]!["qty"] += actualQty;
        productAggregation[name]!["bns"] += bns;
        productAggregation[name]!["amount"] += actualGross;

        totalSumQty += actualQty;
        totalSumAmount += actualGross;
      }
    }

    dsrRows.add({
      "invoiceNumber": data['invoiceNumber']?.toString() ?? '',
      "customer": data['customer'] ?? 'Unknown',
      "area": areaOf[id] ?? '',
      "totalSale": tSale,
      "discount": tSale - nSale,
      "netSale": nSale,
      "productQty": prodQtyMap,
      "productBns": prodBnsMap,
    });
  }

  // DSR rows in invoice order, same as the booker's report.
  int invNum(dynamic v) => int.tryParse(v?.toString() ?? '') ?? 0;
  dsrRows.sort((a, b) => invNum(a['invoiceNumber']).compareTo(invNum(b['invoiceNumber'])));

  return (
    rows: dsrRows,
    items: productAggregation.values.toList(),
    areas: areaOf.values.where((a) => a.isNotEmpty).toSet().join(", "),
    totals: {
      "sumQty": totalSumQty,
      "sumAmount": totalSumAmount - totalInvoiceDiscounts,
      "uniqueProducts": productAggregation.length,
    },
  );
}

/// Rebuilds and saves the booker's DSR and load sheet for [day], from the invoices whose Sales Date
/// is [salesDate] (that day as the invoices have it, dd-MM-yyyy). False when there are none (nothing
/// is saved then).
Future<bool> rebuildDayReports({required String userId, String? userEmail, required String salesDate, required DateTime day}) async {
  final snap = await companyCol('invoices')
      .where('userId', isEqualTo: userId)
      .where('salesDate', isEqualTo: salesDate)
      .get();
  if (snap.docs.isEmpty) return false;

  final reports = buildDayReports({for (final d in snap.docs) d.id: d.data()}, await invoiceAreas(snap.docs));
  final String dateId = DateFormat("yyyy-MM-dd").format(day);
  final String docId = "${dateId}__$userId";

  final batch = FirebaseFirestore.instance.batch();
  batch.set(companyCol('dsr_reports').doc(docId), {
    "dateStr": dateId,
    "generatedAt": FieldValue.serverTimestamp(),
    "userId": userId,
    "userEmail": userEmail,
    "rows": reports.rows,
  });
  batch.set(companyCol('load_sheets').doc(docId), {
    "dateStr": dateId,
    "generatedAt": FieldValue.serverTimestamp(),
    "userId": userId,
    "userEmail": userEmail,
    "items": reports.items,
    "areas": reports.areas,
    "totals": reports.totals,
  });
  await batch.commit();
  return true;
}
