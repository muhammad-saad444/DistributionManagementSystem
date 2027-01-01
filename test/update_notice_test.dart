import 'package:an_agency/core/data/fast_firestore.dart';
import 'package:an_agency/app/site_version_app.dart';
import 'package:an_agency/app/update_notice.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  String? live;
  String? running, newApp, opened;
  var refreshed = 0;

  setUp(() {
    live = '"one-br"';
    running = newApp = opened = null;
    refreshed = 0;
    savesSyncing.value = 0;
    saveProblem.value = null;
  });

  Future<void> open(WidgetTester t, {bool enabled = true}) async {
    t.view.physicalSize = const Size(360, 740); // a small phone
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.pumpWidget(MaterialApp(
      builder: (_, child) => UpdateNotice(
        enabled: enabled,
        running: () async => running,
        version: () async => live,
        refresh: () => refreshed++,
        readyText: 'Update available',
        refreshLabel: 'Refresh',
        newerApp: () async => newApp,
        openLink: (l) => opened = l,
        firstLook: Duration.zero,
        child: SyncStatus(child: child!),
      ),
      home: const Scaffold(body: TextField()),
    ));
    await t.pump(const Duration(milliseconds: 1));
    await t.pump();
  }

  Future<void> wait(WidgetTester t, Duration d) async {
    await t.pump(d);
    await t.pump();
  }

  final strip = find.textContaining('Update available');

  test('the same release is recognised however it was compressed', () {
    expect(releaseMark('"abc-br"'), 'abc');
    expect(releaseMark('W/"abc-gzip"'), 'abc');
    expect(releaseMark('"abc"'), 'abc');
    expect(releaseMark(null), isNull);
    expect(releaseMark('""'), isNull);
  });

  testWidgets('nothing shows for the same release or with no signal', (t) async {
    await open(t);
    live = '"one-gzip"';
    await wait(t, const Duration(minutes: 15));
    expect(strip, findsNothing);
    live = null;
    await wait(t, const Duration(minutes: 15));
    expect(strip, findsNothing);
  });

  testWidgets('a new release shows the strip, keeps what is typed, and refreshes only on tap', (t) async {
    await open(t);
    await t.enterText(find.byType(TextField), '12 cartons');
    live = '"two-br"';
    await wait(t, const Duration(minutes: 15));
    expect(strip, findsOneWidget);
    expect(find.text('12 cartons'), findsOneWidget);
    expect(t.takeException(), isNull);
    expect(refreshed, 0);
    await t.tap(find.text('Refresh'));
    expect(refreshed, 1);
  });

  testWidgets('coming back to the page looks straight away', (t) async {
    await open(t);
    live = '"two-br"';
    t.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    t.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await wait(t, Duration.zero);
    expect(strip, findsOneWidget);
  });

  testWidgets('Later hides it for an hour', (t) async {
    await open(t);
    live = '"two-br"';
    await wait(t, const Duration(minutes: 15));
    await t.tap(find.text('Later'));
    await t.pump();
    expect(strip, findsNothing);
    await wait(t, const Duration(hours: 1));
    expect(strip, findsOneWidget);
  });

  testWidgets('it waits for saves still on their way', (t) async {
    await open(t);
    live = '"two-br"';
    await wait(t, const Duration(minutes: 15));
    savesSyncing.value = 1;
    await t.pump();
    expect(find.text('Refresh'), findsNothing);
    await t.tap(find.text('Syncing…'));
    expect(refreshed, 0);
    savesSyncing.value = 0;
    await t.pump();
    expect(find.text('Refresh'), findsOneWidget);
  });

  testWidgets('an update already downloaded at the first look is shown', (t) async {
    running = 'patch 0';
    live = 'patch 1';
    await open(t);
    expect(strip, findsOneWidget);
  });

  testWidgets('a new app to install is offered, with its link when there is one', (t) async {
    newApp = '';
    await open(t);
    expect(find.textContaining('Ask your office'), findsOneWidget);
    expect(find.text('Get it'), findsNothing);
    newApp = 'https://example.com/app';
    await wait(t, const Duration(minutes: 15));
    expect(t.takeException(), isNull);
    await t.tap(find.text('Get it'));
    expect(opened, 'https://example.com/app');
  });

  testWidgets('an automatic update comes before a new app', (t) async {
    running = 'patch 0';
    live = 'patch 1';
    newApp = 'https://example.com/app';
    await open(t);
    expect(find.text('Refresh'), findsOneWidget);
    expect(find.text('Get it'), findsNothing);
  });

  test('only a higher build number counts as a new app', () {
    expect(newerAppLink('{"android": 27, "link": "https://x.y/a"}', 26), 'https://x.y/a');
    expect(newerAppLink('{"android": 27, "link": ""}', 26), '');
    expect(newerAppLink('{"android": 26, "link": "https://x.y/a"}', 26), isNull);
    expect(newerAppLink('<html>Sign in to Wi-Fi</html>', 26), isNull);
    expect(newerAppLink('[]', 26), isNull);
  });

  testWidgets('it can be turned off', (t) async {
    await open(t, enabled: false);
    live = '"two-br"';
    await wait(t, const Duration(hours: 2));
    expect(strip, findsNothing);
  });

  testWidgets('a save the server refused is shown', (t) async {
    await open(t);
    saveProblem.value = 'Invoice #7 was not saved';
    await t.pump();
    expect(t.takeException(), isNull);
    expect(find.text('Invoice #7 was not saved'), findsOneWidget);
  });
}
