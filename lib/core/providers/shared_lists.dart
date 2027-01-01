// The company's shops, products and areas, loaded once and shared by every screen (Riverpod).
//
// The first screen that needs a list starts it. It then stays up to date by itself: a change made
// here or on another device arrives on its own, so nothing has to be read again or marked out of
// date. A list nobody has used for five minutes is closed, so it doesn't go on using up the database
// allowance, and starts again when next needed.
//
// In a widget:     ref.watch(productsList) inside a Consumer
// Anywhere else:   await sharedDocs(productsList)
//
// A booker's own records ([bookerList], [bookerShopsList]) work the same way: booking an invoice adds
// one record to the list instead of downloading every invoice they ever booked again. Bookers must
// not use [shopsList]: it is every shop in the company.
import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:an_agency/core/account/account.dart';
import 'package:an_agency/core/data/fast_firestore.dart';

typedef SharedDoc = QueryDocumentSnapshot<Map<String, dynamic>>;
typedef SharedListProvider = AutoDisposeStreamProvider<SharedList>;

/// Holds the shared lists. The widgets get it in main.dart; other code uses it through [sharedDocs].
final ProviderContainer appState = ProviderContainer();

/// What a list holds now. [checked] is false while it is only this device's saved copy, and true
/// once the server has confirmed it. [live] is whether it is connected to the server right now.
class SharedList {
  final List<SharedDoc> docs;
  final bool checked;
  final bool live;
  const SharedList(this.docs, {required this.checked, bool? live}) : live = live ?? checked;
}

/// Which list, and whose login it was opened by: another login or company never sees it. [booker]:
/// only that booker's records (null: the whole company's). [username]: shops are found by it too.
typedef ListKey = ({String? company, String? uid, String name, String? booker, String username});

const _idle = 5; // minutes
final _unused = <ListKey, int>{}; // minutes since each open list was last used or on a screen

/// Where a list comes from. Only tests replace it.
@visibleForTesting
Stream<SharedList> Function(ListKey key) listSource = _fromFirestore;

Query<Map<String, dynamic>> _query(ListKey key) {
  final col = companyCol(key.name);
  final booker = key.booker;
  if (booker == null) return col;
  if (key.name != 'customers') return col.where('userId', isEqualTo: booker);
  if (key.username.isEmpty) return col.where('salesmanUid', isEqualTo: booker);
  // One read for both: a shop saved with the name and the login comes once, not twice.
  return col.where(Filter.or(Filter('salesman', isEqualTo: key.username), Filter('salesmanUid', isEqualTo: booker)));
}

// Metadata changes too: otherwise nothing says that an unchanged saved copy is up to date.
Stream<SharedList> _fromFirestore(ListKey key) => listStates(_query(key).snapshots(includeMetadataChanges: true));

/// The list after each reading that changed it or its connection. Riverpod listens twice, so each
/// listener keeps its own account of what it has seen: with one between them, the second never heard
/// that an empty list was ready. (Not an async* function: that would keep the database connection
/// open after the list is closed.)
Stream<SharedList> listStates(Stream<QuerySnapshot<Map<String, dynamic>>> readings) => Stream.multi((out) {
      var docs = const <SharedDoc>[];
      var checked = false;
      var live = false;
      var first = true;
      final sub = readings.listen((s) {
        final changed = first || s.docChanges.isNotEmpty;
        final now = !s.metadata.isFromCache;
        if (!changed && now == live) return;
        if (changed) docs = s.docs; // the same list while nothing in it changed, so nothing is worked out again
        first = false;
        live = now;
        checked = checked || now;
        out.add(SharedList(docs, checked: checked, live: live));
      }, onError: out.addError, onDone: out.close);
      out.onCancel = sub.cancel;
    });

final _lists = StreamProvider.autoDispose.family<SharedList, ListKey>((ref, key) {
  _unused[key] = 0;
  var onScreen = true;
  final keep = ref.keepAlive();
  final timer = Timer.periodic(const Duration(minutes: 1), (_) {
    final n = _unused[key] = onScreen ? 0 : (_unused[key] ?? 0) + 1;
    if (n >= _idle) keep.close();
  });
  ref.onCancel(() => onScreen = false);
  ref.onResume(() => onScreen = true);
  ref.onDispose(timer.cancel);
  return listSource(key).map((l) {
    if (l.checked) _rememberWhole(key);
    return l;
  }).handleError((Object e, StackTrace s) {
    debugPrint('Shared list ${key.name} not read: $e');
    keep.close(); // tried again when next needed
    Error.throwWithStackTrace(e, s);
  });
});

SharedListProvider _list(String name, {String? booker, String username = ''}) =>
    _lists((company: Account.companyId, uid: Account.user?.uid, name: name, booker: booker, username: username));

/// Every shop in the company (admin side only).
SharedListProvider get shopsList => _list('customers');
SharedListProvider get productsList => _list('products');
SharedListProvider get areasList => _list('areas');

// The company's invoices, payments and logins (admin side only). The dashboard, Receivables, Opening
// balances and the reports share them.
SharedListProvider get invoicesList => _list('invoices');
SharedListProvider get khataEntriesList => _list('khata_entries');
SharedListProvider get officeRecoveriesList => _list('customer_recoveries');
SharedListProvider get sessionsList => _list('sessions');

/// The company's invoices dated from [from] up to (not including) [to]: from the shared list while
/// it's open and connected, else only those dates are read.
Future<List<SharedDoc>> companyInvoicesBetween(DateTime from, DateTime to) async {
  final open = docsNow(invoicesList, live: true);
  if (open != null) {
    final rows = [
      for (final d in open)
        if (d.data()['salesDateTs'] case final Timestamp t when !t.toDate().isBefore(from) && t.toDate().isBefore(to)) (t, d),
    ]..sort((a, b) => a.$1.compareTo(b.$1)); // by date, as the server gives them
    return [for (final r in rows) r.$2];
  }
  return (await companyCol('invoices')
          .where('salesDateTs', isGreaterThanOrEqualTo: Timestamp.fromDate(from))
          .where('salesDateTs', isLessThan: Timestamp.fromDate(to))
          .get())
      .docs;
}

/// One booker's records in [name] (invoices, khata_entries, crm_visits…), by their login.
SharedListProvider bookerList(String name, String uid) => _list(name, booker: uid);

/// A booker's shops, by their name or their login, so a renamed booker still sees theirs.
SharedListProvider bookerShopsList(String uid, String username) => _list('customers', booker: uid, username: username.trim());

/// A booker's invoices dated [salesDate] (dd-MM-yyyy): from their list while it's open and connected,
/// else read from the server, or from this phone's copy on a slow signal.
Future<List<SharedDoc>> bookerInvoicesOn(String uid, String salesDate) async {
  final open = docsNow(bookerList('invoices', uid), live: true);
  if (open != null) return [for (final d in open) if (d.data()['salesDate'] == salesDate) d];
  return (await quickQuery(companyCol('invoices').where('userId', isEqualTo: uid).where('salesDate', isEqualTo: salesDate))).docs;
}

/// The newest first, by the date in [field]. One just added, whose date the server hasn't set yet,
/// comes first; older ones without a date come last.
List<SharedDoc> newestFirst(List<SharedDoc> docs, String field) {
  final now = DateTime.now().add(const Duration(days: 1));
  DateTime at(SharedDoc d) {
    final v = d.data()[field];
    if (v is Timestamp) return v.toDate();
    return d.metadata.hasPendingWrites ? now : DateTime(1970);
  }

  return _sorted(docs, at, (DateTime a, DateTime b) => b.compareTo(a));
}

/// In the order of their names, whatever the capitals.
List<SharedDoc> byName(List<SharedDoc> docs) =>
    _sorted(docs, (d) => '${d.data()['name'] ?? ''}'.trim().toLowerCase(), (String a, String b) => a.compareTo(b));

List<SharedDoc> _sorted<K>(List<SharedDoc> docs, K Function(SharedDoc) key, int Function(K, K) compare) {
  final rows = [for (final d in docs) (key(d), d)]..sort((a, b) => compare(a.$1, b.$1));
  return [for (final r in rows) r.$2];
}

ListKey _keyOf(SharedListProvider list) => list.argument! as ListKey;

/// What [list] holds now, or null when it isn't open or the server hasn't confirmed it yet.
/// [live]: also null while the connection is down, for figures that are saved or decide something.
List<SharedDoc>? docsNow(SharedListProvider list, {bool live = false}) {
  if (!appState.exists(list)) return null;
  final now = appState.read(list).valueOrNull;
  if (now == null || !now.checked || (live && !now.live)) return null;
  _unused[_keyOf(list)] = 0;
  return now.docs;
}

/// What [list] holds, as soon as the server has confirmed it (at once when it's already open).
/// After [wait] without the server, or when the list fails, [orElse] is used: by default an
/// ordinary read, which gives this device's saved copy when offline.
Future<List<SharedDoc>> sharedDocs(
  SharedListProvider list, {
  Duration wait = const Duration(seconds: 12),
  Future<List<SharedDoc>> Function()? orElse,
}) async {
  final now = docsNow(list);
  if (now != null) return now;
  final key = _keyOf(list);
  _unused[key] = 0;
  final ready = Completer<List<SharedDoc>?>();
  final sub = appState.listen<AsyncValue<SharedList>>(list, fireImmediately: true, (_, v) {
    if (ready.isCompleted) return;
    if (v.hasError) return ready.complete(null);
    final l = v.valueOrNull;
    if (l != null && l.checked) ready.complete(l.docs);
  });
  try {
    final docs = await ready.future.timeout(wait, onTimeout: () => null);
    if (docs != null) return docs;
  } finally {
    sub.close();
  }
  return orElse != null ? orElse() : (await _query(key).get()).docs;
}

// Which lists this device has had in full. Its saved copy of any other may be only some of the
// records (a month's invoices read for a report), and balances worked out from those would be wrong.
final _whole = <ListKey>{};

String _wholeKey(ListKey k) => 'whole_list:${k.company}:${k.uid}:${k.name}:${k.booker}:${k.username}';

/// Remembers which lists were read in full, between openings of the app. Only tests replace it.
@visibleForTesting
Future<bool> Function(String key, {bool? set}) wholeStore = (key, {set}) async {
  final prefs = await SharedPreferences.getInstance();
  if (set != null) return prefs.setBool(key, set);
  return prefs.getBool(key) ?? false;
};

void _rememberWhole(ListKey key) {
  if (_whole.add(key)) wholeStore(_wholeKey(key), set: true).ignore();
}

/// This device's saved copy of [list], to show while the newest is on its way ([sharedDocs]). Null
/// when the whole list was never saved here. What's shown from it must say that it's being updated.
Future<List<SharedDoc>?> savedDocs(SharedListProvider list) async {
  final now = docsNow(list);
  if (now != null) return now;
  final key = _keyOf(list);
  try {
    if (!_whole.contains(key) && !await wholeStore(_wholeKey(key))) return null;
  } catch (_) {
    return null;
  }
  final ready = Completer<List<SharedDoc>?>();
  final sub = appState.listen<AsyncValue<SharedList>>(list, fireImmediately: true, (_, v) {
    if (ready.isCompleted) return;
    if (v.hasError) return ready.complete(null);
    if (v.valueOrNull case final l?) ready.complete(l.docs);
  });
  try {
    return await ready.future.timeout(const Duration(seconds: 12), onTimeout: () => null);
  } finally {
    sub.close();
  }
}

/// [savedDocs] of every list, or null unless all of them were saved. Also null when the first (the
/// invoices or shops) is empty: a browser may have thrown its copy away, and "nothing owed" would be wrong.
Future<List<List<SharedDoc>>?> savedDocsOfAll(List<SharedListProvider> lists) async {
  final all = await Future.wait(lists.map(savedDocs));
  return all.contains(null) || all.first!.isEmpty ? null : [for (final d in all) d!];
}
