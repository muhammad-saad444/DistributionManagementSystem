// Monthly product sales: how much of each product was sold in a month, from the company's
// invoices. [monthlyProductSales] is plain arithmetic over invoice maps so it can be tested.
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:intl/intl.dart';

final _salesDay = DateFormat('dd-MM-yyyy');

num _n(dynamic v) => v is num ? v : num.tryParse((v ?? '').toString().trim()) ?? 0;

/// The day an invoice counts on: its sales date, else when it was saved.
DateTime? invoiceDay(Map m) {
  try {
    final s = (m['salesDate'] ?? '').toString().trim();
    if (s.isNotEmpty) return _salesDay.parseStrict(s);
  } catch (_) {}
  final c = m['createdAt'];
  if (c is Timestamp) return c.toDate();
  if (c is DateTime) return c;
  return null;
}

/// One product's sales in the month.
class ProductMonthSales {
  final String name;
  num units = 0; // QTY sold, less what shops returned
  num foc = 0; // free units (FOC / bonus)
  double value = 0; // units x TP, before invoice discounts
  double cost = 0; // units x the product's cost price (0 when the cost isn't known)
  num lastMonthUnits = 0;
  final Set<String> invoices = {};
  final Set<String> shops = {};

  ProductMonthSales(this.name);

  double get profit => value - cost;

  /// Change on last month in %, or null when nothing was sold last month.
  double? get changePct => lastMonthUnits > 0 ? (units - lastMonthUnits) / lastMonthUnits * 100 : null;
}

class MonthlySalesReport {
  final DateTime month; // the 1st of the month
  final List<ProductMonthSales> products; // most units first
  final int invoiceCount;
  final int shopCount;

  const MonthlySalesReport(this.month, this.products, this.invoiceCount, this.shopCount);

  num get units => products.fold<num>(0, (s, p) => s + p.units);
  num get foc => products.fold<num>(0, (s, p) => s + p.foc);
  double get value => products.fold<double>(0, (s, p) => s + p.value);
  double get cost => products.fold<double>(0, (s, p) => s + p.cost);
  bool get costKnown => products.every((p) => p.cost > 0 || p.units <= 0);

  ProductMonthSales? get topByUnits => products.isEmpty ? null : products.first;
  ProductMonthSales? get topByValue =>
      products.isEmpty ? null : products.reduce((a, b) => b.value > a.value ? b : a);
}

/// Sales per product for the month holding [month]. [invoices] are invoice documents as stored
/// (id under 'id'); [costOn] gives a product's cost (by its
/// lower-case name) on the day it was sold.
MonthlySalesReport monthlyProductSales(
  List<Map<String, dynamic>> invoices,
  DateTime month, {
  num Function(String name, DateTime day)? costOn,
}) {
  final start = DateTime(month.year, month.month);
  final end = DateTime(month.year, month.month + 1);
  final lastStart = DateTime(month.year, month.month - 1);

  final rows = <String, ProductMonthSales>{};
  final lastMonth = <String, num>{};
  final invoiceIds = <String>{};
  final shops = <String>{};

  for (final inv in invoices) {
    final day = invoiceDay(inv);
    if (day == null) continue;
    final inMonth = !day.isBefore(start) && day.isBefore(end);
    final inLastMonth = !day.isBefore(lastStart) && day.isBefore(start);
    if (!inMonth && !inLastMonth) continue;

    final id = (inv['id'] ?? '').toString();
    final shop = (inv['customer'] ?? '').toString().trim();
    for (final it in (inv['items'] as List? ?? const [])) {
      if (it is! Map) continue;
      final name = (it['Product Name'] ?? it['productName'] ?? '').toString().trim();
      if (name.isEmpty) continue;
      final key = name.toLowerCase();
      final units = _n(it['QTY'] ?? it['qty']) - _n(it['returnQty'] ?? it['returnedQty']);
      final foc = _n(it['BNS'] ?? it['FOC']);
      if (inLastMonth) {
        lastMonth[key] = (lastMonth[key] ?? 0) + units;
        continue;
      }
      if (units == 0 && foc == 0) continue;
      final row = rows.putIfAbsent(key, () => ProductMonthSales(name));
      row.units += units;
      row.foc += foc;
      row.value += (units * _n(it['TP'])).toDouble();
      row.cost += (units * (costOn?.call(key, day) ?? 0)).toDouble();
      if (id.isNotEmpty) row.invoices.add(id);
      if (shop.isNotEmpty) row.shops.add(shop);
      if (id.isNotEmpty) invoiceIds.add(id);
      if (shop.isNotEmpty) shops.add(shop);
    }
  }

  for (final e in rows.entries) {
    e.value.lastMonthUnits = lastMonth[e.key] ?? 0;
  }
  final list = rows.values.toList()
    ..sort((a, b) {
      final c = b.units.compareTo(a.units);
      return c != 0 ? c : b.value.compareTo(a.value);
    });
  return MonthlySalesReport(start, list, invoiceIds.length, shops.length);
}
