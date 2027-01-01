import 'dart:async';

import 'package:an_agency/features/inventory/data/inventory_data.dart';
import 'package:an_agency/core/data/fast_firestore.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  setUp(() {
    savesSyncing.value = 0;
    saveProblem.value = null;
  });

  test('a save the server confirms quickly reports reached', () async {
    expect(await quickWrite(Future<void>.value(), wait: const Duration(milliseconds: 50)), isTrue);
    expect(savesSyncing.value, 0);
  });

  test('a slow save returns at once as syncing, then clears when it lands', () async {
    final server = Completer<void>();
    expect(await quickWrite(server.future, wait: const Duration(milliseconds: 20)), isFalse);
    expect(savesSyncing.value, 1);
    server.complete();
    await Future<void>.delayed(Duration.zero);
    expect(savesSyncing.value, 0);
    expect(saveProblem.value, isNull);
  });

  test('an error before the wait is thrown to the caller', () async {
    await expectLater(
      quickWrite(Future<void>.error(StateError('denied')), wait: const Duration(seconds: 1)),
      throwsStateError,
    );
    expect(saveProblem.value, isNull);
  });

  test('a late error runs the retry, and says so only if the retry fails too', () async {
    final first = Completer<void>();
    var retried = 0;
    await quickWrite(first.future, wait: const Duration(milliseconds: 10), what: 'Invoice #7', retry: () async => retried++);
    first.completeError(StateError('denied'));
    await Future<void>.delayed(const Duration(milliseconds: 5));
    expect(retried, 1);
    expect(saveProblem.value, isNull);
    expect(savesSyncing.value, 0);

    final second = Completer<void>();
    await quickWrite(second.future,
        wait: const Duration(milliseconds: 10), what: 'Invoice #8', retry: () async => throw StateError('again'));
    second.completeError(StateError('denied'));
    await Future<void>.delayed(const Duration(milliseconds: 5));
    expect(saveProblem.value, contains('Invoice #8'));
    expect(savesSyncing.value, 0);
  });

  test('the product list gives a product\'s saved fields by name, any capitals', () {
    final index = ProductIndex(const [], data: {
      'surf excel': {'productName': 'Surf Excel', 'dbPrice': 120},
    });
    expect(index.dataByName(' SURF Excel ')?['dbPrice'], 120);
    expect(index.dataByName('Ariel'), isNull);
  });
}
