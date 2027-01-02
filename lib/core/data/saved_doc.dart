// Something saved in the database, for screens that list it a page at a time without knowing Firestore.
import 'package:cloud_firestore/cloud_firestore.dart';

class SavedDoc {
  final DocumentSnapshot<Map<String, dynamic>> _doc; // also marks the place in the list for the next page
  const SavedDoc(this._doc);

  String get id => _doc.id;
  Map<String, dynamic> get data => _doc.data() ?? <String, dynamic>{};
}

List<SavedDoc> _all(QuerySnapshot<Map<String, dynamic>> s) => [for (final d in s.docs) SavedDoc(d)];

/// One page of [q], after [after] when given: from the server, or [saved]: only what this device
/// already has.
Future<List<SavedDoc>> readPage(Query<Map<String, dynamic>> q, {required int size, SavedDoc? after, bool saved = false}) async {
  q = q.limit(size);
  if (after != null) q = q.startAfterDocument(after._doc);
  return _all(await q.get(GetOptions(source: saved ? Source.cache : Source.server)));
}

/// Everything in [q].
Future<List<SavedDoc>> readAll(Query<Map<String, dynamic>> q) async => _all(await q.get());

/// Everything in [q], kept up to date.
Stream<List<SavedDoc>> watchAll(Query<Map<String, dynamic>> q) => q.snapshots().map(_all);
