// Ask depotOS AI: the question is matched to the right report, and the figures are right.
import 'dart:async';
import 'dart:io';

import 'package:an_agency/features/dashboard/data/dashboard_data.dart';
import 'package:an_agency/features/ask_ai/data/ask_data.dart';
import 'package:an_agency/features/ask_ai/screens/ask_live.dart';
import 'package:an_agency/features/ask_ai/screens/ask_screen.dart';
import 'package:an_agency/features/ask_ai/data/ask_words.dart';
import 'package:an_agency/features/ask_ai/data/sample_business.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final now = DateTime(2026, 12, 31, 15); // a Thursday; November has no 31st
  Map item(String name, int qty, int tp, [int back = 0]) => {'Product Name': name, 'QTY': '$qty', 'TP': '$tp', 'returnQty': back};
  final b = AskBusiness(
    now: now,
    invoices: [
      DashInvoice(id: '1', date: DateTime(2026, 12, 31), amount: 1000, customer: 'A', userId: 'u1', area: 'North', items: [item('Tea', 12, 100, 2)]),
      DashInvoice(id: '2', date: DateTime(2026, 12, 28), amount: 3000, customer: 'B', userId: 'u2', area: 'South', items: [item('Soap', 30, 100)]),
      DashInvoice(id: '3', date: DateTime(2026, 12, 27), amount: 500, customer: 'A', userId: 'u1', area: 'North'),
      DashInvoice(id: '4', date: DateTime(2026, 11, 30), amount: 9000, customer: 'C', userId: 'u1', area: 'North'),
    ],
    entries: [
      DashEntry(date: DateTime(2026, 12, 30), amount: 1000, customer: 'B', userId: 'u2'),
      DashEntry(date: DateTime(2026, 12, 30), amount: 200, customer: 'A', userId: 'u1', payment: false), // udhaar, not a payment
    ],
    shops: const [AskShop('A'), AskShop('B'), AskShop('C'), AskShop('New')],
    products: const ['Tea', 'Soap', 'Salt'],
    bookers: const {'u1': 'Ali', 'u2': 'Sara', 'u3': 'Idle'},
  );
  AskAnswer ask(String q) => answer(understandWords(q)!, b);

  test('questions reach the right report', () {
    void check(String q, AskTopic topic, {AskPeriod? period, int? days, bool? slowest}) {
      final r = understandWords(q);
      expect(r?.topic, topic, reason: q);
      if (period != null) expect(r!.period, period, reason: q);
      if (days != null) expect(r!.days, days, reason: q);
      if (slowest != null) expect(r!.slowest, slowest, reason: q);
    }

    check('How are sales this month?', AskTopic.sales, period: AskPeriod.thisMonth);
    check('aaj ki sale kitni hai', AskTopic.sales, period: AskPeriod.today);
    check('kal kitni sale hui', AskTopic.sales, period: AskPeriod.yesterday);
    check('pichle hafte ki sale', AskTopic.sales, period: AskPeriod.lastWeek);
    check('Sales last month', AskTopic.sales, period: AskPeriod.lastMonth);
    check('Which shops owe the most?', AskTopic.dues);
    check('sab se zyada udhaar kis ka hai', AskTopic.dues);
    check('Which shops stopped ordering?', AskTopic.stopped, days: 30);
    check("Which shops haven’t ordered in 2 weeks", AskTopic.stopped, days: 14);
    check('Which shops have not ordered for 60 days?', AskTopic.stopped, days: 60);
    check('kis dukan ne 15 din se order nahi kiya', AskTopic.stopped, days: 15);
    check('best selling products', AskTopic.products, slowest: false);
    check('Which products are slowest?', AskTopic.products, slowest: true);
    check('How is each booker doing this week?', AskTopic.bookers, period: AskPeriod.thisWeek);
    for (final e in askExamples) {
      expect(understandWords(e), isNotNull, reason: e);
    }
  });

  test('a question there is no report for is not answered with another one', () {
    for (final q in ['hello', 'sales last year', 'sales in October', 'sales in the last 7 days', 'which shops have the highest sales', 'delete all invoices of 2025']) {
      expect(understandWords(q), isNull, reason: q);
    }
  });

  test('every follow-up question is understood', () {
    for (final t in AskTopic.values.where((t) => t != AskTopic.advice)) {
      for (final p in AskPeriod.values) {
        for (final q in answer(AskQuery(t, period: p), b).next) {
          expect(understandWords(q), isNotNull, reason: q);
        }
      }
    }
  });

  test('days counted, across month and year ends', () {
    String days(AskPeriod p, [DateTime? at]) {
      final (a, c) = spansOf(p, at ?? now);
      return '${a.label} / ${c.label}';
    }

    expect(days(AskPeriod.thisWeek), '28 Dec – 31 Dec / 21 Dec – 24 Dec');
    expect(days(AskPeriod.lastWeek), '21 Dec – 27 Dec / 14 Dec – 20 Dec');
    expect(days(AskPeriod.thisMonth), '1 Dec – 31 Dec / 1 Nov – 30 Nov');
    expect(days(AskPeriod.lastMonth), '1 Nov – 30 Nov / 1 Oct – 31 Oct');
    expect(days(AskPeriod.lastMonth, DateTime(2027, 1, 1)), '1 Dec – 31 Dec / 1 Nov – 30 Nov');
    expect(days(AskPeriod.today, DateTime(2027, 1, 1)), '1 Jan / 31 Dec');
  });

  test('sales', () {
    final a = ask('sales this month');
    expect(a.headline, 'Rs 4,500 sold this month');
    expect(a.detail, '3 invoices, Rs 1,000 recovered. 50% less than 1 Nov – 30 Nov (Rs 9,000).');
    expect(a.rows.map((r) => '${r.title} ${r.value}'), ['South Rs 3,000', 'North Rs 1,500']);
    expect(ask('sales yesterday').headline, 'No sales yesterday');
  });

  test('what shops owe matches the dashboard', () {
    final s = DashboardStats.compute(now: now, invoices: b.invoices, entries: b.entries, bookerNames: b.bookers);
    final a = ask('who owes the most');
    expect(s.outstanding, 9000 + 2000 + 1700);
    expect(a.headline, 'Rs 12,700 owed by 3 shops');
    expect(a.detail, 'Rs 9,000 of it is more than 30 days old.');
    expect(a.rows.first.title, 'C');
  });

  test('shops that stopped ordering', () {
    final a = ask('which shops stopped ordering');
    expect(a.headline, '1 shop with no order for 30 days or more');
    expect(a.detail, '1 more shop never ordered.');
    expect(a.rows.single.title, 'C');
    expect(a.rows.single.value, '31 days ago');
  });

  test('products, less returns', () {
    final best = ask('best products');
    expect(best.rows.map((r) => '${r.title} ${r.value} ${r.sub}'), ['Soap Rs 3,000 30 units sold', 'Tea Rs 1,000 10 units sold']);
    expect(best.detail, '1 product did not sell at all.');
    expect(ask('slowest products').rows.first.title, 'Salt');
  });

  test('bookers', () {
    final a = ask('bookers this week');
    expect(a.headline, 'Sara sold the most this week');
    expect(a.detail, '2 of 3 bookers made invoices.');
    expect(a.rows.map((r) => '${r.title} ${r.value}'), ['Sara Rs 3,000', 'Ali Rs 1,000', 'Idle Rs 0']);
  });

  test('the made-up business has something to show for every question', () {
    final demo = sampleBusiness(now);
    for (final q in askExamples) {
      expect(answer(understandWords(q)!, demo).rows, isNotEmpty, reason: q);
    }
  });

  test('a question about one area, booker, shop or product is not given the company figure', () {
    final d = sampleBusiness(now);
    for (final q in ['sales in Canal Road', 'sales canal this month', 'how much does Rose Mart owe', 'sales of Black Tea 450g', 'Booker Three sales']) {
      expect(namesOne(q, d), isTrue, reason: q);
    }
    for (final q in [...askExamples, 'aaj ki sale kitni hai', 'kis dukan ne 15 din se order nahi kiya']) {
      expect(namesOne(q, d), isFalse, reason: q);
    }
  });

  test('two shops with one name are told apart by area; the same shop saved twice counts once', () {
    final a = answer(
        const AskQuery(AskTopic.stopped),
        AskBusiness(
          now: now,
          invoices: [
            DashInvoice(id: '1', date: DateTime(2026, 12, 30), amount: 10, customer: 'Madina ', userId: 'u', area: 'North'),
            DashInvoice(id: '2', date: DateTime(2026, 10, 1), amount: 20, customer: 'MADINA', userId: 'u', area: 'south'),
            DashInvoice(id: '3', date: DateTime(2026, 10, 1), amount: 5, customer: 'Noor', userId: 'u'),
          ],
          entries: const [],
          shops: const [
            AskShop('Madina', area: 'North'),
            AskShop('Madina', area: 'South'),
            AskShop('Noor', area: 'East'),
            AskShop('Noor', area: 'East'),
          ],
          products: const [],
          bookers: const {},
        ));
    expect(a.rows.map((r) => '${r.title} ${r.sub}'), ['Madina South · bought Rs 20 before', 'Noor East · bought Rs 5 before']);
  });

  test('the company records become what the answers count from', () {
    final live = businessFrom(
      BusinessRecords(invoices: b.invoices, entries: b.entries, bookerNames: b.bookers, customers: const [
        {'name': ' C ', 'area': 'North'},
        {'name': null},
      ]),
      productsOnSale(const [
        {'productName': 'Tea '},
        {'productName': 'Salt', 'active': true},
        {'productName': 'Old', 'active': false},
        {'productName': ''},
      ]),
      now,
    );
    expect(live.products, ['Tea', 'Salt']);
    expect(answer(const AskQuery(AskTopic.stopped), live).rows.single.title, 'C');
    expect(answer(const AskQuery(AskTopic.dues), live).headline, ask('who owes the most').headline);
  });

  test('the live app never includes the made-up data', () {
    final users = Directory('lib').listSync(recursive: true).whereType<File>().where((f) =>
        !f.path.endsWith('ask_demo.dart') &&
        f.path.endsWith('.dart') &&
        RegExp(r'''import .*(sample_business|ask_demo)''').hasMatch(f.readAsStringSync()));
    expect(users.map((f) => f.path), isEmpty);
  });

  testWidgets('without the khata module, nothing about money owed is offered or answered', (t) async {
    await t.pumpWidget(MaterialApp(
        home: AskScreen(
            business: () => b,
            understand: (q) async => understandWords(q),
            title: 'Ask depotOS',
            topics: {...AskTopic.values}..remove(AskTopic.dues))));
    expect(find.text('Which shops owe the most?'), findsNothing);
    await t.enterText(find.byType(TextField), 'who owes the most');
    await t.testTextInput.receiveAction(TextInputAction.send);
    await t.pumpAndSettle();
    expect(find.text("I can't answer that yet"), findsOneWidget);
    expect(find.text('Which shops owe the most?'), findsNothing);
  });

  testWidgets('asking on a phone: waiting, answer, unknown question, failure', (t) async {
    t.view.physicalSize = const Size(360, 640);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    var reply = Completer<AskQuery?>();
    await t.pumpWidget(MaterialApp(home: AskScreen(business: () => b, understand: (_) => reply.future, notice: 'Demo')));
    expect(find.text('Demo'), findsOneWidget);

    // The page's own suggestions wait for nobody.
    await t.tap(find.text('How are sales this month?'));
    await t.pumpAndSettle();
    expect(find.textContaining('sold this month'), findsOneWidget);

    await t.enterText(find.byType(TextField), 'kis kis ne paise dene hain');
    await t.testTextInput.receiveAction(TextInputAction.send);
    await t.pump();
    expect(find.byType(CircularProgressIndicator), findsOneWidget);
    reply.complete(const AskQuery(AskTopic.dues));
    await t.pumpAndSettle();
    expect(find.text('Rs 12,700 owed by 3 shops'), findsOneWidget);

    reply = Completer()..complete(null);
    await t.enterText(find.byType(TextField), 'hello');
    await t.testTextInput.receiveAction(TextInputAction.send);
    await t.pumpAndSettle();
    expect(find.text("I can't answer that yet"), findsOneWidget);

    reply = Completer()..completeError(StateError('no signal'));
    reply.future.ignore();
    await t.enterText(find.byType(TextField), 'sales');
    await t.tap(find.byTooltip('Ask'));
    await t.pumpAndSettle();
    expect(find.text("Couldn't get an answer"), findsOneWidget);
    expect(find.textContaining('no signal'), findsNothing);
    expect(t.takeException(), isNull);
  });
}
