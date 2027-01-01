// Handing a booker's work to another booker, e.g. when someone leaves and a new person takes
// over their route.
//
// What moves to the new booker:
//   - their areas (user_areas, kept by the booker's name),
//   - their shops: every shop saved under their name or their login (customers.salesman /
//     salesmanUid), and the shop list allocated to them (user_customers),
//   - their open CRM follow-ups.
// Each handover is saved in the history (handovers), where an admin can later move the work to
// another booker, give it back, or change its areas.
// What stays with the old booker: their past invoices, payments collected, visits and reports,
// so history still shows who actually did the work.
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/foundation.dart' show debugPrint;

import 'package:an_agency/features/audit/data/audit.dart';
import 'package:an_agency/core/account/account.dart';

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

/// [_listDocs] for [name], plus any kept under the booker's login ([uid]). A list saved under the
/// same name but another login belongs to someone else with that name, so it's left out.
Future<List<QueryDocumentSnapshot<Map<String, dynamic>>>> _listDocsFor(String coll, String name, String uid) async {
  final results = await Future.wait([
    if (name.trim().isNotEmpty) _listDocs(coll, name) else Future.value(<QueryDocumentSnapshot<Map<String, dynamic>>>[]),
    if (uid.isNotEmpty)
      companyCol(coll).where('uid', isEqualTo: uid).get().then((s) => s.docs)
    else
      Future.value(<QueryDocumentSnapshot<Map<String, dynamic>>>[]),
  ]);
  return {
    for (final d in [...results[0], ...results[1]])
      if (belongsTo(d.data()['uid'], uid)) d.id: d,
  }.values.toList();
}

/// Whether a record saved with login [savedUid] (may be empty) is [uid]'s, when it was found by
/// name: one saved with someone else's login isn't, even if the names match.
bool belongsTo(Object? savedUid, String uid) {
  final s = '${savedUid ?? ''}'.trim();
  return s.isEmpty || uid.isEmpty || s == uid;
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
  // Shops found by name only when they weren't saved with another booker's login (two bookers
  // can share a name).
  final shops = {
    for (final d in [...results[2], ...results[3]])
      if (belongsTo(d.data()['salesmanUid'], from.uid)) d.id: d.reference,
  };
  return Handover(
    name,
    _names(results[0], 'areas'),
    _names(results[1], 'customers'),
    shops.values.toList(),
    [for (final d in results[4]) if (d.data()['done'] != true) d.reference],
  );
}


/// Writes that take [remove] off [fromName]/[fromUid]'s name-keyed list ([coll], field [field])
/// and add [add] to [toName]/[toUid]'s. Both may be the same list (e.g. two bookers who share a
/// name): it then ends up with exactly what it should, instead of the add being undone.
Future<List<void Function(WriteBatch)>> _listWrites(
  String coll,
  String field, {
  required String fromUid,
  required String fromName,
  required List<String> remove,
  required String toUid,
  required String toName,
  required List<String> add,
}) async {
  final refs = <String, DocumentReference<Map<String, dynamic>>>{};
  final lists = <String, List<String>>{};
  if (remove.isNotEmpty && (fromUid.isNotEmpty || fromName.trim().isNotEmpty)) {
    final gone = {for (final a in remove) a.trim().toLowerCase()};
    for (final d in await _listDocsFor(coll, fromName, fromUid)) {
      refs[d.reference.path] = d.reference;
      lists[d.reference.path] = [for (final a in _names([d], field)) if (!gone.contains(a.toLowerCase())) a];
    }
  }
  String? targetPath;
  if (add.isNotEmpty) {
    final mine = await _listDocsFor(coll, toName, toUid);
    final own = mine.where((d) => '${d.data()['uid'] ?? ''}' == toUid).toList();
    final t = own.isNotEmpty ? own.first : (mine.isNotEmpty ? mine.first : null);
    final ref = t?.reference ?? companyCol(coll).doc(toName.trim().isNotEmpty ? toName.trim() : toUid);
    targetPath = ref.path;
    refs[ref.path] = ref;
    lists[ref.path] = mergeNames(lists[ref.path] ?? (t == null ? const [] : _names([t], field)), add);
  }
  return [
    for (final e in refs.entries)
      (b) => b.set(
            e.value,
            {
              // The login too, so the booker finds the list even if their name is spelled differently.
              if (e.key == targetPath) ...{'username': toName, 'uid': toUid},
              field: lists[e.key],
              'updated_at': FieldValue.serverTimestamp(),
            },
            SetOptions(merge: true),
          ),
  ];
}

/// Commits [writes], at most 400 to a batch (Firestore takes up to 500).
Future<void> _commit(List<void Function(WriteBatch)> writes) async {
  for (var i = 0; i < writes.length; i += 400) {
    final batch = FirebaseFirestore.instance.batch();
    for (final w in writes.skip(i).take(400)) {
      w(batch);
    }
    await batch.commit();
  }
}

/// One line in a handover's edit history.
Map<String, dynamic> _edit(String what) =>
    {'at': Timestamp.now(), 'byName': Account.user?.display ?? '', 'what': what};

/// Moves [h] (loaded for [from]) to [to] and records it in the handover history. Returns what
/// moved: areas, shops, follow-ups.
Future<({int areas, int shops, int followUps})> handOver(AppUser from, AppUser to, Handover h) async {
  final toName = await bookerName(to);
  final writes = <void Function(WriteBatch)>[
    // Areas and the allocated shop list: added to the new booker's, taken off the old one's.
    ...await _listWrites('user_areas', 'areas',
        fromUid: from.uid, fromName: h.fromName, remove: h.areas, toUid: to.uid, toName: toName, add: h.areas),
    ...await _listWrites('user_customers', 'customers',
        fromUid: from.uid,
        fromName: h.fromName,
        remove: h.allocatedShops,
        toUid: to.uid,
        toName: toName,
        add: h.allocatedShops),
  ];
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
  await _commit(writes);

  try {
    await companyCol('handovers').add({
      'fromUid': from.uid,
      'fromName': h.fromName,
      'fromEmail': from.email,
      'toUid': to.uid,
      'toName': toName,
      'toEmail': to.email,
      'areas': h.areas,
      'shopIds': [for (final s in h.shops) s.id],
      'followUps': h.followUps.length,
      'at': FieldValue.serverTimestamp(),
      'by': Account.user?.uid ?? '',
      'byName': Account.user?.display ?? '',
      'undone': false,
      'edits': const [],
    });
  } catch (e) {
    // The work has moved; only the history entry is missing (the activity log still has it).
    debugPrint('Saving the handover record failed: $e');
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
// Handover history: every handover, and changing one after it's done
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

class HandoverEdit {
  final DateTime? at;
  final String byName;
  final String what;
  const HandoverEdit(this.at, this.byName, this.what);
}

/// One handover: saved in the history ([id] set), or found only in the activity log (older ones,
/// from before the history was kept), which must be added to the history before it can be changed.
class HandoverRecord {
  final String id;
  final String auditId;
  final String fromUid;
  final String fromName;
  final String toUid; // who has the work now; '' when a log entry's name matches nobody (or several)
  final String toName;
  final DateTime? at;
  final String byName;
  final List<String> areas;
  final List<String> shopIds;
  final int shopCount;
  final int followUps;
  final bool undone; // given back to the old booker
  final List<HandoverEdit> edits;

  const HandoverRecord({
    this.id = '',
    this.auditId = '',
    required this.fromUid,
    required this.fromName,
    required this.toUid,
    required this.toName,
    this.at,
    this.byName = '',
    this.areas = const [],
    this.shopIds = const [],
    int? shopCount,
    this.followUps = 0,
    this.undone = false,
    this.edits = const [],
  }) : shopCount = shopCount ?? shopIds.length;

  bool get saved => id.isNotEmpty;

  factory HandoverRecord.fromMap(String id, Map<String, dynamic> m) {
    String s(dynamic v) => (v ?? '').toString().trim();
    DateTime? t(dynamic v) => v is Timestamp ? v.toDate() : null;
    final shopIds = [for (final x in (m['shopIds'] as List? ?? const [])) '$x'];
    return HandoverRecord(
      id: id,
      auditId: s(m['auditId']),
      fromUid: s(m['fromUid']),
      fromName: s(m['fromName']),
      toUid: s(m['toUid']),
      toName: s(m['toName']),
      at: t(m['at']),
      byName: s(m['byName']),
      areas: [for (final x in (m['areas'] as List? ?? const [])) '$x'],
      shopIds: shopIds,
      followUps: (m['followUps'] as num?)?.toInt() ?? 0,
      undone: m['undone'] == true,
      edits: [
        for (final e in (m['edits'] as List? ?? const []))
          if (e is Map) HandoverEdit(t(e['at']), s(e['byName']), s(e['what'])),
      ],
    );
  }

  /// A handover from an activity-log entry; [users] find who got it, when only one has that name.
  static HandoverRecord? fromAudit(String auditId, Map<String, dynamic> m, List<AppUser> users) {
    String s(dynamic v) => (v ?? '').toString().trim();
    final names = namesFromAuditTitle(s(m['title']));
    if (names == null) return null;
    final changes = [for (final c in (m['changes'] as List? ?? const [])) if (c is Map) c];
    String note(String field) => s(changes.firstWhere((c) => s(c['field']) == field, orElse: () => const {})['to']);
    final shopNote = areasFromAuditNote(note('Shops'));
    final matches = [for (final u in users) if (u.name.trim().toLowerCase() == names.$2.toLowerCase()) u];
    return HandoverRecord(
      auditId: auditId,
      fromUid: s(m['refId']),
      fromName: names.$1,
      toUid: matches.length == 1 ? matches.first.uid : '',
      toName: names.$2,
      at: m['at'] is Timestamp ? (m['at'] as Timestamp).toDate() : null,
      byName: s(m['byName']),
      areas: areasFromAuditNote(note('Areas')),
      shopCount: shopNote.length == 1 ? int.tryParse(shopNote.first) ?? 0 : 0,
    );
  }
}

/// Whether a log entry is a handover already in the history (saved from it, or the same one:
/// same old booker and new booker's name, within a few minutes).
bool sameHandover(HandoverRecord saved, HandoverRecord logged) {
  if (saved.auditId.isNotEmpty) return saved.auditId == logged.auditId;
  if (saved.fromUid != logged.fromUid || saved.toName.toLowerCase() != logged.toName.toLowerCase()) return false;
  final a = saved.at, b = logged.at;
  return a == null || b == null || a.difference(b).abs() < const Duration(minutes: 10);
}

/// Every handover, newest first: the saved history, plus older ones found only in the activity log.
Future<List<HandoverRecord>> loadHandoverHistory(List<AppUser> users) async {
  Future<List<QueryDocumentSnapshot<Map<String, dynamic>>>> docs(Query<Map<String, dynamic>> q) =>
      q.get().then((s) => s.docs).catchError((Object _) => <QueryDocumentSnapshot<Map<String, dynamic>>>[]);
  final results = await Future.wait([
    docs(companyCol('handovers')),
    docs(companyCol('audit_log').where('area', isEqualTo: 'team')),
  ]);
  final saved = [for (final d in results[0]) HandoverRecord.fromMap(d.id, d.data())];
  final logged = [
    for (final d in results[1])
      if (HandoverRecord.fromAudit(d.id, d.data(), users) case final r?)
        if (!saved.any((s) => sameHandover(s, r))) r,
  ];
  return [...saved, ...logged]..sort((a, b) => (b.at ?? DateTime(2000)).compareTo(a.at ?? DateTime(2000)));
}

/// Saves a handover found only in the activity log to the history, with [to] as the booker who
/// has the work now (their shops handed over from the old booker come with it).
Future<HandoverRecord> addToHistory(HandoverRecord r, AppUser to) async {
  final toName = await bookerName(to);
  final snap = await companyCol('customers').where('handedOverFrom', isEqualTo: r.fromName).get();
  final shopIds = [
    for (final d in snap.docs)
      if ('${d.data()['salesmanUid'] ?? ''}' == to.uid ||
          ('${d.data()['salesmanUid'] ?? ''}'.isEmpty && '${d.data()['salesman'] ?? ''}'.trim() == toName))
        d.id,
  ];
  final data = {
    'auditId': r.auditId,
    'fromUid': r.fromUid,
    'fromName': r.fromName,
    'toUid': to.uid,
    'toName': toName,
    'toEmail': to.email,
    'areas': r.areas,
    'shopIds': shopIds,
    'followUps': r.followUps,
    'at': r.at == null ? FieldValue.serverTimestamp() : Timestamp.fromDate(r.at!),
    'by': Account.user?.uid ?? '',
    'byName': r.byName,
    'undone': false,
    'edits': [_edit('Added to the history, with ${to.display} holding the work')],
  };
  final ref = await companyCol('handovers').add(data);
  return HandoverRecord.fromMap(ref.id, {...data, 'at': r.at == null ? Timestamp.now() : Timestamp.fromDate(r.at!), 'edits': const []});
}

/// Moves a handover's shops and areas from whoever has them now to [to]; to the old booker it
/// gives the work back. Shops the holder has since handed on are left where they are. Returns how
/// many shops moved.
Future<int> changeHandoverHolder(HandoverRecord r, AppUser to) async {
  final toName = await bookerName(to);
  final giveBack = to.uid == r.fromUid;
  final writes = <void Function(WriteBatch)>[];
  var moved = 0;
  for (var i = 0; i < r.shopIds.length; i += 30) {
    final chunk = r.shopIds.sublist(i, i + 30 > r.shopIds.length ? r.shopIds.length : i + 30);
    final snap = await companyCol('customers').where(FieldPath.documentId, whereIn: chunk).get();
    for (final d in snap.docs) {
      final uid = '${d.data()['salesmanUid'] ?? ''}'.trim();
      final name = '${d.data()['salesman'] ?? ''}'.trim();
      if (uid != r.toUid && !(uid.isEmpty && name == r.toName)) continue;
      moved++;
      writes.add((b) => b.update(d.reference, {
            'salesman': toName,
            'salesmanUid': to.uid,
            'handedOverFrom': giveBack ? FieldValue.delete() : r.fromName,
            'handedOverAt': giveBack ? FieldValue.delete() : FieldValue.serverTimestamp(),
          }));
    }
  }
  writes.addAll(await _listWrites('user_areas', 'areas',
      fromUid: r.toUid, fromName: r.toName, remove: r.areas, toUid: to.uid, toName: toName, add: r.areas));
  await _commit(writes);

  final what = giveBack ? 'Given back to ${to.display}' : 'Moved from ${r.toName} to ${to.display}';
  await companyCol('handovers').doc(r.id).update({
    'toUid': to.uid,
    'toName': toName,
    'toEmail': to.email,
    'undone': giveBack,
    'edits': FieldValue.arrayUnion([_edit('$what ($moved shops, ${r.areas.length} areas)')]),
  });
  await logAudit(
    area: AuditArea.team,
    action: AuditAction.edit,
    refId: r.fromUid,
    title: 'Handover changed: ${r.fromName} → $toName',
    changes: [
      AuditChange('Holder', r.toName, toName),
      if (r.areas.isNotEmpty) AuditChange('Areas', r.toName, '$toName (${r.areas.join(', ')})'),
      AuditChange('Shops', r.toName, '$toName ($moved)'),
    ],
  );
  return moved;
}

/// Sets the areas that came with a handover: ones added go to the booker who has it, ones taken
/// out come off their list.
Future<void> editHandoverAreas(HandoverRecord r, AppUser holder, List<String> areas) async {
  final had = {for (final a in r.areas) a.toLowerCase()};
  final now = {for (final a in areas) a.toLowerCase()};
  final added = [for (final a in areas) if (!had.contains(a.toLowerCase())) a];
  final removed = [for (final a in r.areas) if (!now.contains(a.toLowerCase())) a];
  if (added.isEmpty && removed.isEmpty) return;
  final name = await bookerName(holder);
  await _commit(await _listWrites('user_areas', 'areas',
      fromUid: holder.uid, fromName: name, remove: removed, toUid: holder.uid, toName: name, add: added));
  await companyCol('handovers').doc(r.id).update({
    'areas': mergeNames(const [], areas),
    'edits': FieldValue.arrayUnion([
      _edit([
        if (added.isNotEmpty) 'Areas added: ${added.join(', ')}',
        if (removed.isNotEmpty) 'Areas taken out: ${removed.join(', ')}',
      ].join('. ')),
    ]),
  });
  await logAudit(
    area: AuditArea.team,
    action: AuditAction.edit,
    refId: r.fromUid,
    title: 'Handover areas changed: ${r.fromName} → $name',
    changes: [
      if (added.isNotEmpty) AuditChange('Areas added', '', added.join(', ')),
      if (removed.isNotEmpty) AuditChange('Areas taken out', removed.join(', '), ''),
    ],
  );
}
