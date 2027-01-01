// The first download stays small: the sign-in page must not pull in the screens behind it.
import 'dart:convert';
import 'dart:io';

import 'package:an_agency/app/screens_loader.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// The files [file] imports straight away (not `deferred`).
Iterable<String> _imports(String file) sync* {
  final uri = Uri.parse(file);
  for (final m in RegExp(r"^(?:import|export)\s+'([^']+)'([^;]*);", multiLine: true).allMatches(File(file).readAsStringSync())) {
    if (m[2]!.contains(' deferred ')) continue;
    final to = m[1]!;
    if (to.startsWith('package:an_agency/')) {
      yield 'lib/${to.substring('package:an_agency/'.length)}';
    } else if (!to.contains(':')) {
      yield Uri.decodeFull(uri.resolve(to).path);
    }
  }
}

void main() {
  test('the sign-in page does not import the screens behind it', () {
    final seen = {'lib/main.dart'};
    final queue = ['lib/main.dart'];
    while (queue.isNotEmpty) {
      for (final f in _imports(queue.removeLast())) {
        if (seen.add(f)) queue.add(f);
      }
    }
    expect(seen, contains('lib/app/screens_loader.dart'));
    expect(seen.intersection({'lib/app/booker_home.dart', 'lib/features/dashboard/screens/booker_dashboard.dart', 'lib/app/admin_home.dart', 'lib/features/company/screens/console_screen.dart'}), isEmpty);
  });

  test("index.html fetches the version of Firebase's code the app asks for", () {
    final config = jsonDecode(File('.dart_tool/package_config.json').readAsStringSync()) as Map;
    final root = (config['packages'] as List).firstWhere((p) => p['name'] == 'firebase_core_web')['rootUri'] as String;
    final source = File.fromUri(Uri.parse('$root/lib/src/firebase_sdk_version.dart')).readAsStringSync();
    final wanted = RegExp(r"'([\d.]+)'").firstMatch(source)![1];
    final used = RegExp(r'firebasejs/([\d.]+)/').allMatches(File('web/index.html').readAsStringSync()).map((m) => m[1]).toSet();
    expect(used, {wanted});
  });

  Widget app(Future<void> Function(ScreenSet) load, VoidCallback refresh) => MaterialApp(
        home: LoadedScreen(set: ScreenSet.booker, load: load, refresh: refresh, builder: () => const Text('booker screens')),
      );

  testWidgets('the screens open once downloaded', (t) async {
    await t.pumpWidget(app((_) => Future.delayed(const Duration(seconds: 1)), () {}));
    expect(find.text('booker screens'), findsNothing);
    await t.pump(const Duration(seconds: 1));
    await t.pump();
    expect(find.text('booker screens'), findsOneWidget);
  });

  testWidgets('a failed download offers a refresh', (t) async {
    var refreshed = 0;
    await t.pumpWidget(app((_) async => throw StateError('no signal'), () => refreshed++));
    await t.pump();
    await t.pump();
    expect(find.text("Couldn't finish loading"), findsOneWidget);
    await t.tap(find.text('Refresh'));
    expect(refreshed, 1);
  });
}
