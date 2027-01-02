// The shared shops, products and areas: read once, kept up to date, closed when unused.
// ignore_for_file: subtype_of_sealed_class, depend_on_referenced_packages
import 'dart:async';

import 'package:an_agency/features/dashboard/screens/booker_dashboard.dart' show recentInvoices;
import 'package:an_agency/core/account/account.dart';
import 'package:an_agency/features/inventory/data/inventory_data.dart';
import 'package:an_agency/features/khata/data/khata_data.dart' show loadCompanyKhata, loadShopKhata, savedCompanyKhata;
import 'package:an_agency/core/providers/shared_lists.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';

class _Meta extends Fake implements SnapshotMetadata {
  @override
  final bool hasPendingWrites;
  @override
  final bool isFromCache;
  _Meta(this.hasPendingWrites, [this.isFromCache = false]);
}

class _Change extends Fake implements DocumentChange<Map<String, dynamic>> {}

class _Reading extends Fake implements QuerySnapshot<Map<String, dynamic>> {
  @override
  final List<SharedDoc> docs;
  final bool cached;
  final int changes;
  _Reading(this.docs, {required this.cached, required this.changes});
  @override
  SnapshotMetadata get metadata => _Meta(false, cached);
  @override
  List<DocumentChange<Map<String, dynamic>>> get docChanges => [for (var i = 0; i < changes; i++) _Change()];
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

  late Map<String, bool> store;

  setUp(() {
    store = {};
    wholeStore = (key, {set}) async => set == null ? store[key] ?? false : store[key] = set;
    opened = [];
    listSource = (key) {
      final c = StreamController<SharedList>();
      opened.add((key.name, c));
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
      t.elapse(const Duration(minutes: 3));
      expect(opened.single.$2.hasListener, isTrue); // the next page may want it: five minutes from here
      t.elapse(const Duration(minutes: 3));
      expect(opened.single.$2.hasListener, isFalse);
      expect(docsNow(productsList), isNull);
    });
  });

  test('an empty list is ready as soon as the server says so, for every listener', () async {
    final readings = StreamController<QuerySnapshot<Map<String, dynamic>>>.broadcast();
    listSource = (_) => listStates(readings.stream);
    final a = sharedDocs(areasList, wait: const Duration(seconds: 2), orElse: () async => fail('waited in vain'));
    await settle();
    readings.add(_Reading(const [], cached: false, changes: 0));
    expect(await a, isEmpty);
    expect(docsNow(areasList), isEmpty);
  });

  test('saved copy, then confirmed unchanged, then offline, then a change', () async {
    final readings = StreamController<QuerySnapshot<Map<String, dynamic>>>.broadcast();
    final seen = <SharedList>[], other = <SharedList>[];
    final states = listStates(readings.stream);
    final subs = [states.listen(seen.add), states.listen(other.add)];
    final docs = [_product('Tea')];
    for (final r in [
      _Reading(docs, cached: true, changes: 1),
      _Reading(docs, cached: false, changes: 0),
      _Reading(docs, cached: false, changes: 0), // nothing new: not passed on
      _Reading(docs, cached: true, changes: 0),
      _Reading([...docs, _product('Oil')], cached: false, changes: 1),
    ]) {
      readings.add(r);
      await settle();
    }
    expect([for (final l in seen) (l.docs.length, l.checked, l.live)], [(1, false, false), (1, true, true), (1, true, false), (2, true, true)]);
    expect(other.length, 4);
    expect(identical(seen[0].docs, seen[2].docs), isTrue);
    for (final c in subs) {
      await c.cancel();
    }
    expect(readings.hasListener, isFalse);
  });

  group("a booker's own lists", () {
    SharedDoc invoice(String no, String shop, num total, String day, {DateTime? at, bool saving = false}) => _Doc(no, {
          'invoiceNumber': no,
          'customer': shop,
          'total': total,
          'grandTotal': total,
          'salesDate': day,
          'createdAt': at == null ? null : Timestamp.fromDate(at),
        }, saving: saving);

    Future<StreamController<SharedList>> open(SharedListProvider list, List<SharedDoc> docs) async {
      final a = sharedDocs(list);
      await settle();
      opened.last.$2.add(SharedList(docs, checked: true));
      await a;
      return opened.last.$2;
    }

    test("two bookers' lists are kept apart", () async {
      await open(bookerList('invoices', 'a'), [invoice('1', 'Star', 10, '01-01-2027')]);
      expect(docsNow(bookerList('invoices', 'b')), isNull);
      expect(docsNow(bookerShopsList('a', 'Ali')), isNull);
    });

    test("a day's invoices come from the open list, with one just booked", () async {
      final list = await open(bookerList('invoices', 'me'), [invoice('1', 'Star', 10, '01-01-2027'), invoice('2', 'Star', 20, '02-01-2027')]);
      expect([for (final d in await bookerInvoicesOn('me', '01-01-2027')) d.id], ['1']);
      list.add(SharedList([
        invoice('1', 'Star', 10, '01-01-2027'),
        invoice('2', 'Star', 20, '02-01-2027'),
        invoice('3', 'City', 30, '01-01-2027', saving: true),
      ], checked: true));
      await settle();
      expect([for (final d in await bookerInvoicesOn('me', '01-01-2027')) d.id], ['1', '3']);
    });

    test("while the connection is down the list isn't used for figures that are saved", () async {
      final list = await open(bookerList('invoices', 'me'), [invoice('1', 'Star', 10, '01-01-2027')]);
      list.add(SharedList([invoice('1', 'Star', 10, '01-01-2027')], checked: true, live: false));
      await settle();
      expect(docsNow(bookerList('invoices', 'me'), live: true), isNull);
      expect(docsNow(bookerList('invoices', 'me')), isNotNull); // still fine to show
    });

    test("the credit check's khata for one shop comes from the open lists", () async {
      await open(bookerList('invoices', 'me'), [
        invoice('1', 'Star', 1000, '01-01-2027', at: DateTime(2027)),
        invoice('2', 'Star ', 500, '01-01-2027', at: DateTime(2027)),
        invoice('3', 'City', 9000, '01-01-2027', at: DateTime(2027)),
      ]);
      await open(bookerList('khata_entries', 'me'), [
        _Doc('p', {'customer': 'Star', 'type': 'payment', 'amount': 300, 'date': Timestamp.fromDate(DateTime(2027, 1, 2))}),
      ]);
      await open(bookerList('customer_recoveries', 'me'), const []);
      final book = await loadShopKhata('me', 'Star');
      expect(book.shop('Star')!.balance, 1200);
      expect(book.shop('City'), isNull);
    });

    test('home figures: booked since the first day, one being saved too; the last five in a quiet month', () {
      final from = DateTime(2026, 12, 20);
      final all = [
        for (var i = 0; i < 8; i++) invoice('old$i', 'Star', 1, '', at: DateTime(2026, 10, 1 + i)),
        for (var i = 0; i < 4; i++) invoice('new$i', 'Star', 1, '', at: DateTime(2026, 12, 20 + i)),
      ];
      expect([for (final d in recentInvoices(all, from)) d.id], ['new3', 'new2', 'new1', 'new0', 'old7']);
      final busy = [...all, invoice('saving', 'Star', 1, '', saving: true)];
      expect([for (final d in recentInvoices(busy, from)) d.id], ['saving', 'new3', 'new2', 'new1', 'new0']);
    });
  });

  group('the company\'s invoices', () {
    SharedDoc inv(String id, String booker, num total, DateTime day) => _Doc(id, {
          'userId': booker, 'customer': 'Shop', 'total': total, 'grandTotal': total,
          'salesDate': '${'${day.day}'.padLeft(2, '0')}-${'${day.month}'.padLeft(2, '0')}-${day.year}',
          'salesDateTs': Timestamp.fromDate(day),
        });
    StreamController<SharedList> list(String name) => opened.lastWhere((o) => o.$1 == name).$2;

    test('every booker\'s khata comes from one shared list, worked out once per change', () async {
      final a = loadCompanyKhata(), b = loadCompanyKhata();
      await settle();
      expect(opened.where((o) => o.$1 == 'invoices').length, 1);
      final one = inv('1', 'ali', 500, DateTime(2026, 12, 5));
      list('invoices').add(SharedList([one, inv('2', 'umar', 300, DateTime(2026, 12, 6))], checked: true));
      for (final o in opened.where((o) => o.$1 != 'invoices')) {
        o.$2.add(const SharedList([], checked: true));
      }
      final books = await a;
      expect((books['ali']!.totalDue, books['umar']!.totalDue), (500, 300));
      expect(identical(books, await b), isTrue);
      list('invoices').add(SharedList([one], checked: true));
      await settle();
      expect((await loadCompanyKhata()).keys, ['ali']);
    });

    test('saved figures only when the whole list was saved here before, and never an empty one', () async {
      expect(await savedCompanyKhata(), isNull); // never read in full on this device
      expect(opened, isEmpty);
      for (final n in [invoicesList, khataEntriesList, officeRecoveriesList]) {
        final k = n.argument! as ListKey;
        store['whole_list:${k.company}:${k.uid}:${k.name}:${k.booker}:${k.username}'] = true;
      }
      final saved = savedCompanyKhata();
      await settle();
      for (final o in opened) {
        o.$2.add(SharedList(o.$1 == 'invoices' ? [inv('1', 'ali', 500, DateTime(2026, 12, 5))] : const [], checked: false));
      }
      expect((await saved)!['ali']!.totalDue, 500);
      expect(docsNow(invoicesList), isNull); // still waiting for the server
      list('invoices').add(const SharedList([], checked: false)); // the browser lost its copy
      await settle();
      expect(await savedCompanyKhata(), isNull);
    });

    test('remembered as saved in full only once the server confirmed it', () async {
      final a = sharedDocs(invoicesList);
      await settle();
      list('invoices').add(const SharedList([], checked: false));
      await settle();
      expect(store, isEmpty);
      list('invoices').add(const SharedList([], checked: true));
      await a;
      expect(store.length, 1);
    });

    test('a report\'s dates come from the open list, oldest first, without the end day', () async {
      final a = sharedDocs(invoicesList);
      await settle();
      list('invoices').add(SharedList([
        inv('late', 'ali', 1, DateTime(2026, 12, 20)),
        inv('first', 'ali', 1, DateTime(2026, 12)),
        inv('next month', 'ali', 1, DateTime(2027)),
        inv('before', 'ali', 1, DateTime(2026, 11, 30)),
      ], checked: true));
      await a;
      expect([for (final d in await companyInvoicesBetween(DateTime(2026, 12), DateTime(2027))) d.id], ['first', 'late']);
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
