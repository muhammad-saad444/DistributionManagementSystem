// Business suggestions: what is sent (figures, never names), and what is shown.
import 'dart:convert';

import 'package:an_agency/Admin/dashboard_data.dart';
import 'package:an_agency/account/account.dart';
import 'package:an_agency/ai/ask_advice.dart';
import 'package:an_agency/ai/ask_claude.dart';
import 'package:an_agency/ai/ask_data.dart';
import 'package:an_agency/ai/ask_live.dart';
import 'package:an_agency/ai/ask_screen.dart';
import 'package:an_agency/ai/ask_words.dart';
import 'package:an_agency/ai/sample_business.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:intl/intl.dart';

void main() {
  final now = DateTime(2026, 12, 31, 15);
  final sample = sampleBusiness(now);
  AskBusiness business({List<DashInvoice> more = const [], List<DashEntry>? entries}) => AskBusiness(
      now: now, invoices: [...sample.invoices, ...more], entries: entries ?? sample.entries, shops: sample.shops, products: sample.products, bookers: sample.bookers);
  DashInvoice invoice(String shop, double amount, {int daysAgo = 3}) =>
      DashInvoice(id: shop, date: DateTime(2026, 12, 31 - daysAgo), amount: amount, customer: shop, userId: 'b1', area: 'Old City');

  test('which questions ask for suggestions', () {
    for (final q in ['How can I grow my business?', 'business kaise barhaun', 'mujhe koi mashwara do', 'give me suggestions', 'sale ko behtar kaise karun, tips do', askForAdvice]) {
      expect(understandWords(q)?.topic, AskTopic.advice, reason: q);
    }
    for (final q in ['How are sales this month?', 'is mahine sale barhi?', 'did sales grow this month?', ...askExamples]) {
      expect(understandWords(q)?.topic, isNot(AskTopic.advice), reason: q);
    }
  });

  test('no name leaves the app, and it stays small enough to send', () {
    final f = adviceFacts(business())!;
    final sent = jsonEncode(f.facts);
    for (final name in [...sample.shops.map((s) => s.name), ...sample.shops.map((s) => s.area), ...sample.products, ...sample.bookers.values]) {
      expect(sent.contains(name), isFalse, reason: name);
    }
    expect(f.names.values, containsAll(sample.bookers.values));
    expect(sent.length, lessThan(12000));
    expect(f.leftOut, isEmpty);
  });

  test('the figures are right', () {
    final f = adviceFacts(business())!.facts;
    double sold(int from, int to) => sample.invoices.where((i) {
          final ago = DateTime.utc(2026, 12, 31).difference(DateTime.utc(i.date.year, i.date.month, i.date.day)).inDays;
          return ago >= from && ago < to;
        }).fold(0, (t, i) => t + i.amount);
    expect((f['last_30_days'] as Map)['sales'], sold(0, 30).round());
    expect((f['the_30_days_before'] as Map)['sales'], sold(30, 60).round());
    final months = f['months'] as List;
    expect(months.last, containsPair('month', '2026-12'));
    expect(months.last['sales'], sample.invoices.where((i) => i.date.month == 12).fold<double>(0, (t, i) => t + i.amount).round());
    expect((f['areas'] as List).fold<int>(0, (t, a) => t + (a['last_30_days'] as int)), closeTo(sold(0, 30), 4));
    final stats = DashboardStats.compute(now: now, invoices: sample.invoices, entries: sample.entries);
    expect((f['money_owed'] as Map)['total'], stats.outstanding.round());
  });

  test('test shops, impossible invoices and an empty khata are left out, and said so', () {
    final clean = adviceFacts(business())!, f = adviceFacts(business(more: [invoice('testing customer', 900000), invoice('Big Slip', 673819040)]))!;
    expect(f.facts['last_30_days'], clean.facts['last_30_days']);
    expect((f.facts['money_owed'] as Map)['total'], (clean.facts['money_owed'] as Map)['total']);
    expect(f.leftOut, ['test shops', '1 invoice far too big to be right']);
    final unpaid = adviceFacts(business(entries: const []))!;
    expect(unpaid.facts.containsKey('money_owed'), isFalse);
    expect(unpaid.leftOut.single, contains('money owed'));
    expect(adviceFacts(business(), dues: false)!.facts.containsKey('money_owed'), isFalse);
  });

  test('too little history gives no facts', () {
    expect(adviceFacts(AskBusiness(now: now, invoices: [invoice('A', 100)], entries: const [], shops: const [], products: const [], bookers: const {})), isNull);
  });

  test('names go back in; a suggestion on a figure Claude was not given is dropped', () {
    final f = adviceFacts(business())!;
    final sales = (f.facts['last_30_days'] as Map)['sales'] as int;
    Map<String, String> s(String title, String why) => {'title': title, 'why': why, 'action': 'Send Booker-1 to Shop-1 and Shop-999.'};
    final a = adviceAnswer({
      'summary': 'Sales were Rs $sales.',
      'suggestions': [s('Win back Shop-1', 'You sold Rs $sales in 30 days.'), s('Made up', 'You lost Rs 98,765,432.')],
    }, f);
    expect(a.points.single.title, 'Win back ${f.names['Shop-1']}');
    expect(a.points.single.action, 'Send ${f.names['Booker-1']} to ${f.names['Shop-1']} and one of your shops.');
    expect(a.detail, 'Sales were Rs ${NumberFormat('#,##0').format(sales)}.');
    expect(() => adviceAnswer({'summary': '', 'suggestions': [s('x', 'Rs 98,765,432')]}, f), throwsFormatException);
  });

  test('asking the server: Urdu text, the daily allowance, nothing to say, no answer', () async {
    final f = adviceFacts(business())!;
    Future<AskAnswer?> ask(int code, Object body, [void Function(http.Request)? see]) => adviseClaude('kaise barhaun', f,
        server: 'https://ask.test/ask',
        signIn: () async => 'token',
        client: MockClient((r) async {
          see?.call(r);
          return http.Response.bytes(utf8.encode(jsonEncode(body)), code);
        }));
    late http.Request sent;
    final a = await ask(200, {
      'advice': {
        'summary': 'ٹھیک',
        'suggestions': [
          {'title': 'ایک', 'why': 'دو', 'action': 'تین'}
        ]
      }
    }, (r) => sent = r);
    expect((a!.detail, a.points.single.title), ('ٹھیک', 'ایک'));
    expect(sent.url.path, '/advise');
    expect((jsonDecode(sent.body) as Map).keys, ['question', 'facts']);
    expect((await ask(429, {}))!.headline, contains('for today'));
    expect(await ask(200, {'advice': null}), isNull);
    await expectLater(ask(502, {}), throwsException);
  });

  test('only for a company that agreed', () {
    addTearDown(() {
      Account.isSuperAdmin = false;
      Account.company = null;
    });
    Company c(String id) => Company(id: id, name: id, suspended: false, modules: const {});
    Account.isSuperAdmin = true;
    Account.company = c('an-agency');
    expect(getsAdvice, isFalse);
    Account.company = c('demo-company');
    expect(getsAdvice, isTrue);
    Account.isSuperAdmin = false;
    expect(getsAdvice, isFalse);
  });

  testWidgets('suggestions on a phone', (t) async {
    t.view.physicalSize = const Size(360, 640);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    Future<void> show(Advise? advise) => t.pumpWidget(MaterialApp(
        key: UniqueKey(), home: AskScreen(business: business, understand: (q) async => understandWords(q), advise: advise)));
    await show((_) async => const AskAnswer('Suggestions for your business', points: [AskPoint('Win back shops', 'They stopped.', 'Visit them.')]));
    await t.tap(find.text(askForAdvice));
    await t.pumpAndSettle();
    expect(find.text('1. Win back shops'), findsOneWidget);
    expect(find.text('Visit them.'), findsOneWidget);

    await show(null);
    expect(find.text(askForAdvice), findsNothing);
    await t.enterText(find.byType(TextField), 'give me suggestions');
    await t.testTextInput.receiveAction(TextInputAction.send);
    await t.pumpAndSettle();
    expect(find.text("I can't answer that yet"), findsOneWidget);
    expect(t.takeException(), isNull);
  });
}
