// The figures on the office's Booker Credit Report: what each booker sold, recovered and handed in
// on a day, and one booker's shops on a day.
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:intl/intl.dart';

import 'package:an_agency/core/account/account.dart';
import 'package:an_agency/features/khata/data/khata_data.dart';

double _n(dynamic v) => (num.tryParse('${v ?? 0}') ?? 0).toDouble();
String _dmy(DateTime d) => DateFormat('dd-MM-yyyy').format(d);
String _ymd(DateTime d) => DateFormat('yyyy-MM-dd').format(d);

/// One row per booker (`uid`, `username`, `email`), the busiest first.
///
/// [credits]: what the office received from bookers that day (`booker_credits`). [entries]: that
/// day's khata entries. [recoveries]: older office recoveries. [books]: what each booker's shops owe.
List<Map<String, dynamic>> buildDayCredit({
  required Iterable<Map<String, dynamic>> bookers,
  required Iterable<Map<String, dynamic>> invoices,
  required Iterable<Map<String, dynamic>> credits,
  Iterable<Map<String, dynamic>> entries = const [],
  Iterable<Map<String, dynamic>> recoveries = const [],
  Map<String, KhataBook>? books,
}) {
  final sales = <String, double>{};
  for (final m in invoices) {
    final uid = (m['userId'] ?? '').toString();
    sales[uid] = (sales[uid] ?? 0) + _n(m['grandTotal'] ?? m['total']);
  }
  final received = {for (final m in credits) (m['userId'] ?? '').toString(): _n(m['amountReceived'])};
  final recovered = <String, double>{};
  void recover(Map<String, dynamic> m, dynamic amount) {
    final uid = (m['userId'] ?? '').toString();
    recovered[uid] = (recovered[uid] ?? 0) + _n(amount);
  }

  for (final m in entries) {
    if (m['type'] == 'payment') recover(m, m['amount']);
  }
  for (final m in recoveries) {
    recover(m, m['amountPaid']);
  }

  return [
    for (final b in bookers)
      {
        'userId': b['uid'],
        'username': b['username'],
        'email': b['email'],
        'totalSale': sales[b['uid']] ?? 0.0,
        'recovered': recovered[b['uid']] ?? 0.0,
        'amountReceived': received[b['uid']] ?? 0.0,
        'balance': (sales[b['uid']] ?? 0.0) - (received[b['uid']] ?? 0.0),
        'marketDue': books?[b['uid']]?.totalDue ?? 0.0,
        'shopsOwing': books?[b['uid']]?.shopsOwing ?? 0,
      },
  ]..sort((a, b) {
      // Busiest first: the day's sales, then what the market owes.
      final bySale = (b['totalSale'] as double).compareTo(a['totalSale'] as double);
      return bySale != 0 ? bySale : (b['marketDue'] as double).compareTo(a['marketDue'] as double);
    });
}

/// Every booker's sales, recoveries and payment on [date], read all at once.
Future<List<Map<String, dynamic>>> readDayCredit(DateTime date, List<Map<String, dynamic>> bookers) async {
  final day = DateTime(date.year, date.month, date.day);
  Future<List<Map<String, dynamic>>> rows(Query<Map<String, dynamic>> q) async => [for (final d in (await q.get()).docs) d.data()];
  // Not every office login can read these: leave them out rather than show nothing.
  Future<List<Map<String, dynamic>>> orNone(Query<Map<String, dynamic>> q) => rows(q).then((r) => r, onError: (_) => <Map<String, dynamic>>[]);

  final results = await Future.wait<Object?>([
    // The day's sales come straight from that day's invoices, so a day counts even when nobody
    // computed its DSR.
    rows(companyCol('invoices').where('salesDate', isEqualTo: _dmy(day))),
    rows(companyCol('booker_credits').where('dateStr', isEqualTo: _ymd(day))),
    // Recoveries that day: payments in the khata (by the booker, or the office's Receive
    // Recovery), and older office recoveries.
    orNone(companyCol('khata_entries')
        .where('date', isGreaterThanOrEqualTo: Timestamp.fromDate(day))
        .where('date', isLessThan: Timestamp.fromDate(day.add(const Duration(days: 1))))),
    orNone(companyCol('customer_recoveries').where('dateStr', isEqualTo: _ymd(day))),
    // What each booker's shops owe in all (their khata).
    loadCompanyKhata().then<Map<String, KhataBook>?>((k) => k, onError: (_) => null),
  ]);
  return buildDayCredit(
    bookers: bookers,
    invoices: results[0] as List<Map<String, dynamic>>,
    credits: results[1] as List<Map<String, dynamic>>,
    entries: results[2] as List<Map<String, dynamic>>,
    recoveries: results[3] as List<Map<String, dynamic>>,
    books: results[4] as Map<String, KhataBook>?,
  );
}

/// One row per shop invoiced on [date]: its sales that day, what was recovered from it, and the rest.
/// [entries] may hold other days' khata entries; only that day's payments count.
List<Map<String, dynamic>> buildShopLedger({
  required DateTime date,
  required Iterable<Map<String, dynamic>> invoices,
  Iterable<Map<String, dynamic>> recoveries = const [],
  Iterable<Map<String, dynamic>> entries = const [],
}) {
  final day = DateTime(date.year, date.month, date.day);
  final recovered = <String, double>{}; // by shop name, whatever its capitals
  void recover(dynamic shop, dynamic amount) {
    final key = (shop ?? '').toString().trim().toLowerCase();
    recovered[key] = (recovered[key] ?? 0.0) + _n(amount);
  }

  for (final m in recoveries) {
    recover(m['customerName'], m['amountPaid']);
  }
  for (final m in entries) {
    if (m['type'] != 'payment') continue;
    final ts = m['date'];
    if (ts is! Timestamp) continue;
    final t = ts.toDate();
    if (DateTime(t.year, t.month, t.day) == day) recover(m['customer'], m['amount']);
  }

  final shops = <String, Map<String, dynamic>>{};
  for (final m in invoices) {
    final name = (m['customer'] ?? 'Unknown Store').toString().trim();
    final key = name.toLowerCase();
    final row = shops.putIfAbsent(
        key,
        () => {
              'customerName': name,
              'area': m['area'] ?? '-',
              'totalSales': 0.0,
              'recovered': recovered[key] ?? 0.0,
              'balance': 0.0,
            });
    row['totalSales'] += _n(m['grandTotal']);
  }
  for (final row in shops.values) {
    row['balance'] = (row['totalSales'] as double) - (row['recovered'] as double);
  }
  return shops.values.toList();
}

/// The booker's shops on [date] (see [buildShopLedger]).
Future<List<Map<String, dynamic>>> readShopLedger(String userId, DateTime date) async {
  Query<Map<String, dynamic>> his(String col) => companyCol(col).where('userId', isEqualTo: userId);
  Future<List<Map<String, dynamic>>> rows(Query<Map<String, dynamic>> q) async => [for (final d in (await q.get()).docs) d.data()];
  final results = await Future.wait([
    rows(his('invoices').where('salesDate', isEqualTo: _dmy(date))),
    rows(his('customer_recoveries').where('dateStr', isEqualTo: _ymd(date))),
    // Payments in the booker's khata (entered by the booker, or here by the office).
    rows(his('khata_entries')),
  ]);
  return buildShopLedger(date: date, invoices: results[0], recoveries: results[1], entries: results[2]);
}

/// A recovery the office received from one of the booker's shops. Saved as a payment in the booker's
/// khata, so the shop's balance and its invoices' Closed / Open status count it too.
Future<void> saveOfficeRecovery({
  required String? userId,
  required String userEmail,
  required String customer,
  required double amount,
  required DateTime date,
}) =>
    companyCol('khata_entries').add({
      'userId': userId,
      'userEmail': userEmail,
      'customer': customer.trim(),
      'type': 'payment',
      'amount': amount,
      'method': 'Office recovery',
      'note': 'Recorded on the Booker Credit Report',
      'date': Timestamp.fromDate(DateTime(date.year, date.month, date.day)),
      'createdAt': FieldValue.serverTimestamp(),
    });

/// What the office received from [booker] (a row of [readDayCredit]) for [date]'s sales; replaces an
/// earlier amount for that day.
Future<void> saveBookerPayment(Map<String, dynamic> booker, DateTime date, double amount) =>
    companyCol('booker_credits').doc('${_ymd(date)}__${booker['userId']}').set({
      'dateStr': _ymd(date),
      'userId': booker['userId'],
      'username': booker['username'],
      'userEmail': booker['email'],
      'amountReceived': amount,
      'updatedAt': FieldValue.serverTimestamp(),
    }, SetOptions(merge: true));
