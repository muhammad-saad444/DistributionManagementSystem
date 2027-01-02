// A booker's own load sheet for one Sales Date: the goods to load for that day's invoices, worked
// out from them, saved, and read again. The office's "Compute" is in dsr/data/day_reports.dart.
import 'package:cloud_firestore/cloud_firestore.dart';

import 'package:an_agency/core/data/fast_firestore.dart';
import 'package:an_agency/core/providers/shared_lists.dart';
import 'package:an_agency/features/areas/data/report_areas.dart';
import 'package:an_agency/features/dsr/data/saved_reports.dart';

class LoadSheet {
  final String dateStr;
  final Timestamp generatedAt;
  final String? userId;
  final String? userEmail;
  final LoadSheetTotals totals;
  final List<LoadSheetRow> items;
  final String areas; // printed header, saved so the admin's print shows it too

  LoadSheet({required this.dateStr, required this.generatedAt, required this.userId, required this.userEmail, required this.items, required this.totals, this.areas = ''});

  Map<String, dynamic> toFirestore() => {
    "dateStr": dateStr,
    "generatedAt": generatedAt,
    "userId": userId,
    "userEmail": userEmail,
    "items": items.map((e) => e.toMap()).toList(),
    "totals": totals.toMap(),
    if (areas.isNotEmpty && areas != "-") "areas": areas,
  };

  static LoadSheet fromFirestore(Map<String, dynamic> m) {
    return LoadSheet(
      dateStr: m["dateStr"],
      generatedAt: m["generatedAt"],
      userId: m["userId"],
      userEmail: m["userEmail"],
      items: (m["items"] as List).map((e) => LoadSheetRow.fromMap(Map<String, dynamic>.from(e))).toList(),
      totals: LoadSheetTotals.fromMap(Map<String, dynamic>.from(m["totals"])),
      areas: (m["areas"] ?? "").toString(),
    );
  }
}

class LoadSheetTotals {
  final int sumQty;
  final double sumBns;
  final double sumAmount;
  final int uniqueProducts;

  LoadSheetTotals({required this.sumQty, required this.sumBns, required this.sumAmount, required this.uniqueProducts});

  Map<String, dynamic> toMap() => {"sumQty": sumQty, "sumBns": sumBns, "sumAmount": sumAmount, "uniqueProducts": uniqueProducts};

  static LoadSheetTotals fromMap(Map<String, dynamic> m) {
    return LoadSheetTotals(
      sumQty: m["sumQty"],
      sumBns: (m["sumBns"] ?? 0).toDouble(),
      sumAmount: (m["sumAmount"] ?? 0).toDouble(),
      uniqueProducts: m["uniqueProducts"],
    );
  }
}

class LoadSheetRow {
  final String productName;
  final int qty;
  final double bns;
  final double amount;

  LoadSheetRow({required this.productName, required this.qty, required this.bns, required this.amount});

  Map<String, dynamic> toMap() => {"productName": productName, "qty": qty, "bns": bns, "amount": amount};

  static LoadSheetRow fromMap(Map<String, dynamic> m) {
    return LoadSheetRow(
      productName: m["productName"],
      qty: m["qty"],
      bns: (m["bns"] ?? 0).toDouble(),
      amount: (m["amount"] ?? 0).toDouble(),
    );
  }
}

int _whole(String s) => int.tryParse(s) ?? double.tryParse(s)?.round() ?? 0;

/// The goods on a day's [invoices], by product name, with their totals. The total amount is after
/// the invoices' discounts.
({List<LoadSheetRow> items, LoadSheetTotals totals}) buildLoadSheet(Iterable<Map<String, dynamic>> invoices) {
  final qtyMap = <String, int>{};
  final bnsMap = <String, double>{};
  final amountMap = <String, double>{};
  double totalInvoiceDiscounts = 0.0;

  for (final data in invoices) {
    final items = (data["items"] as List?) ?? [];

    double ts = (data['total'] ?? 0).toDouble();
    double ns = (data['grandTotal'] ?? ts).toDouble();
    totalInvoiceDiscounts += (ts - ns);

    for (final it in items) {
      if (it is! Map) continue;

      final name = (it["Product Name"] ?? "").toString().trim();
      if (name.isEmpty) continue;

      final qv = _whole((it["QTY"] ?? "0").toString());
      final bv = double.tryParse((it["BNS"] ?? it["FOC"] ?? "0").toString().trim()) ?? 0.0; // bonus can be fractional
      final itemGrossTotal = double.tryParse((it["Gross Total"] ?? "0").toString()) ?? 0.0;

      qtyMap[name] = (qtyMap[name] ?? 0) + qv;
      bnsMap[name] = (bnsMap[name] ?? 0.0) + bv;
      amountMap[name] = (amountMap[name] ?? 0.0) + itemGrossTotal;
    }
  }

  final rows = qtyMap.keys
      .map((p) => LoadSheetRow(
    productName: p,
    qty: qtyMap[p]!,
    bns: bnsMap[p] ?? 0.0,
    amount: amountMap[p]!,
  ))
      .toList()
    ..sort((a, b) => a.productName.compareTo(b.productName));

  double grossSumAmount = rows.fold(0.0, (a, b) => a + b.amount);
  double netSumAmount = grossSumAmount - totalInvoiceDiscounts;

  final totals = LoadSheetTotals(
    sumQty: rows.fold(0, (a, b) => a + b.qty),
    sumBns: rows.fold(0.0, (a, b) => a + b.bns),
    sumAmount: netSumAmount,
    uniqueProducts: rows.length,
  );
  return (items: rows, totals: totals);
}

/// Works out the booker's load sheet for [day]: the invoices whose Sales Date is that day.
///
/// The invoices come from the server's list, or from this phone's copy (which has every invoice
/// booked on it) on a slow signal.
Future<LoadSheet> computeLoadSheet({required String userId, String? userEmail, required DateTime day}) async {
  final invoices = await bookerInvoicesOn(userId, salesDayText(day));
  final goods = buildLoadSheet([for (final d in invoices) d.data()]);
  return LoadSheet(
    dateStr: reportDay(day),
    generatedAt: Timestamp.now(),
    userId: userId,
    userEmail: userEmail,
    items: goods.items,
    totals: goods.totals,
    areas: await areasOfInvoices(invoices, userId), // from the invoices just read, not read again
  );
}

/// Saves it over that day's earlier one. Stored on the phone at once; false when it's still on its
/// way to the server (see quickWrite).
Future<bool> saveLoadSheet(LoadSheet s) =>
    quickWrite(reportRef(ReportKind.loadSheet, s.dateStr, s.userId!).set(s.toFirestore()), what: 'The load sheet for ${salesDateOf(s.dateStr)}');

/// The booker's saved load sheet for [day], or null.
Future<LoadSheet?> readSavedLoadSheet(String userId, DateTime day) async {
  final m = (await quickDoc(reportRef(ReportKind.loadSheet, reportDay(day), userId))).data();
  return m == null ? null : LoadSheet.fromFirestore(m);
}
