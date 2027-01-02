import 'package:an_agency/features/inventory/data/monthly_sales.dart';
import 'package:flutter_test/flutter_test.dart';

Map<String, dynamic> inv(String id, String date, String shop, List<Map> items) =>
    {'id': id, 'salesDate': date, 'customer': shop, 'items': items};

Map item(String name, num qty, num tp, {num ret = 0, num foc = 0}) =>
    {'Product Name': name, 'QTY': qty, 'TP': tp, 'returnQty': ret, 'BNS': foc};

void main() {
  final invoices = [
    inv('a', '02-11-2026', 'Shop 1', [item('Surf', 10, 100), item('Soap', 5, 50, foc: 1)]),
    inv('b', '15-11-2026', 'Shop 2', [item('SURF', 4, 100, ret: 1), item('Soap', 20, 50)]),
    inv('c', '20-10-2026', 'Shop 1', [item('Surf', 6, 100), item('Soap', 30, 50)]),
    inv('d', '01-12-2026', 'Shop 1', [item('Surf', 99, 100)]),
  ];

  test('adds up a month per product, ignoring capitals and other months', () {
    final r = monthlyProductSales(invoices, DateTime(2026, 11, 18), costOn: (name, _) => name == 'surf' ? 80 : 0);
    expect(r.products.map((p) => p.name).toList(), ['Soap', 'Surf']);
    final soap = r.products[0], surf = r.products[1];
    expect(soap.units, 25);
    expect(soap.foc, 1);
    expect(soap.value, 1250);
    expect(surf.units, 13); // 10 + 4 - 1 returned
    expect(surf.value, 1300);
    expect(surf.profit, 1300 - 13 * 80);
    expect(r.topByUnits!.name, 'Soap');
    expect(r.topByValue!.name, 'Surf');
    expect(r.invoiceCount, 2);
    expect(r.shopCount, 2);
    expect(surf.lastMonthUnits, 6);
    expect(soap.changePct!.round(), -17);
  });

  test('an empty month has no products', () {
    final r = monthlyProductSales(invoices, DateTime(2026, 1));
    expect(r.products, isEmpty);
    expect(r.topByUnits, isNull);
  });
}
