// Opening balances: the khata starts from them, nothing is counted twice, and the Excel sheet.
import 'package:an_agency/features/dashboard/data/dashboard_data.dart';
import 'package:an_agency/features/inventory/data/stock_upload_data.dart' show readSheetCells;
import 'package:an_agency/features/khata/data/khata_data.dart';
import 'package:an_agency/features/receivables/data/opening_data.dart';
import 'package:an_agency/features/receivables/screens/opening_screen.dart';
import 'package:an_agency/features/receivables/data/receivables_data.dart';
import 'package:an_agency/core/export/excel_export.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

DateTime _on(int month, int day) => DateTime(2026, month, day);
KhataLine _inv(DateTime d, double a) => KhataLine(id: 'i$d$a', kind: KhataKind.invoice, date: d, createdAt: d, amount: a, title: 'Invoice', note: 'Saddar');
KhataLine _pay(DateTime d, double a) => KhataLine(id: 'p$d$a', kind: KhataKind.payment, date: d, createdAt: d, amount: a, title: 'pay');
KhataLine _open(DateTime d, double a, {DateTime? saved, String id = 'o'}) => openingLine(id: id, amount: a, date: d, createdAt: saved ?? DateTime(2026, 12, 31, 18));

ShopKhata _shop(String name, List<KhataLine> lines) {
  lines.sort((a, b) {
    final c = compareKhataDays(a, b);
    return c != 0 ? c : a.createdAt.compareTo(b.createdAt);
  });
  startFromOpening(lines);
  var bal = 0.0;
  for (final l in lines) {
    bal += l.signed;
    l.balanceAfter = bal;
  }
  settleOldestFirst(lines);
  return ShopKhata(name, lines);
}

OpeningShop _os(String shop, String booker, {String area = '', bool listed = true, List<KhataLine>? lines}) => OpeningShop(
    uid: booker.toLowerCase(), booker: booker, shop: shop, area: area, listed: listed, khata: lines == null ? null : _shop(shop, lines));

void main() {
  group('khata', () {
    test('starts from the opening balance: older lines are kept but not counted, that day counts on top', () {
      final s = _shop('A', [_inv(_on(9, 1), 70000), _pay(_on(9, 5), 100), _open(_on(12, 1), 5000), _inv(_on(12, 1), 1000), _pay(_on(12, 10), 5500)]);
      expect(s.balance, 500);
      expect(s.covered, hasLength(2));
      expect(s.counted.first.opening, isTrue); // before the same day's invoice
      expect(s.counted.first.isClosed, isTrue); // paid off first, as the oldest
      expect(s.counted[1].due, 500);
      expect(s.openInvoices, 1);
      expect(s.closedInvoices, 0);
    });

    test('zero clears the past, and money in advance pays the next invoices', () {
      expect(_shop('A', [_inv(_on(9, 1), 700), _open(_on(12, 1), 0)]).balance, 0);
      final s = _shop('A', [_inv(_on(9, 1), 700), _open(_on(12, 1), -300), _inv(_on(12, 5), 1000)]);
      expect(s.balance, 700);
      expect(s.lines.last.due, 700);
    });

    test('saved twice: only the newest counts', () {
      final s = _shop('A', [_open(_on(12, 1), 500, saved: _on(12, 1), id: 'a'), _open(_on(11, 1), 800, saved: _on(12, 2), id: 'b')]);
      expect(s.balance, 800);
    });

    test('without an opening balance nothing changes', () {
      final s = _shop('A', [_inv(_on(9, 1), 700), _pay(_on(9, 5), 100)]);
      expect(s.balance, 600);
      expect(s.covered, isEmpty);
    });
  });

  test('receivables and the dashboard both start from it, and it is no recovery', () {
    final today = _on(12, 31);
    final rows = receivablesFrom({'u': KhataBook([_shop('A', [_inv(_on(6, 1), 9000), _open(_on(11, 1), 5000), _inv(_on(12, 20), 1000)])])}, {'u': 'Ali'}, today);
    expect(rows.single.total, 6000);
    expect(rows.single.ageing.d31to60, 5000);
    expect(rows.single.lastPayment, isNull);

    DashInvoice inv(DateTime d, double a) => DashInvoice(id: '$d', date: d, amount: a, customer: 'A', userId: 'u');
    DashboardStats stats(double opening) => DashboardStats.compute(now: today, invoices: [
          inv(_on(6, 1), 9000),
          inv(_on(12, 20), 1000),
        ], entries: [
          DashEntry(date: _on(11, 1), amount: opening, customer: 'A', userId: 'u', payment: false, opening: true),
        ], bookerNames: const {'u': 'Ali'});
    final s = stats(5000);
    expect(s.outstanding, 6000);
    expect(s.overdueAmount, 5000);
    expect(s.overdueInvoices, 0);
    expect(s.openInvoices, 1);
    expect(s.monthRecovered, 0);
    expect(s.topDues.single.oldestOpenDays, 60);
    expect(stats(-400).outstanding, 600);
  });

  test('what the shop will owe: that day and later on top of the new amount', () {
    final s = _os('A', 'Ali', lines: [_inv(_on(9, 1), 700), _open(_on(10, 1), 50), _inv(_on(12, 1), 1000), _pay(_on(12, 5), 200)]);
    expect(s.now, 850);
    expect(s.owesWith(5000, _on(12, 1)), 5800);
    expect(s.owesWith(5000, _on(12, 2)), 4800);
    expect(openingDatesTouched([OpeningTarget(s, 1)], _on(12, 2)), {_on(12, 2), _on(10, 1)});
  });

  group('Excel', () {
    test('finds the headings and reads amounts as accounts write them', () {
      final s = parseOpeningSheet([
        ['Opening balances', null],
        ['31 Dec 2026'],
        ['Sr No', 'Party Name', 'Salesman', 'Balance Date', 'Closing Balance (Rs)'],
        [1, 'Star Mart', 'Ali', '1-12-2026', '1,200'],
        [2, 'Rose Mart', 'Ali', null, '(300)'],
        [3, 'City Mart', 'Ali', null, 'Rs. 450/-'],
        [4, 'Moon Mart', 'Ali', null, '500 Cr'],
        [5, 'Zero Mart', 'Ali', null, 0],
        [6, 'Blank Mart', 'Ali', null, null],
        [7, 'Bad Mart', 'Ali', null, 'ask him'],
        [null, 'Total', null, null, 99999],
      ]);
      expect({for (final r in s.rows) r.shop: r.amount}, {'Star Mart': 1200, 'Rose Mart': -300, 'City Mart': 450, 'Moon Mart': -500, 'Zero Mart': 0});
      expect(s.rows.first.booker, 'Ali');
      expect(s.blanks.single.shop, 'Blank Mart');
      expect(s.problems.single, contains('ask him'));
      expect(() => parseOpeningSheet([['Name', 'Phone'], ['A', 1]]), throwsA(isA<Exception>()));
    });

    test('the demo Excel has made-up shops only, and uploading it as it is adds nothing', () {
      final bytes = buildXlsx(title: 'Opening balances', subtitle: 'Example rows', sheets: openingDemoSheets());
      final cells = readSheetCells(bytes, 'demo.xlsx');
      final sheet = parseOpeningSheet(cells);
      expect(sheet.rows, isEmpty);
      expect(sheet.blanks, isEmpty);
      expect(sheet.problems, isEmpty);
      expect(sheet.examples, 4);

      // Typed over the examples: every column is read.
      final h = cells.indexWhere((r) => r.first == 'Shop');
      final mine = parseOpeningSheet([
        ...cells.take(h + 1),
        ['Noor  Store', 'Ahmed', 'Saddar', 1500, 3001234567, 'Shop 1', 4210112345671, 'whole seller'],
      ]).rows.single;
      expect((mine.shop, mine.booker, mine.area, mine.amount), ('Noor Store', 'Ahmed', 'Saddar', 1500.0));
      expect((mine.details.contact, mine.details.address, mine.details.cnic, mine.details.type), ('03001234567', 'Shop 1', '4210112345671', 'Wholesaler'));
    });

    test('a new company: shops that are not in the app are added to their bookers, only when asked', () {
      const ali = OpeningBooker('a', 'Ali Raza', email: 'ali@x.pk'), hamza = OpeningBooker('h', 'Hamza');
      OpeningRow r(int line, String shop, {String booker = '', String area = '', double amount = 10}) =>
          OpeningRow(line: line, shop: shop, booker: booker, area: area, amount: amount);
      final sheet = OpeningSheet([
        r(2, 'Star Mart', booker: 'ali  raza', area: 'SADDAR', amount: 500),
        r(3, 'star mart', booker: 'ali@x.pk', area: 'Saddar', amount: 20), // the same shop again
        r(4, 'Star Mart', booker: 'Hamza', amount: 70), // another booker's: another shop
        r(5, 'Noor Store', amount: -30),
        r(6, 'Moon Mart', booker: 'Naeem'),
        r(7, 'Star Mart', booker: 'Hamza', area: 'Clifton'),
      ], const [], blanks: [r(8, 'Empty Mart', booker: 'Hamza', amount: 0)]);

      final off = planOpening(sheet, const [], bookers: const [ali, hamza]);
      expect(off.adding, isEmpty);
      expect(off.targets, isEmpty);
      expect(off.problems, isEmpty);
      expect(off.unknown, hasLength(7));
      expect(off.noBooker, 1);

      final on = planOpening(sheet, const [], addNew: true, bookers: const [ali, hamza], areas: const ['Saddar']);
      expect(on.adding.map((t) => (t.shop.shop, t.shop.uid, t.shop.area, t.amount)),
          [('Star Mart', 'a', 'Saddar', 520.0), ('Star Mart', 'h', '', 70.0), ('Empty Mart', 'h', '', 0.0)]);
      expect(on.problems, hasLength(3)); // no booker, unknown booker, one name in two areas
      final all = planOpening(sheet, const [], addNew: true, bookers: const [ali, hamza], forNoBooker: hamza);
      expect(all.adding.map((t) => (t.shop.shop, t.shop.uid)), contains(('Noor Store', 'h')));

      // Uploaded again once they are in the app: nothing is added twice.
      final again = planOpening(sheet, [for (final t in on.adding) OpeningShop(uid: t.shop.uid, booker: t.shop.booker == 'Ali Raza' ? 'Ali Raza' : 'Hamza', shop: t.shop.shop, area: t.shop.area)],
          addNew: true, bookers: const [ali, hamza]);
      expect(again.adding, isEmpty);
      expect(again.blank, 1);

      expect(newShopRecord(on.adding.first.shop, 'C1'), containsPair('salesmanUid', 'a'));
      expect(newShopRecord(on.adding.first.shop, 'C1'), containsPair('priceTier', 'b2r'));
    });

    test('a new name that is one letter off a shop in the app is pointed out', () {
      final n = SimilarNames()..add('Star Mart')..add('Shop No 1')..add('Ali');
      for (final s in ['Star Marts', 'Stra Mart', 'Sta Mart', 'Stor Mart', 'STAR-MART']) {
        expect(n.find(s), 'Star Mart', reason: s);
      }
      for (final s in ['Moon Mart', 'Shop No 2', 'Alia', 'Star General Mart']) {
        expect(n.find(s), isNull, reason: s);
      }
      final plan = planOpening(const OpeningSheet([OpeningRow(line: 2, shop: 'Star Marts', booker: 'Ali', amount: 5)], []), [_os('Star Mart', 'Ali')],
          addNew: true, bookers: const [OpeningBooker('ali', 'Ali')]);
      expect(plan.lookLike[plan.adding.single], 'Star Mart');
    });

    test('matches by shop, booker and area; never guesses', () {
      final shops = [
        _os('Star Mart', 'Naeem', area: 'Saddar'),
        _os('Star Mart', 'Rizwan', listed: false, lines: [_inv(_on(9, 1), 700)]), // handed over to Naeem
        _os('Noor Store', 'Ali', area: 'Saddar'),
        _os('Noor Store', 'Hamza', area: 'Clifton'),
        _os('Other', 'Ali', lines: [_inv(_on(9, 1), 50)]),
      ];
      OpeningRow r(String shop, {String booker = '', String area = '', double amount = 10}) =>
          OpeningRow(line: 2, shop: shop, booker: booker, area: area, amount: amount);
      final plan = planOpening(
          OpeningSheet([
            r(' star  MART '), r('Star Mart', amount: 5), // two bills of one shop
            r('Noor Store', area: 'clifton'),
            r('Noor Store'), r('Nobody'), r('Noor Store', booker: 'Bilal'),
          ], const []),
          shops);
      expect(plan.targets.map((t) => (t.shop.shop, t.shop.booker, t.amount, t.rows)), [('Star Mart', 'Naeem', 15.0, 2), ('Noor Store', 'Hamza', 10.0, 1)]);
      expect(plan.problems, hasLength(2));
      expect(plan.unknown, hasLength(1));
      expect(plan.missing.map((s) => s.booker), ['Rizwan', 'Ali']);
      expect(plan.alsoWith(plan.targets.first.shop).single.booker, 'Rizwan');
    });
  });

  test('shops come from the shop list and from old khatas, with their booker by id or by name', () {
    final list = openingShops({
      'u1': KhataBook([_shop('Star Mart', [_inv(_on(9, 1), 700)])]),
      'u2': KhataBook([_shop('Star Mart', [_inv(_on(9, 1), 50)])]),
    }, {'u1': 'Ali', 'u2': 'Hamza'}, [
      {'name': 'Star Mart', 'salesman': 'ali', 'area': 'Saddar'},
      {'name': 'New Mart', 'salesmanUid': 'u2'},
      {'name': 'No booker'},
    ]);
    expect(list.map((s) => (s.shop, s.uid, s.listed, s.now)), [('New Mart', 'u2', true, 0.0), ('Star Mart', 'u1', true, 700.0), ('Star Mart', 'u2', false, 50.0)]);
  });

  for (final size in const [Size(390, 760), Size(1280, 800)]) {
    testWidgets('screens fit at ${size.width.round()} wide', (tester) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final shops = [
        _os('Star Mart and General Store', 'Ali Raza', area: 'North Market', lines: [_inv(_on(9, 1), 70000), _open(_on(12, 1), 5000)]),
        _os('Rose Mart', 'Hamza', lines: [_inv(_on(12, 1), 900)]),
      ];
      const bookers = [OpeningBooker('ali raza', 'Ali Raza'), OpeningBooker('hamza', 'Hamza')];
      await tester.pumpWidget(MaterialApp(home: OpeningBalancesScreen(load: () async => OpeningData(shops, bookers: bookers))));
      await tester.pumpAndSettle();
      expect(find.text('1 shop · Rs 5,000'), findsOneWidget);
      await tester.scrollUntilVisible(find.text('Rose Mart'), 150, scrollable: find.byType(Scrollable).first);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Rose Mart'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField).at(1), '2500');
      await tester.pump();
      expect(find.text('After saving, the shop owes Rs 2,500'), findsOneWidget);
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();

      // One shop by hand: a name already there is pointed out.
      await tester.scrollUntilVisible(find.text('Add shop'), -150, scrollable: find.byType(Scrollable).first);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Add shop'));
      await tester.pumpAndSettle();
      final boxes = find.descendant(of: find.byType(AlertDialog), matching: find.byType(TextField));
      await tester.enterText(boxes.at(0), 'Rose Marts');
      await tester.tap(find.text('Booker'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Hamza').last);
      await tester.pumpAndSettle();
      await tester.enterText(boxes.at(2), '900');
      await tester.tap(find.widgetWithText(FilledButton, 'Add shop'));
      await tester.pumpAndSettle();
      expect(find.textContaining('looks like "Rose Mart"'), findsOneWidget);
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();

      const sheet = OpeningSheet([OpeningRow(line: 2, shop: 'Star Mart and General Store', amount: 8000)], ['Row 3 · X: "ask" is not an amount']);
      await tester.pumpWidget(MaterialApp(home: OpeningUploadScreen(data: OpeningData(shops, bookers: bookers), sheet: ('dues.xlsx', sheet))));
      await tester.pumpAndSettle();
      expect(find.text('They owe Rs 5,000 in the app now, and Rs 8,000 after saving.'), findsOneWidget);
      expect(find.text('Save 1 opening balance'), findsOneWidget);
      await tester.ensureVisible(find.byType(Switch));
      await tester.pumpAndSettle();
      await tester.tap(find.byType(Switch));
      await tester.pumpAndSettle();
      expect(find.text('Save 2 opening balances'), findsOneWidget);

      // A new company: nothing in the app yet.
      const first = OpeningSheet([
        OpeningRow(line: 2, shop: 'Noor Store', booker: 'Hamza', amount: 8000),
        OpeningRow(line: 3, shop: 'Moon Mart', amount: 500),
      ], [], examples: 4);
      await tester.pumpWidget(MaterialApp(
          home: OpeningUploadScreen(key: UniqueKey(), data: const OpeningData([], bookers: bookers), sheet: ('new.xlsx', first))));
      await tester.pumpAndSettle();
      expect(find.text('2 shops not in the app yet'), findsOneWidget);
      expect(find.text('Save 0 opening balances'), findsOneWidget);
      await tester.ensureVisible(find.byType(Switch));
      await tester.pumpAndSettle();
      await tester.tap(find.byType(Switch));
      await tester.pumpAndSettle();
      expect(find.text('Add 1 new shop and save'), findsOneWidget);
      await tester.ensureVisible(find.text('Booker for the 1 with no booker written'));
      await tester.tap(find.text('Booker for the 1 with no booker written'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Ali Raza').last);
      await tester.pumpAndSettle();
      expect(find.text('Add 2 new shops and save'), findsOneWidget);
      expect(find.text('2 will be added. They owe Rs 8,500 in all.'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }
}
