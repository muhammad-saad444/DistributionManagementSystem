// Opening the app: the loading screen, the app itself, or a page offering another try.
import 'dart:async';

import 'package:an_agency/app/app_splash.dart';
import 'package:an_agency/app/start_up.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  Widget app(Future<void> ready, [VoidCallback? retry]) =>
      MaterialApp(home: StartUp(ready: ready, retry: retry ?? () {}, child: const Text('sign-in page')));

  testWidgets('opens as soon as it is ready', (t) async {
    final ready = Completer<void>();
    await t.pumpWidget(app(ready.future));
    expect(find.byType(AppSplash), findsOneWidget);
    ready.complete();
    await t.pump();
    await t.pump();
    expect(find.text('sign-in page'), findsOneWidget);
    await t.pump(const Duration(seconds: 20));
    expect(find.text('sign-in page'), findsOneWidget);
  });

  testWidgets('a slow start offers another try, and still opens by itself', (t) async {
    var tries = 0;
    final ready = Completer<void>();
    await t.pumpWidget(app(ready.future, () => tries++));
    await t.pump(const Duration(seconds: 14));
    expect(find.text('Try again'), findsNothing);
    await t.pump(const Duration(seconds: 1));
    expect(find.text("Couldn't start"), findsOneWidget);
    await t.tap(find.text('Try again'));
    expect(tries, 1);
    ready.complete();
    await t.pump();
    await t.pump();
    expect(find.text('sign-in page'), findsOneWidget);
  });

  testWidgets('a failed start offers another try straight away, without technical words', (t) async {
    final ready = Completer<void>();
    await t.pumpWidget(app(ready.future));
    ready.completeError(StateError('no signal'));
    await t.pump();
    await t.pump();
    expect(find.text('Try again'), findsOneWidget);
    expect(find.textContaining('no signal'), findsNothing);
  });
}
