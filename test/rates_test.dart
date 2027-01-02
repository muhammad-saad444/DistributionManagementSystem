// Fixed DP and TP: dated rates, profit from the DP, buying below DP, and the Excel sheet.
import 'package:an_agency/features/accounts/data/pnl_data.dart';
import 'package:an_agency/features/inventory/data/inventory_data.dart';
import 'package:an_agency/features/products/data/rates.dart';
import 'package:an_agency/features/products/data/rates_upload.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter_test/flutter_test.dart';

StockProduct _product(String id, Map<String, dynamic> m) => StockProduct.fromMap(id, {'productName': id, ...m});

void main() {
  final today = DateTime(2027, 1, 20);

  group('rates by day', () {
    final first = addRate(const [], const ProductRate(dp: 100, tp: 110));
    final rates = addRate(first, const ProductRate(from: '2027-01-10', dp: 105, tp: 116, b2b: 112));

    test('a sale gets the rate of its own day', () {
      expect(rateOn(rates, DateTime(2027, 1, 9, 23))!.dp, 100);
      expect(rateOn(rates, DateTime(2027, 1, 10))!.dp, 105);
      final p = {'dbPrice': 1, ...rateFields(rates, today)};
      expect(tierPrice(p, 'b2r', on: DateTime(2027, 1, 9)), 110);
      expect(tierPrice(p, 'b2b', on: DateTime(2027, 1, 9)), 110); // no B2B then: sells at TP
      expect(tierPrice(p, 'b2b', on: today), 112);
    });

    test('a coming rate waits for its day', () {
      final more = addRate(rates, const ProductRate(from: '2027-02-01', dp: 120, tp: 130));
      expect(rateFields(more, today)['dbPrice'], 116);
      expect(tierPrice(rateFields(more, today), 'b2r', on: DateTime(2027, 2, 1)), 130);
    });

    test('the same start day corrects that rate', () {
      final fixed = addRate(rates, const ProductRate(from: '2027-01-10', dp: 104, tp: 116));
      expect(fixed.length, 2);
      expect(fixed.last.dp, 104);
    });

    test('an older product keeps its old cost for the days before its first DP', () {
      final before = {'pricing': 'markup', 'costPrice': 95, 'dbPrice': '105'};
      final r = addRate(ratesOf(before), const ProductRate(from: '2027-01-10', dp: 100, tp: 110), before: before);
      final p = _product('Soap', {...before, ...rateFields(r, today)});
      expect(p.costOn(DateTime(2026, 12, 5)), 95);
      expect(p.costOn(today), 100);
      expect(p.dpOn(DateTime(2026, 12, 5)), null);
      expect(p.dpOn(today), 100);
      expect(p.fixedTp, true); // a bill never changes the TP
    });
  });

  group('profit', () {
    final start = DateTime(2027, 1), end = DateTime(2027, 2);
    final rates = addRate(addRate(const [], const ProductRate(dp: 100, tp: 110)), const ProductRate(from: '2027-01-10', dp: 105, tp: 116));
    // The last bill charged 90: it must not change the cost of what was sold.
    final soap = _product('Soap', {...rateFields(rates, today), 'costPrice': 90});
    final products = ProductIndex([soap, _product('Oil', {'pricing': 'markup', 'costPrice': 400, 'dbPrice': 440})]);
    Purchase bill(int day, num cost, {num qty = 10, num discount = 0, bool back = false, String id = 'Soap'}) => Purchase(
        isReturn: back,
        supplierId: 's',
        supplierName: 'S',
        billNo: '',
        date: DateTime(2027, 1, day),
        discount: discount,
        lines: [PurchaseLine(productId: id, productName: id, qty: qty, unitCost: cost)]);
    num extra(List<Purchase> b) => extraMargin(products, PayablesBook(const [], b, const []), start, end);

    test('cost is the DP of the day of the sale, whatever the bills charged', () {
      Map<String, dynamic> inv(int day, num total) => {
            'salesDateTs': Timestamp.fromDate(DateTime(2027, 1, day)),
            'grandTotal': total,
            'items': [{'Product Name': 'Soap', 'QTY': 10, 'BNS': day == 15 ? 1 : 0, 'Gross Total': total}],
          };
      final r = profitFromInvoices([inv(5, 1100), inv(15, 1160)], products, PayablesBook(const [], [bill(12, 95)], const []), start, end);
      expect(r.cost, 10 * 100 + 11 * 105);
      expect(r.productsWithoutCost, 0);
      final pnl = pnlFrom(r, const [], start, end);
      expect(pnl.gross, 2260 - 2155);
      expect(pnl.extra, 100); // 10 × (105 − 95)
      expect(pnl.net, pnl.gross + 100);
    });

    test('below DP, at DP, above DP, free goods, discount, goods sent back', () {
      expect(extra([bill(5, 100)]), 0);
      expect(extra([bill(5, 98)]), 20);
      expect(extra([bill(5, 103)]), -30);
      expect(extra([bill(5, 0, qty: 2)]), 200);
      expect(extra([bill(5, 100, discount: 50)]), 50);
      expect(extra([bill(5, 98), bill(6, 98, back: true)]), 0);
      expect(extra([bill(5, 1, id: 'Oil')]), 0); // no fixed DP: nothing to compare with
    });
  });

  group('Excel', () {
    test('reads the rates, leaves empty rows alone, says what is wrong', () {
      final (rows, problems) = parseRatesSheet([
        ['DP and TP'],
        ['Product', 'Code', 'DP (Rs)', 'TP (Rs)', 'B2B (Rs)', 'B2C (Rs)'],
        ['Soap', 'S1', 100, '110', null, ''],
        ['Oil', null, null, 440, null, null],
        ['Tea', null, 'abc', 50, null, null],
        ['New one', null, 20, 25, null, null],
        ['No TP', null, 20, null, null, null],
      ]);
      expect([for (final r in rows) r.name], ['Soap', 'New one', 'No TP']);
      expect(problems.single, contains('Tea'));
      final products = [_product('Soap bar', {'productCode': 's1', 'dbPrice': 105, 'b2bPrice': 103, 'costPrice': 95})];
      final plan = planRates(rows, products, today, problems: problems);
      expect(plan.changed.single.rate.toMap(), {'from': '2027-01-20', 'dp': 100, 'tp': 110, 'b2b': 103, 'b2c': 0});
      expect(plan.added.single.rate.from, '');
      expect(plan.problems.length, 2); // Tea, and the new product with no TP
    });

    test('uploading the same rates again changes nothing', () {
      final p = _product('Soap', rateFields(const [ProductRate(dp: 100, tp: 110)], today));
      final plan = planRates(const [RateRow(line: 2, name: 'soap', dp: 100, tp: 110)], [p], today);
      expect(plan.changed, isEmpty);
      expect(plan.same, 1);
    });
  });
}
