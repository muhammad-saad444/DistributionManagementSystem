// An invoice's product lines: filling one from its product at the shop's price.
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/foundation.dart';

import 'package:an_agency/core/account/account.dart';
import 'package:an_agency/features/invoices/data/invoice_tax.dart';
import 'package:an_agency/features/products/data/packs.dart';
import 'package:an_agency/features/products/data/price_tiers.dart';

double _n(dynamic v) => (num.tryParse('${v ?? ''}'.trim()) ?? 0).toDouble();

/// A line's value: quantity × trade price (returns are taken off elsewhere).
String grossOf(Map item) => (_n(item['QTY']) * _n(item['TP'])).toStringAsFixed(2);

/// The product called [name] (its saved fields), or null.
Future<Map<String, dynamic>?> productNamed(String name) async {
  final n = name.trim();
  if (n.isEmpty) return null;
  try {
    final lower = await companyCol('products').where('productName_lower', isEqualTo: n.toLowerCase()).limit(1).get();
    if (lower.docs.isNotEmpty) return lower.docs.first.data();
    final exact = await companyCol('products').where('productName', isEqualTo: n).limit(1).get();
    if (exact.docs.isNotEmpty) return exact.docs.first.data();
  } catch (e) {
    debugPrint('Product $n: $e');
  }
  return null;
}

/// Fills a line from its product: size, trade price at the shop's [tier], carton size, own tax rate.
/// [day] is the sales date (fixed TPs have dates). Returns false when the product has no price for that
/// kind of shop yet.
bool fillFromProduct(Map<String, dynamic> item, Map<String, dynamic> product, String tier, {DateTime? day}) {
  final tp = tierPrice(product, tier, on: day).toDouble();
  if (tp <= 0) return false;
  item['Product Name'] = (product['productName'] ?? item['Product Name'] ?? '').toString().trim();
  item['Size'] = (product['productSize'] ?? '').toString();
  item['TP'] = tp.toStringAsFixed(2);
  final per = perCartonOf(product);
  if (per > 1) {
    item['perCarton'] = '$per';
  } else {
    item.remove('perCarton');
  }
  final gst = productTaxRate(product);
  if (gst == null) {
    item.remove('GST');
  } else {
    item['GST'] = gst;
  }
  item['Gross Total'] = grossOf(item);
  return true;
}

/// The shop's price tier for an invoice: what Book Order saved on it, else the shop's own setting.
Future<String> invoiceTier(Map<String, dynamic> invoice) async {
  final saved = '${invoice['priceTier'] ?? ''}';
  if (saved.isNotEmpty) return saved;
  try {
    final snap = await companyCol('customers').where('name', isEqualTo: '${invoice['customer'] ?? ''}'.trim()).limit(1).get();
    if (snap.docs.isNotEmpty) return customerTier(snap.docs.first.data());
  } catch (e) {
    debugPrint('Shop tier: $e');
  }
  return 'b2r';
}

/// The invoice's sales date (for schemes), from its timestamp or its dd-MM-yyyy text.
DateTime invoiceDay(Map<String, dynamic> invoice) {
  final ts = invoice['salesDateTs'];
  if (ts is Timestamp) return ts.toDate();
  final p = '${invoice['salesDate'] ?? ''}'.split('-');
  if (p.length == 3) {
    final d = DateTime.tryParse('${p[2]}-${p[1].padLeft(2, '0')}-${p[0].padLeft(2, '0')}');
    if (d != null) return d;
  }
  return DateTime.now();
}
