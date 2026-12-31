// Ask depotOS through the server: what is sent, and what happens when it can't answer.
import 'dart:convert';
import 'dart:io';

import 'package:an_agency/account/account.dart';
import 'package:an_agency/ai/ask_claude.dart';
import 'package:an_agency/ai/ask_data.dart';
import 'package:an_agency/ai/ask_live.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

void main() {
  Future<AskQuery?> ask(String q, Future<http.Response> Function(http.Request) reply) =>
      askClaude(q, server: 'https://ask.test/ask', client: MockClient(reply), signIn: () async => 'token');
  http.Response says(Object? query) => http.Response(jsonEncode({'query': query}), 200);

  test("Claude's reading is used, and only the question is sent", () async {
    late http.Request sent;
    final q = await ask('sab se kam bikne wali cheez, pichla mahina', (r) async {
      sent = r;
      return says({'topic': 'products', 'period': 'lastMonth', 'days': 30, 'slowest': true});
    });
    expect((q!.topic, q.period, q.slowest), (AskTopic.products, AskPeriod.lastMonth, true));
    expect(jsonDecode(sent.body), {'question': 'sab se kam bikne wali cheez, pichla mahina', 'advice': true});
    expect(sent.headers['Authorization'], 'Bearer token');
  });

  test('getting ready sends the sign-in and no question', () async {
    late http.Request sent;
    await readyClaude(
        server: 'https://ask.test/ask',
        signIn: () async => 'token',
        client: MockClient((r) async {
          sent = r;
          return http.Response('{}', 200);
        }));
    expect((sent.url.toString(), sent.headers['Authorization'], sent.body), ('https://ask.test/ready', 'Bearer token', ''));
  });

  test('a question Claude has no report for is not answered by its words', () async {
    expect(await ask('sales advice', (_) async => says(null)), isNull);
  });

  test('without the server, the words are matched instead', () async {
    for (final reply in <Future<http.Response> Function(http.Request)>[
      (_) async => http.Response('{"error":"limit"}', 429),
      (_) async => http.Response('not json', 200),
      (_) async => says({'topic': 'weather', 'period': 'today', 'days': 1, 'slowest': false}),
      (_) async => throw http.ClientException('offline'),
    ]) {
      var missed = 0;
      final q = await askClaude('Which shops owe the most?',
          server: 'https://ask.test/ask', client: MockClient(reply), signIn: () async => 'token', onMissed: () => missed++);
      expect((q!.topic, missed), (AskTopic.dues, 1));
    }
    // Signed out: nothing is sent.
    final q = await askClaude('Which shops owe the most?',
        client: MockClient((_) async => fail('sent without a sign-in')), signIn: () async => null);
    expect(q!.topic, AskTopic.dues);
  });

  test('the server and the app know the same reports and periods', () {
    final js = File('server/ask/src/understand.js').readAsStringSync();
    List<String> list(String name) =>
        [for (final m in RegExp("'(\\w+)'").allMatches(RegExp('$name = \\[(.*?)\\]').firstMatch(js)![1]!)) m[1]!];
    expect(list('TOPICS'), [for (final t in AskTopic.values) t.name, 'none']);
    expect(list('PERIODS'), [for (final p in AskPeriod.values) p.name]);
  });

  test("only depotOS's own login asks Claude", () {
    addTearDown(() => Account.isSuperAdmin = false);
    expect(asksClaude, isFalse);
    Account.isSuperAdmin = true;
    expect(asksClaude, isTrue);
  });

  test('no Anthropic key in the code', () {
    final key = RegExp(r'sk-ant-[\w-]{8}');
    for (final dir in ['lib', 'web', 'server/ask/src']) {
      for (final f in Directory(dir).listSync(recursive: true).whereType<File>()) {
        expect(key.hasMatch(latin1.decode(f.readAsBytesSync())), isFalse, reason: f.path);
      }
    }
    expect(key.hasMatch(File('server/ask/wrangler.jsonc').readAsStringSync()), isFalse);
  });
}
