// The signed-in booker's shops and areas for the invoice form, kept for the app session.
//
// A booker holds a few hundred shops (about 1 KB each), so reading them again every time the form
// opens is slow on a weak signal. They're kept in memory: the form opens with them at once and only
// reads them again from the server when they're more than [_freshFor] old.
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/foundation.dart';

import 'package:an_agency/core/account/account.dart';
import 'package:an_agency/features/areas/data/report_areas.dart' show bookerAreas;
import 'package:an_agency/core/providers/shared_lists.dart';

const _freshFor = Duration(minutes: 10);

class BookerShops {
  final String uid;
  final String? companyId;
  final String username; // from the booker's session; may be empty
  final Map<String, Map<String, dynamic>> docs; // shop id -> fields
  final List<String> areas;
  final DateTime at;
  BookerShops({
    required this.uid,
    required this.companyId,
    required this.username,
    required this.docs,
    required this.areas,
    DateTime? at,
  }) : at = at ?? DateTime.now();

  bool get isEmpty => docs.isEmpty && areas.isEmpty;
  bool get fresh => DateTime.now().difference(at) < _freshFor;
}

BookerShops? _kept;

/// The shops kept from the last server read for this booker and company, if any.
BookerShops? keptBookerShops(String uid) {
  final k = _kept;
  return k != null && k.uid == uid && k.companyId == Account.companyId ? k : null;
}

/// After a shop is added or moved: the next form opening reads them again.
void forgetBookerShops() => _kept = null;

/// The allocated areas first, then the shops' areas (sorted), each once whatever its capitals.
List<String> mergeAreas(Iterable<String> allocated, Iterable<Map<String, dynamic>> shops) {
  final seen = <String>{};
  final out = <String>[];
  void add(String a) {
    final t = a.trim();
    if (t.isNotEmpty && seen.add(t.toLowerCase())) out.add(t);
  }

  allocated.forEach(add);
  final shopAreas = [for (final m in shops) (m['area'] ?? '').toString().trim()]
    ..sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));
  shopAreas.forEach(add);
  return out;
}

Future<String> _sessionName(String uid, Source source) async {
  String name(DocumentSnapshot<Map<String, dynamic>> d) => (d.data()?['username'] ?? '').toString().trim();
  final ref = companyCol('sessions').doc(uid);
  try {
    final local = name(await ref.get(const GetOptions(source: Source.cache)));
    if (local.isNotEmpty || source == Source.cache) return local;
  } catch (_) {
    if (source == Source.cache) return '';
  }
  try {
    return name(await ref.get());
  } catch (_) {
    return '';
  }
}

/// The booker's shops (by their name or by their login, so a renamed booker still sees theirs)
/// and areas: from the server, or [onPhone]: only this phone's own copy. A server read is kept for
/// [keptBookerShops].
Future<BookerShops> readBookerShops(String uid, {bool onPhone = false, String knownName = ''}) async {
  final source = onPhone ? Source.cache : Source.serverAndCache;
  final opts = GetOptions(source: source);
  final name = knownName.trim().isNotEmpty ? knownName.trim() : await _sessionName(uid, source);
  final col = companyCol('customers');

  Future<List<QueryDocumentSnapshot<Map<String, dynamic>>>> shops() async {
    // From the server: the booker's shared list, which the Customers tab uses too.
    if (source != Source.cache) {
      try {
        return await sharedDocs(bookerShopsList(uid, name));
      } catch (e) {
        debugPrint('Shared shops: $e');
      }
    }
    if (name.isEmpty) return (await col.where('salesmanUid', isEqualTo: uid).get(opts)).docs;
    try {
      // One read for both: a shop saved with the name and the login comes once, not twice.
      return (await col
              .where(Filter.or(Filter('salesman', isEqualTo: name), Filter('salesmanUid', isEqualTo: uid)))
              .get(opts))
          .docs;
    } catch (e) {
      if (source != Source.cache) debugPrint('Shops in one read failed, reading them in two: $e');
      final two = await Future.wait([
        col.where('salesman', isEqualTo: name).get(opts),
        col.where('salesmanUid', isEqualTo: uid).get(opts),
      ]);
      return [for (final s in two) ...s.docs];
    }
  }

  // The shops and the allocated areas at the same time.
  final results = await Future.wait<Object>([
    shops(),
    bookerAreas(uid, username: name, shops: const [], source: source),
  ]);
  final docs = {for (final d in results[0] as List<QueryDocumentSnapshot<Map<String, dynamic>>>) d.id: d.data()};
  final out = BookerShops(
    uid: uid,
    companyId: Account.companyId,
    username: name,
    docs: docs,
    areas: mergeAreas(results[1] as List<String>, docs.values),
  );
  if (source != Source.cache) _kept = out;
  return out;
}
