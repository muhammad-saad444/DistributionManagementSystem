// Areas for printed DSRs and load sheets. An invoice booked before the booker had an area
// assigned was saved with no area, so fall back to the shop's area, then the booker's areas.
import 'package:cloud_firestore/cloud_firestore.dart';

import 'account/account.dart';
import 'ui/fast_firestore.dart';

String _s(dynamic v) => (v ?? '').toString().trim();

/// Each invoice's area, by invoice id: its own, else its shop's area from customers.
Future<Map<String, String>> invoiceAreas(List<QueryDocumentSnapshot<Map<String, dynamic>>> invoices) async {
  final out = <String, String>{};
  final missing = <String>{};
  for (final d in invoices) {
    final a = _s(d.data()['area']);
    out[d.id] = a;
    if (a.isEmpty && _s(d.data()['customer']).isNotEmpty) missing.add(_s(d.data()['customer']));
  }
  if (missing.isEmpty) return out;

  final shopArea = <String, String>{};
  try {
    final names = missing.toList();
    for (var i = 0; i < names.length; i += 30) {
      final snap = await quickQuery(companyCol('customers')
          .where('name', whereIn: names.sublist(i, i + 30 > names.length ? names.length : i + 30)));
      for (final c in snap.docs) {
        final a = _s(c.data()['area']);
        if (a.isNotEmpty) shopArea[_s(c.data()['name'])] = a;
      }
    }
  } catch (_) {
    // No access to shops: leave those invoices without an area.
  }
  for (final d in invoices) {
    if (out[d.id]!.isEmpty) out[d.id] = shopArea[_s(d.data()['customer'])] ?? '';
  }
  return out;
}

/// The areas a booker worked on a sales date (dd-MM-yyyy), joined for a header; "-" when none.
/// Falls back to the booker's assigned areas when no invoice or shop has one.
Future<String> bookerDayAreas(String userId, String salesDate) async {
  if (userId.isEmpty) return '-';
  try {
    final snap = await quickQuery(companyCol('invoices')
        .where('userId', isEqualTo: userId)
        .where('salesDate', isEqualTo: salesDate));
    return areasOfInvoices(snap.docs, userId);
  } catch (_) {
    return areasOfInvoices(const [], userId);
  }
}

/// The areas of a booker's invoices already read (see [bookerDayAreas]), without reading them again.
Future<String> areasOfInvoices(List<QueryDocumentSnapshot<Map<String, dynamic>>> invoices, String userId) async {
  final found = <String>{};
  try {
    found.addAll((await invoiceAreas(invoices)).values.where((a) => a.isNotEmpty));
  } catch (_) {}
  if (found.isEmpty && userId.isNotEmpty) found.addAll(await bookerAssignedAreas(userId));
  return found.isEmpty ? '-' : found.join(', ');
}

/// The areas a booker works: the ones the admin allocated (user_areas, found by their login or
/// their name) and then the areas of every shop they hold. A handover moves shops by login, so
/// their areas come along even when the two bookers' names were saved differently.
///
/// [shops]: the booker's shops when already read, so they aren't read again. [source]: where to
/// read from ([Source.cache] for the phone's own copy).
Future<List<String>> bookerAreas(
  String userId, {
  String username = '',
  List<Map<String, dynamic>>? shops,
  Source source = Source.serverAndCache,
}) async {
  final opts = GetOptions(source: source);
  var name = username.trim();
  if (name.isEmpty) {
    try {
      name = _s((await companyCol('sessions').doc(userId).get(opts)).data()?['username']);
    } catch (_) {}
  }
  Future<List<Map<String, dynamic>>> rows(Query<Map<String, dynamic>> q) =>
      q.get(opts).then((s) => [for (final d in s.docs) d.data()]).catchError((Object _) => <Map<String, dynamic>>[]);

  final results = await Future.wait([
    rows(companyCol('user_areas').where('uid', isEqualTo: userId)),
    if (name.isNotEmpty) rows(companyCol('user_areas').where('username', isEqualTo: name)),
    if (shops != null) Future.value(shops),
    if (shops == null) rows(companyCol('customers').where('salesmanUid', isEqualTo: userId)),
    if (shops == null && name.isNotEmpty) rows(companyCol('customers').where('salesman', isEqualTo: name)),
  ]);
  final allocatedLists = name.isNotEmpty ? 2 : 1;

  final seen = <String>{};
  final out = <String>[];
  void add(dynamic a) {
    final t = _s(a);
    if (t.isNotEmpty && seen.add(t.toLowerCase())) out.add(t);
  }

  for (final m in results.take(allocatedLists).expand((r) => r)) {
    for (final a in (m['areas'] as List? ?? const [])) {
      add(a);
    }
  }
  final shopAreas = [for (final m in results.skip(allocatedLists).expand((r) => r)) _s(m['area'])]
    ..sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));
  shopAreas.forEach(add);
  return out;
}

/// The areas the admin allocated to a booker, or else those of their shops (see [bookerAreas]).
Future<List<String>> bookerAssignedAreas(String userId) => bookerAreas(userId);

/// A saved report's date (yyyy-MM-dd) as an invoice sales date (dd-MM-yyyy).
String salesDateOf(String dateStr) {
  final p = dateStr.split('-');
  return p.length == 3 && p[0].length == 4 ? '${p[2]}-${p[1]}-${p[0]}' : dateStr;
}

/// One invoice's area for printing: its own, else its shop's; "-" when neither has one.
Future<String> invoiceAreaOf(Map<String, dynamic> invoice) async {
  final own = _s(invoice['area']);
  if (own.isNotEmpty) return own;
  final shop = _s(invoice['customer']);
  if (shop.isEmpty) return '-';
  try {
    final snap = await companyCol('customers').where('name', isEqualTo: shop).limit(1).get();
    final a = snap.docs.isEmpty ? '' : _s(snap.docs.first.data()['area']);
    return a.isEmpty ? '-' : a;
  } catch (_) {
    return '-';
  }
}
