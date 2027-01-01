import 'package:an_agency/features/customers/data/booker_shops.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('allocated areas come first, then the shops\' areas sorted, each once', () {
    final areas = mergeAreas(
      ['Zafar House', ' Moosa Colony '],
      [
        {'area': 'buffer zone'},
        {'area': 'ZAFAR HOUSE'},
        {'area': ''},
        {'area': 'Ancholi'},
        {},
      ],
    );
    expect(areas, ['Zafar House', 'Moosa Colony', 'Ancholi', 'buffer zone']);
  });

  test('kept shops are fresh for a few minutes only', () {
    BookerShops at(DateTime t) => BookerShops(uid: 'u', companyId: 'c', username: '', docs: const {}, areas: const [], at: t);
    expect(at(DateTime.now()).fresh, isTrue);
    expect(at(DateTime.now().subtract(const Duration(minutes: 11))).fresh, isFalse);
    expect(at(DateTime.now()).isEmpty, isTrue);
  });
}
