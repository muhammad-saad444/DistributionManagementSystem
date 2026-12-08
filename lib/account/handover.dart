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
import '../report_areas.dart' show bookerAreas;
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

// =============================================================================
// Handovers already done: which areas should have moved, and giving them now
// =============================================================================

/// The areas listed in a handover's audit note, e.g. "Naeem (Saddar, Gulberg)".
List<String> areasFromAuditNote(String note) {
  final open = note.lastIndexOf('(');
  final close = note.lastIndexOf(')');
  if (open < 0 || close <= open) return const [];
  return mergeNames(const [], note.substring(open + 1, close).split(','));
}

/// "Work handed over: Ali → Naeem" as (Ali, Naeem), or null.
(String, String)? namesFromAuditTitle(String title) {
  const prefix = 'Work handed over:';
  if (!title.startsWith(prefix)) return null;
  final parts = title.substring(prefix.length).split('→');
  if (parts.length != 2) return null;
  final from = parts[0].trim(), to = parts[1].trim();
  return from.isEmpty || to.isEmpty ? null : (from, to);
}

/// One handover done earlier, with the areas that should have gone with it.
class PastHandover {
  final String fromName;
  final String fromUid; // '' when only the shops record it
  final String toName;
  final DateTime? at;
  final List<String> areas; // what should have moved
  final AppUser? to; // the booker who got the work, when found
  final List<String> toAreas; // areas allocated to them now
  const PastHandover(this.fromName, this.fromUid, this.toName, this.at, this.areas, this.to, this.toAreas);

  List<String> get missing {
    final have = {for (final a in toAreas) a.toLowerCase()};
    return [for (final a in areas) if (!have.contains(a.toLowerCase())) a];
  }
}

/// Every handover found in the audit log or on handed-over shops, newest first.
Future<List<PastHandover>> loadPastHandovers(List<AppUser> users) async {
  Future<List<Map<String, dynamic>>> rows(Query<Map<String, dynamic>> q) => q
      .get()
      .then((s) => [for (final d in s.docs) {...d.data(), '_id': d.id}])
      .catchError((Object _) => <Map<String, dynamic>>[]);
  final results = await Future.wait([
    rows(companyCol('audit_log').where('area', isEqualTo: 'team')),
    rows(companyCol('customers').where('handedOverFrom', isGreaterThan: '')),
    rows(companyCol('user_areas')),
    rows(companyCol('sessions')),
  ]);
  final audit = results[0], shops = results[1], areaDocs = results[2], sessions = results[3];

  String s(dynamic v) => (v ?? '').toString().trim();
  final loginName = {for (final m in sessions) s(m['_id']): s(m['username'])};
  final byUid = {for (final u in users) u.uid: u};

  /// The names a user may be filed under: their login name, their name and their email.
  Set<String> namesOf(AppUser u) =>
      {for (final n in [loginName[u.uid] ?? '', u.name, u.email, u.display]) if (n.trim().isNotEmpty) n.trim().toLowerCase()};

  AppUser? userNamed(String name) {
    final n = name.trim().toLowerCase();
    for (final u in users) {
      if (namesOf(u).contains(n)) return u;
    }
    return null;
  }

  /// Areas kept for a booker in user_areas: by login, or under any of their names.
  List<String> allocatedTo({String uid = '', Set<String> names = const {}}) => mergeNames(const [], [
        for (final m in areaDocs)
          if ((uid.isNotEmpty && s(m['uid']) == uid) ||
              names.contains(s(m['username']).toLowerCase()) ||
              names.contains(s(m['_id']).toLowerCase()))
            for (final a in (m['areas'] as List? ?? const [])) '$a',
      ]);

  // One entry per (old booker, new booker).
  final found = <String, ({String from, String fromUid, String to, String toUid, DateTime? at, List<String> areas})>{};
  void add(String from, String fromUid, String to, String toUid, DateTime? at, Iterable<String> areas) {
    final key = '${from.toLowerCase()}→${toUid.isNotEmpty ? toUid : to.toLowerCase()}';
    final old = found[key];
    found[key] = (
      from: from,
      fromUid: fromUid.isNotEmpty ? fromUid : (old?.fromUid ?? ''),
      to: old?.to ?? to,
      toUid: toUid.isNotEmpty ? toUid : (old?.toUid ?? ''),
      at: old?.at ?? at,
      areas: mergeNames(old?.areas ?? const [], areas),
    );
  }

  for (final m in audit) {
    final names = namesFromAuditTitle(s(m['title']));
    if (names == null) continue;
    final at = m['at'] is Timestamp ? (m['at'] as Timestamp).toDate() : null;
    final noted = [
      for (final c in (m['changes'] as List? ?? const []))
        if (c is Map && s(c['field']) == 'Areas') ...areasFromAuditNote(s(c['to'])),
    ];
    add(names.$1, s(m['refId']), names.$2, userNamed(names.$2)?.uid ?? '', at, noted);
  }
  for (final m in shops) {
    final toUid = s(m['salesmanUid']);
    add(s(m['handedOverFrom']), '', s(m['salesman']), toUid, null, [s(m['area'])]);
  }

  final out = <PastHandover>[];
  for (final h in found.values) {
    final from = h.fromUid.isNotEmpty ? byUid[h.fromUid] : userNamed(h.from);
    // The old booker's own list too: it stayed with them when their name didn't match.
    final fromAreas = allocatedTo(
      uid: from?.uid ?? h.fromUid,
      names: {h.from.toLowerCase(), if (from != null) ...namesOf(from)},
    );
    final to = h.toUid.isNotEmpty ? byUid[h.toUid] : userNamed(h.to);
    out.add(PastHandover(
      h.from,
      from?.uid ?? h.fromUid,
      to?.display ?? h.to,
      h.at,
      mergeNames(h.areas, fromAreas),
      to,
      // Exactly what the new booker's bill shows: a list saved under another of their names (e.g.
      // their email, when they hadn't logged in yet at the handover) doesn't reach them, so it
      // mustn't count as given.
      to == null ? const [] : await bookerAreas(to.uid, username: loginName[to.uid] ?? ''),
    ));
  }
  out.sort((a, b) => (b.at ?? DateTime(2000)).compareTo(a.at ?? DateTime(2000)));
  return out;
}

/// Adds [areas] to [to]'s allocated areas, kept under their login and login name. Returns how
/// many were new.
Future<int> giveAreas(AppUser to, List<String> areas, {String fromName = ''}) async {
  final name = await bookerName(to);
  final mine = await _listDocsFor('user_areas', name, to.uid);
  final had = _names(mine, 'areas');
  final merged = mergeNames(had, areas);
  final added = merged.length - had.length;
  final target = mine.isNotEmpty ? mine.first.reference : companyCol('user_areas').doc(name);
  await target.set(
    {'username': name, 'uid': to.uid, 'areas': merged, 'updated_at': FieldValue.serverTimestamp()},
    SetOptions(merge: true),
  );
  if (added > 0) {
    await logAudit(
      area: AuditArea.team,
      action: AuditAction.edit,
      refId: to.uid,
      title: 'Areas from ${fromName.isEmpty ? 'a handover' : fromName} given to $name',
      changes: [AuditChange('Areas', '', '$name (${merged.where((a) => !had.contains(a)).join(', ')})')],
    );
  }
  return added;
}
