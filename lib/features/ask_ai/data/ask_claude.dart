// Asks Claude which report answers a question, through depotOS's own server (server/ask). The server
// holds the Anthropic key; the app never has it. Only the typed question and the sign-in are sent,
// and for business suggestions the figures of ask_advice.dart, without names.
import 'dart:convert';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import 'package:an_agency/features/ask_ai/data/ask_advice.dart';
import 'package:an_agency/features/ask_ai/data/ask_data.dart';
import 'package:an_agency/features/ask_ai/data/ask_words.dart';

/// The server's address. It isn't a secret: the server answers only people allowed to ask.
const askServer = 'https://depotos-ask.m-saad543210.workers.dev/ask';

Future<String?> _signIn() async => FirebaseAuth.instance.currentUser?.getIdToken();

/// Claude's reading of [question]. If the server can't be reached, or the day's questions are used
/// up, the words are matched on this device instead, so asking still works; [onMissed] is told.
Future<AskQuery?> askClaude(String question, {String server = askServer, http.Client? client, Future<String?> Function() signIn = _signIn, void Function()? onMissed}) async {
  final web = client ?? http.Client();
  try {
    final token = await signIn();
    if (token == null) throw Exception('not signed in');
    final r = await web
        .post(Uri.parse(server),
            headers: {'Authorization': 'Bearer $token', 'Content-Type': 'application/json'}, body: jsonEncode({'question': question, 'advice': true}))
        .timeout(const Duration(seconds: 15));
    if (r.statusCode != 200) throw Exception('the server answered ${r.statusCode}');
    final query = (jsonDecode(r.body) as Map<String, dynamic>)['query'];
    return query == null ? null : queryFrom(query as Map<String, dynamic>);
  } catch (e) {
    debugPrint('Ask: Claude not reached: $e');
    onMissed?.call();
    return understandWords(question);
  } finally {
    if (client == null) web.close();
  }
}

/// Claude's suggestions on [facts]; null when the question isn't about running the business. Throws
/// when there is no answer.
Future<AskAnswer?> adviseClaude(String question, AdviceFacts facts,
    {String server = askServer, http.Client? client, Future<String?> Function() signIn = _signIn}) async {
  final web = client ?? http.Client();
  try {
    final token = await signIn();
    if (token == null) throw Exception('not signed in');
    final r = await web
        .post(Uri.parse(server).resolve('/advise'),
            headers: {'Authorization': 'Bearer $token', 'Content-Type': 'application/json'},
            body: jsonEncode({'question': question, 'facts': facts.facts}))
        .timeout(const Duration(seconds: 40));
    if (r.statusCode == 429) {
      return const AskAnswer("That's all the suggestions for today", detail: 'Ask for more tomorrow. The reports still answer.');
    }
    if (r.statusCode != 200) throw Exception('the server answered ${r.statusCode}');
    final advice = (jsonDecode(utf8.decode(r.bodyBytes)) as Map<String, dynamic>)['advice'];
    return advice == null ? null : adviceAnswer(advice as Map<String, dynamic>, facts);
  } finally {
    if (client == null) web.close();
  }
}

/// Has the server check the sign-in as the page opens, so the first question doesn't wait for it.
Future<void> readyClaude({String server = askServer, http.Client? client, Future<String?> Function() signIn = _signIn}) async {
  final web = client ?? http.Client();
  try {
    final token = await signIn();
    if (token == null) return;
    await web.post(Uri.parse(server).resolve('/ready'), headers: {'Authorization': 'Bearer $token'}).timeout(const Duration(seconds: 15));
  } catch (e) {
    debugPrint('Ask: not ready early: $e'); // the question itself tries again
  } finally {
    if (client == null) web.close();
  }
}

/// Throws on a report or period this version of the app doesn't have.
AskQuery queryFrom(Map<String, dynamic> m) => AskQuery(
      AskTopic.values.byName(m['topic'] as String),
      period: AskPeriod.values.byName(m['period'] as String),
      days: (m['days'] as num).toInt().clamp(1, 365),
      slowest: m['slowest'] == true,
    );
