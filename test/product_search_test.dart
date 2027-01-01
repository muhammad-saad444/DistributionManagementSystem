// The search on the Products screen.
import 'package:an_agency/features/products/screens/product_list_screen.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const p = {'productName': 'Cooking Oil 1L', 'productCode': 'KTB-101', 'productCategory': 'Grocery', 'brand': 'Star', 'productSize': 'Pouch'};

  test('finds by any part of the name, code, category, brand or size, in any order and capitals', () {
    for (final s in ['cook', 'OIL', 'oil 1l', '1l  cooking', 'ktb-101', '101', 'grocery', 'star oil', 'pouch']) {
      expect(productMatches(p, s), isTrue, reason: s);
    }
  });

  test('every word must be there', () {
    for (final s in ['tea', 'oil 5l', 'star tea']) {
      expect(productMatches(p, s), isFalse, reason: s);
    }
    expect(productMatches(const {}, 'oil'), isFalse);
    expect(productMatches(const {'productName': 'Tea', 'productCode': 205}, '205'), isTrue);
  });
}
