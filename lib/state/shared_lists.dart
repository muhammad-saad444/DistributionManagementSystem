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
// Bookers must not use [shopsList]: it is every shop in the company. Theirs are in booker_shops.dart.
import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../account/account.dart';

typedef SharedDoc = QueryDocumentSnapshot<Map<String, dynamic>>;
typedef SharedListProvider = AutoDisposeStreamProvider<SharedList>;

/// Holds the shared lists. The widgets get it in main.dart; other code uses it through [sharedDocs].
final ProviderContainer appState = ProviderContainer();

/// What a list holds now. [checked] is false while it is only this device's saved copy, and true
/// once the server has confirmed it.
class SharedList {
  final List<SharedDoc> docs;
  final bool checked;
  const SharedList(this.docs, {required this.checked});
}

/// Whose list it is. A different login or company never sees another one's.
typedef ListKey = ({String? company, String? uid, String name});

const _idle = 5; // minutes
final _unused = <ListKey, int>{}; // minutes since each open list was last used

/// Where a list comes from. Only tests replace it.
@visibleForTesting
Stream<SharedList> Function(String name) listSource = _fromFirestore;

Stream<SharedList> _fromFirestore(String name) {
  var checked = false;
  var first = true;
  // Metadata changes too: otherwise nothing says that an unchanged saved copy is up to date.
  // (Not an async* function: that would keep the database connection open after the list is closed.)
  return companyCol(name).snapshots(includeMetadataChanges: true).where((s) {
    final news = first || s.docChanges.isNotEmpty || (!checked && !s.metadata.isFromCache);
    first = false;
    checked = checked || !s.metadata.isFromCache;
    return news;
  }).map((s) => SharedList(s.docs, checked: checked));
}

final _lists = StreamProvider.autoDispose.family<SharedList, ListKey>((ref, key) {
  _unused[key] = 0;
  final keep = ref.keepAlive();
  final timer = Timer.periodic(const Duration(minutes: 1), (_) {
    final n = _unused[key] = (_unused[key] ?? 0) + 1;
    if (n >= _idle) keep.close(); // a screen still showing it keeps it open
  });
  ref.onDispose(timer.cancel);
  return listSource(key.name).handleError((Object e, StackTrace s) {
    debugPrint('Shared list ${key.name} not read: $e');
    keep.close(); // tried again when next needed
    Error.throwWithStackTrace(e, s);
  });
});

SharedListProvider _list(String name) => _lists((company: Account.companyId, uid: Account.user?.uid, name: name));

/// Every shop in the company (admin side only).
SharedListProvider get shopsList => _list('customers');
SharedListProvider get productsList => _list('products');
SharedListProvider get areasList => _list('areas');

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
List<SharedDoc>? docsNow(SharedListProvider list) {
  if (!appState.exists(list)) return null;
  final now = appState.read(list).valueOrNull;
  if (now == null || !now.checked) return null;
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
  return orElse != null ? orElse() : (await companyCol(key.name).get()).docs;
}
