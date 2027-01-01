// The shared shops, products and areas: read once, kept up to date, closed when unused.
// ignore_for_file: subtype_of_sealed_class, depend_on_referenced_packages
import 'dart:async';

import 'package:an_agency/account/account.dart';
import 'package:an_agency/inventory/inventory_data.dart';
import 'package:an_agency/state/shared_lists.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';

class _Meta extends Fake implements SnapshotMetadata {
  @override
  final bool hasPendingWrites;
  _Meta(this.hasPendingWrites);
}

class _Doc extends Fake implements QueryDocumentSnapshot<Map<String, dynamic>> {
  @override
  final String id;
  final Map<String, dynamic> _m;
  final bool saving;
  _Doc(this.id, this._m, {this.saving = false});
  @override
  Map<String, dynamic> data() => {..._m};
  @override
  SnapshotMetadata get metadata => _Meta(saving);
}

SharedDoc _product(String name, {num stock = 0}) => _Doc(name, {'productName': name, 'stock': stock});

void main() {
  late List<(String, StreamController<SharedList>)> opened;
  var company = 0;

  setUp(() {
    opened = [];
    listSource = (name) {
      final c = StreamController<SharedList>();
      opened.add((name, c));
      return c.stream;
    };
    _signIn('company${company++}');
  });

  Future<void> settle() => Future<void>.delayed(const Duration(milliseconds: 5));

  test('many screens asking together start one list, and later ones get it at once', () async {
    final a = sharedDocs(productsList), b = sharedDocs(productsList);
    await settle();
    expect(opened.length, 1);
    opened.single.$2.add(SharedList([_product('Tea')], checked: true));
    expect((await a).length, 1);
    expect((await b).length, 1);
    expect((await sharedDocs(productsList)).single.id, 'Tea');
    expect(opened.length, 1);
  });

  test("waits for the server when it only has this device's saved copy", () async {
    var done = false;
    final a = sharedDocs(shopsList).then((d) {
      done = true;
      return d;
    });
    await settle();
    opened.single.$2.add(SharedList([_Doc('old', {})], checked: false));
    await settle();
    expect(done, isFalse);
    expect(docsNow(shopsList), isNull);
    opened.single.$2.add(SharedList([_Doc('old', {}), _Doc('new', {})], checked: true));
    expect((await a).length, 2);
  });

  test('a change arrives without reading again, in the product list by name too', () async {
    final first = loadProductIndex();
    await settle();
    opened.single.$2.add(SharedList([_product('Tea', stock: 5)], checked: true));
    expect((await first).byName('tea')!.onHand, 5);
    expect(identical(cachedProductIndex, cachedProductIndex), isTrue); // worked out once
    opened.single.$2.add(SharedList([_product('Tea', stock: 3), _product('Oil')], checked: true));
    await settle();
    expect(cachedProductIndex!.byName('tea')!.onHand, 3);
    expect((await loadProductIndex()).all.length, 2);
    expect(opened.length, 1);
  });

  test("another company or login never gets this one's list", () async {
    final a = sharedDocs(shopsList);
    await settle();
    opened.single.$2.add(SharedList([_Doc('mine', {})], checked: true));
    await a;
    _signIn('another');
    expect(docsNow(shopsList), isNull);
    final b = sharedDocs(shopsList);
    await settle();
    expect(opened.length, 2);
    opened.last.$2.add(const SharedList([], checked: true));
    expect(await b, isEmpty);
    _signIn('another', uid: 'someone else');
    expect(docsNow(shopsList), isNull);
  });

  test('when the list fails the ordinary read is used, and the list is tried again next time', () async {
    final a = sharedDocs(areasList, orElse: () async => [_Doc('read', {})]);
    await settle();
    opened.single.$2.addError('no permission');
    expect((await a).single.id, 'read');
    await settle();
    final b = sharedDocs(areasList);
    await settle();
    expect(opened.length, 2);
    opened.last.$2.add(SharedList([_Doc('list', {})], checked: true));
    expect((await b).single.id, 'list');
  });

  test('no answer from the server: the ordinary read is used after the wait', () async {
    final a = await sharedDocs(areasList, wait: const Duration(milliseconds: 20), orElse: () async => [_Doc('saved', {})]);
    expect(a.single.id, 'saved');
  });

  test('closed after five minutes unused, but not while a screen shows it or it is being used', () {
    fakeAsync((t) {
      sharedDocs(productsList).ignore();
      t.flushMicrotasks();
      opened.single.$2.add(SharedList([_product('Tea')], checked: true));
      t.flushMicrotasks();
      t.elapse(const Duration(minutes: 4));
      expect(docsNow(productsList), isNotNull); // used: another five minutes
      t.elapse(const Duration(minutes: 4));
      expect(opened.single.$2.hasListener, isTrue);
      final screen = appState.listen(productsList, (_, _) {});
      t.elapse(const Duration(minutes: 20));
      expect(opened.single.$2.hasListener, isTrue);
      screen.close();
      t.elapse(const Duration(minutes: 1));
      expect(opened.single.$2.hasListener, isFalse);
      expect(docsNow(productsList), isNull);
    });
  });

  test('newest first: one being saved on top, ones without a date last; shops by name', () {
    final t = DateTime(2026, 5);
    final docs = <SharedDoc>[
      _Doc('none', {'name': 'beta'}),
      _Doc('old', {'name': 'Alpha', 'at': Timestamp.fromDate(t)}),
      _Doc('saving', {'name': 'delta', 'at': null}, saving: true),
      _Doc('new', {'name': 'Charlie', 'at': Timestamp.fromDate(t.add(const Duration(days: 3)))}),
    ];
    expect([for (final d in newestFirst(docs, 'at')) d.id], ['saving', 'new', 'old', 'none']);
    expect([for (final d in byName(docs)) d.id], ['old', 'none', 'new', 'saving']);
  });
}

void _signIn(String company, {String uid = 'me'}) => Account.user =
    AppUser(uid: uid, companyId: company, role: Role.owner, status: UserStatus.active, name: 'Owner', email: 'o@demo.example');
