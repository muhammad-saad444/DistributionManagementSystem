// Handing a booker's areas and shops to another booker: lists are merged without repeats.
import 'package:an_agency/core/account/account.dart';
import 'package:an_agency/features/users/data/handover.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test("the new booker keeps their own areas and gains the old booker's, without repeats", () {
    expect(mergeNames(['Saddar', 'Gulberg'], ['gulberg ', 'Model Town', 'Saddar']), ['Saddar', 'Gulberg', 'Model Town']);
  });

  test('empty names are dropped', () {
    expect(mergeNames(const [], ['', '  ', 'DHA']), ['DHA']);
    expect(mergeNames(const [], const []), isEmpty);
  });

  test('reads the old and new booker from a handover record', () {
    expect(namesFromAuditTitle('Work handed over: Ali Raza → Naeem'), ('Ali Raza', 'Naeem'));
    expect(namesFromAuditTitle('Areas from Ali given to Naeem'), isNull);
  });

  test('reads the areas noted on a handover record', () {
    expect(areasFromAuditNote('Naeem (Saddar, Gulberg , saddar)'), ['Saddar', 'Gulberg']);
    expect(areasFromAuditNote('Naeem (12)'), ['12']);
    expect(areasFromAuditNote('Ali'), isEmpty);
  });

  test("a list or shop saved with another booker's login is not theirs, even with the same name", () {
    expect(belongsTo('naeem8', 'naeem8'), isTrue);
    expect(belongsTo('', 'naeem8'), isTrue); // old records have no login
    expect(belongsTo(null, 'naeem8'), isTrue);
    expect(belongsTo('naeem10', 'naeem8'), isFalse);
  });

  AppUser booker(String uid, String name) =>
      AppUser(uid: uid, companyId: 'c', role: Role.booker, status: UserStatus.active, name: name, email: '$uid@x.com');
  Map<String, dynamic> logEntry(String to, DateTime at) => {
        'title': 'Work handed over: Rizwan → $to',
        'refId': 'rizwan',
        'byName': 'admin',
        'at': Timestamp.fromDate(at),
        'changes': [
          {'field': 'Areas', 'from': 'Rizwan', 'to': '$to (PIB COLONY, ZAFAR HOUSE)'},
          {'field': 'Shops', 'from': 'Rizwan', 'to': '$to (335)'},
        ],
      };

  test('reads an older handover from the activity log', () {
    final at = DateTime(2026, 12, 1, 18, 15);
    final r = HandoverRecord.fromAudit('a1', logEntry('Ali', at), [booker('ali', 'Ali'), booker('sara', 'Sara')])!;
    expect(r.saved, isFalse);
    expect((r.fromUid, r.fromName, r.toUid, r.toName), ('rizwan', 'Rizwan', 'ali', 'Ali'));
    expect(r.areas, ['PIB COLONY', 'ZAFAR HOUSE']);
    expect(r.shopCount, 335);
    expect(r.at, at);
  });

  test("when two bookers share the new booker's name, nobody is picked for them", () {
    final r = HandoverRecord.fromAudit('a1', logEntry('naeem', DateTime(2026)), [booker('n8', 'naeem'), booker('n10', 'Naeem')])!;
    expect(r.toUid, '');
  });

  test('a log entry already in the history is not listed twice', () {
    final at = DateTime(2026, 12, 1, 18, 15);
    final logged = HandoverRecord.fromAudit('a1', logEntry('Ali', at), [booker('ali', 'Ali')])!;
    HandoverRecord saved({String auditId = '', DateTime? when}) =>
        HandoverRecord(id: 's', auditId: auditId, fromUid: 'rizwan', fromName: 'Rizwan', toUid: 'ali', toName: 'Ali', at: when ?? at);
    expect(sameHandover(saved(auditId: 'a1'), logged), isTrue);
    expect(sameHandover(saved(auditId: 'other'), logged), isFalse);
    expect(sameHandover(saved(when: at.add(const Duration(seconds: 2))), logged), isTrue);
    expect(sameHandover(saved(when: at.add(const Duration(days: 3))), logged), isFalse);
  });

  test('a deleted user is neither active nor listed as active, and reads back as deleted', () {
    final u = booker('n10', 'naeem');
    final gone = AppUser(uid: u.uid, companyId: 'c', role: Role.booker, status: UserStatus.deleted, name: u.name, email: u.email);
    expect(gone.isDeleted, isTrue);
    expect(gone.isActive, isFalse);
    expect(u.isDeleted, isFalse);
    expect(UserStatus.values.byName('deleted'), UserStatus.deleted);
  });
}
