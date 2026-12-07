// Handing a booker's work to another booker, e.g. when someone leaves and a new person takes
// over their route.
//
// What moves to the new booker:
//   - their areas (user_areas, kept by the booker's name),
//   - their shops: every shop saved under their name or their login (customers.salesman /
//     salesmanUid), and the shop list allocated to them (user_customers),
//   - their open CRM follow-ups.
// What stays with the old booker: their past invoices, payments collected, visits and reports,
// so history still shows who actually did the work.
import 'package:cloud_firestore/cloud_firestore.dart';

import '../audit/audit.dart';
import 'account.dart';

/// [incoming] added to [existing], without repeats (ignoring capitals and spaces), in order.
List<String> mergeNames(Iterable<String> existing, Iterable<String> incoming) {
  final seen = <String>{};
  final out = <String>[];
  for (final n in [...existing, ...incoming]) {
    final t = n.trim();
    if (t.isNotEmpty && seen.add(t.toLowerCase())) out.add(t);
  }
  return out;
}

/// The name a booker's shops and areas are filed under (the name they use in the app).
Future<String> bookerName(AppUser u) async {
  try {
    final s = (await companyCol('sessions').doc(u.uid).get()).data();
    final n = '${s?['username'] ?? ''}'.trim();
    if (n.isNotEmpty) return n;
  } catch (_) {}
  return u.display.trim();
}

/// What a booker has that can be handed over.
class Handover {
  final String fromName;
  final List<String> areas;
  final List<String> allocatedShops; // the shop list the office allocated (user_customers)
  final List<DocumentReference<Map<String, dynamic>>> shops; // shops saved under them
  final List<DocumentReference<Map<String, dynamic>>> followUps; // open ones
  const Handover(this.fromName, this.areas, this.allocatedShops, this.shops, this.followUps);

  bool get isEmpty => areas.isEmpty && allocatedShops.isEmpty && shops.isEmpty && followUps.isEmpty;
}

/// The docs a name-keyed list (user_areas / user_customers) is kept in for [name].
Future<List<QueryDocumentSnapshot<Map<String, dynamic>>>> _listDocs(String coll, String name) async =>
    (await companyCol(coll).where('username', isEqualTo: name).get()).docs;

/// [_listDocs] for [name], plus any kept under the booker's login ([uid]).
Future<List<QueryDocumentSnapshot<Map<String, dynamic>>>> _listDocsFor(String coll, String name, String uid) async {
  final results = await Future.wait([
    _listDocs(coll, name),
    companyCol(coll).where('uid', isEqualTo: uid).get().then((s) => s.docs),
  ]);
  return {for (final d in [...results[0], ...results[1]]) d.id: d}.values.toList();
}

List<String> _names(Iterable<QueryDocumentSnapshot<Map<String, dynamic>>> docs, String field) =>
    mergeNames(const [], [for (final d in docs) for (final x in (d.data()[field] as List? ?? const [])) '$x']);

/// Everything [from] has that would move.
Future<Handover> loadHandover(AppUser from) async {
  final name = await bookerName(from);
  final results = await Future.wait([
    _listDocsFor('user_areas', name, from.uid),
    _listDocsFor('user_customers', name, from.uid),
    companyCol('customers').where('salesman', isEqualTo: name).get().then((s) => s.docs),
    companyCol('customers').where('salesmanUid', isEqualTo: from.uid).get().then((s) => s.docs),
    // A company without the CRM module has no follow-ups (and may not read them).
    companyCol('crm_followups')
        .where('userId', isEqualTo: from.uid)
        .get()
        .then((s) => s.docs)
        .catchError((Object _) => <QueryDocumentSnapshot<Map<String, dynamic>>>[]),
  ]);
  final shops = {for (final d in [...results[2], ...results[3]]) d.id: d.reference};
  return Handover(
    name,
    _names(results[0], 'areas'),
    _names(results[1], 'customers'),
    shops.values.toList(),
    [for (final d in results[4]) if (d.data()['done'] != true) d.reference],
  );
}

/// Moves [h] (loaded for [from]) to [to]. Returns what moved: areas, shops, follow-ups.
Future<({int areas, int shops, int followUps})> handOver(AppUser from, AppUser to, Handover h) async {
  final toName = await bookerName(to);
  final writes = <void Function(WriteBatch)>[];

  // Areas and the allocated shop list: added to the new booker's, emptied from the old one's.
  for (final (coll, field, names) in [('user_areas', 'areas', h.areas), ('user_customers', 'customers', h.allocatedShops)]) {
    if (names.isEmpty) continue;
    final mine = await _listDocs(coll, toName);
    final target = mine.isNotEmpty ? mine.first.reference : companyCol(coll).doc(toName);
    final merged = mergeNames(_names(mine, field), names);
    writes.add((b) => b.set(
        target,
        // The login too, so the new booker finds them even if their name is spelled differently.
        {'username': toName, 'uid': to.uid, field: merged, 'updated_at': FieldValue.serverTimestamp()},
        SetOptions(merge: true)));
    for (final d in await _listDocsFor(coll, h.fromName, from.uid)) {
      if (d.reference.path == target.path) continue;
      writes.add((b) => b.update(d.reference, {field: <String>[], 'updated_at': FieldValue.serverTimestamp()}));
    }
  }
  for (final s in h.shops) {
    writes.add((b) => b.update(s, {
          'salesman': toName,
          'salesmanUid': to.uid,
          'handedOverFrom': h.fromName,
          'handedOverAt': FieldValue.serverTimestamp(),
        }));
  }
  for (final f in h.followUps) {
    writes.add((b) => b.update(f, {'userId': to.uid, 'userEmail': to.email}));
  }

  // Firestore takes up to 500 writes per batch.
  for (var i = 0; i < writes.length; i += 400) {
    final batch = FirebaseFirestore.instance.batch();
    for (final w in writes.skip(i).take(400)) {
      w(batch);
    }
    await batch.commit();
  }

  await logAudit(
    area: AuditArea.team,
    action: AuditAction.edit,
    refId: from.uid,
    title: 'Work handed over: ${h.fromName} → $toName',
    changes: [
      if (h.areas.isNotEmpty) AuditChange('Areas', h.fromName, '$toName (${h.areas.join(', ')})'),
      if (h.shops.isNotEmpty) AuditChange('Shops', h.fromName, '$toName (${h.shops.length})'),
      if (h.followUps.isNotEmpty) AuditChange('Follow-ups', h.fromName, '$toName (${h.followUps.length})'),
    ],
  );
  return (areas: h.areas.length, shops: h.shops.length, followUps: h.followUps.length);
}
