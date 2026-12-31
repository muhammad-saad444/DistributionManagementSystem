// Asks Claude which report answers a question, through depotOS's own server (server/ask). The server
// holds the Anthropic key; the app never has it. Only the typed question and the sign-in are sent.
import 'dart:convert';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import 'ask_data.dart';
import 'ask_words.dart';

/// The server's address, e.g. https://depotos-ask.example.workers.dev/ask. Empty until it is online:
/// questions are then matched by their words. It isn't a secret.
const askServer = '';

Future<String?> _signIn() async => FirebaseAuth.instance.currentUser?.getIdToken();

/// Claude's reading of [question]. If the server can't be reached, or the day's questions are used
/// up, the words are matched on this device instead, so asking still works.
Future<AskQuery?> askClaude(String question, {String server = askServer, http.Client? client, Future<String?> Function() signIn = _signIn}) async {
  if (server.isEmpty) return understandWords(question);
  final web = client ?? http.Client();
  try {
    final token = await signIn();
    if (token == null) return understandWords(question);
    final r = await web
        .post(Uri.parse(server),
            headers: {'Authorization': 'Bearer $token', 'Content-Type': 'application/json'}, body: jsonEncode({'question': question}))
        .timeout(const Duration(seconds: 15));
    if (r.statusCode != 200) throw Exception('the server answered ${r.statusCode}');
    final query = (jsonDecode(r.body) as Map<String, dynamic>)['query'];
    return query == null ? null : queryFrom(query as Map<String, dynamic>);
  } catch (e) {
    debugPrint('Ask: Claude not reached: $e');
    return understandWords(question);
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
