// Opening balances: the khata starts from them, nothing is counted twice, and the Excel sheet.
import 'package:an_agency/Admin/dashboard_data.dart';
import 'package:an_agency/inventory/stock_upload_data.dart' show readSheetCells;
import 'package:an_agency/khata.dart';
import 'package:an_agency/receivables/opening_data.dart';
import 'package:an_agency/receivables/opening_screen.dart';
import 'package:an_agency/receivables/receivables_data.dart';
import 'package:an_agency/ui/excel_export.dart';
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
      expect(s.blank, 1);
      expect(s.problems.single, contains('ask him'));
      expect(() => parseOpeningSheet([['Name', 'Phone'], ['A', 1]]), throwsA(isA<Exception>()));
    });

    test('the filled template comes back to the same shops', () {
      final shops = [_os('Star Mart', 'Ali', area: 'Saddar', lines: [_inv(_on(12, 1), 900)]), _os('Star Mart', 'Hamza', area: 'Clifton')];
      final t = openingTemplateSheet(shops);
      final filled = [t.headers, for (final r in t.rows) [...r.take(4), 777]];
      final plan = planOpening(parseOpeningSheet(filled.cast<List<Object?>>()), shops);
      expect(plan.problems, isEmpty);
      expect(plan.targets.map((x) => (x.shop.booker, x.amount)), [('Ali', 777.0), ('Hamza', 777.0)]);
    });

    test('a real .xlsx file from the template is read back', () {
      final bytes = buildXlsx(title: 'Opening balances', subtitle: 'Fill in', sheets: [
        openingTemplateSheet([_os('Star Mart', 'Ali', lines: [_inv(_on(9, 1), 700), _open(_on(12, 1), 1250)]), _os('Rose Mart', 'Ali')]),
      ]);
      final sheet = parseOpeningSheet(readSheetCells(bytes, 'dues.xlsx'));
      expect(sheet.rows.map((r) => (r.shop, r.booker, r.amount)), [('Star Mart', 'Ali', 1250.0)]);
      expect(sheet.blank, 1);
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
          ], const [], 0),
          shops);
      expect(plan.targets.map((t) => (t.shop.shop, t.shop.booker, t.amount, t.rows)), [('Star Mart', 'Naeem', 15.0, 2), ('Noor Store', 'Hamza', 10.0, 1)]);
      expect(plan.problems, hasLength(3));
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
      await tester.pumpWidget(MaterialApp(home: OpeningBalancesScreen(load: () async => shops)));
      await tester.pumpAndSettle();
      expect(find.text('1 shop · Rs 5,000'), findsOneWidget);
      await tester.tap(find.text('Rose Mart'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField).at(1), '2500');
      await tester.pump();
      expect(find.text('After saving, the shop owes Rs 2,500'), findsOneWidget);
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();

      const sheet = OpeningSheet([OpeningRow(line: 2, shop: 'Star Mart and General Store', amount: 8000)], ['Row 3 · X: not in your shops'], 1);
      await tester.pumpWidget(MaterialApp(home: OpeningUploadScreen(shops: shops, sheet: ('dues.xlsx', sheet))));
      await tester.pumpAndSettle();
      expect(find.text('They owe Rs 5,000 in the app now, and Rs 8,000 after saving.'), findsOneWidget);
      expect(find.text('Save 1 opening balance'), findsOneWidget);
      await tester.ensureVisible(find.byType(Switch));
      await tester.pumpAndSettle();
      await tester.tap(find.byType(Switch));
      await tester.pumpAndSettle();
      expect(find.text('Save 2 opening balances'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }
}
