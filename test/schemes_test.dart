// Trade schemes kept on their own: which one a line gets, what the line keeps, and how claims use it.
import 'package:an_agency/features/purchasing/data/claims_data.dart';
import 'package:an_agency/features/inventory/data/inventory_data.dart';
import 'package:an_agency/features/schemes/data/schemes.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final dec1 = DateTime(2026, 12, 1), dec31 = DateTime(2026, 12, 31);
  final lever = Scheme(
    id: 's1',
    name: 'Lever Dec 12+1',
    supplierName: 'Lever',
    buy: 12,
    free: 1,
    from: dec1,
    to: dec31,
    products: const ['Soap', 'Shampoo'],
  );
  final ours = Scheme(
    id: 's2',
    name: 'Our 6+1',
    fundedBy: schemeByUs,
    buy: 6,
    free: 1,
    from: dec1,
    to: dec31,
    tiers: const {'b2r'},
    products: const ['Soap'],
  );

  test('a line gets the running scheme its product is in', () {
    final s = pickScheme([lever], {'productName': 'soap'}, 'b2b', DateTime(2026, 12, 15))!;
    expect(s.label, '12 + 1');
    expect(s.freeFor(25), 2);
    expect(s.lineFields, {'scheme': 's1', 'schemeFunded': 'principal'});
    expect(pickScheme([lever], {'productName': 'Soap'}, 'b2b', DateTime(2027, 1, 1)), isNull); // ended
    expect(pickScheme([lever], {'productName': 'Biscuit'}, 'b2b', DateTime(2026, 12, 15)), isNull);
  });

  test('two schemes at once: the more generous one, for the shops it is for', () {
    expect(pickScheme([lever, ours], {'productName': 'Soap'}, 'b2r', DateTime(2026, 12, 15))!.id, 's2');
    expect(pickScheme([lever, ours], {'productName': 'Soap'}, 'b2b', DateTime(2026, 12, 15))!.id, 's1');
  });

  test('a scheme still set on the product the old way keeps working', () {
    final product = {'productName': 'Soap', 'schemeBuy': 10, 'schemeFree': 1};
    final s = pickScheme(const [], product, 'b2r', DateTime(2026, 12, 15))!;
    expect(s.label, '10 + 1');
    expect(s.lineFields, isEmpty); // nothing to name: claims count it as before
    // A saved scheme wins over the old one.
    expect(pickScheme([lever], product, 'b2r', DateTime(2026, 12, 15))!.id, 's1');
  });

  test('running, upcoming, ended', () {
    expect(lever.stateOn(DateTime(2026, 11, 30)), SchemeState.upcoming);
    expect(lever.stateOn(DateTime(2026, 12, 31, 20)), SchemeState.running);
    expect(lever.stateOn(DateTime(2027, 1, 1)), SchemeState.ended);
    expect(Scheme.fromMap('x', lever.toMap()).products, ['Soap', 'Shampoo']);
    expect(Scheme.fromMap('x', ours.toMap()).byPrincipal, isFalse);
  });

  group('claims', () {
    StockProduct p(String name) =>
        StockProduct(id: name, name: name, supplier: 'Lever', category: '', size: '', salePrice: 100, costPrice: 80, stock: 0, baseSize: 0);
    final products = ProductIndex([p('Soap')]);
    Map<String, dynamic> inv(DateTime d, List<Map<String, dynamic>> items) => {'salesDateTs': Timestamp.fromDate(d), 'items': items};

    test('free goods of a scheme we pay for are not claimed', () {
      final lines = schemeLines([
        inv(DateTime(2026, 12, 5), [
          {'Product Name': 'Soap', 'QTY': '24', 'BNS': '2', 'scheme': 's1', 'schemeFunded': 'principal'},
          {'Product Name': 'Soap', 'QTY': '12', 'BNS': '2', 'scheme': 's2', 'schemeFunded': 'us'},
          {'Product Name': 'Soap', 'QTY': '12', 'BNS': '1'}, // from before schemes were named
        ]),
      ], products, 'Lever', dec1, dec31);
      expect(lines.single.qty, 3);
    });

    test('not claimed yet: since the last claim, or the fallback day', () {
      final supplier = Supplier(id: 'L', name: 'Lever');
      final novClaim = Claim(id: 'c', supplierId: 'L', supplierName: 'Lever', kind: ClaimKind.scheme, from: DateTime(2026, 11, 1), to: DateTime(2026, 11, 30), date: dec1, amount: 1);
      final invoices = [
        inv(DateTime(2026, 11, 20), [{'Product Name': 'Soap', 'QTY': '12', 'BNS': '1'}]), // already claimed
        inv(DateTime(2026, 12, 3), [{'Product Name': 'Soap', 'QTY': '36', 'BNS': '3'}]),
      ];
      final u = unclaimed(
        suppliers: [supplier],
        claims: [novClaim],
        invoices: invoices,
        returns: const [],
        products: products,
        fallback: DateTime(2026, 9, 1),
        today: DateTime(2026, 12, 10),
      );
      expect(u.single.kind, ClaimKind.scheme);
      expect(u.single.from, dec1);
      expect(u.single.units, 3);
      expect(u.single.amount, 240);
      // With no claim yet, it counts from the fallback day.
      expect(unclaimed(suppliers: [supplier], claims: const [], invoices: invoices, returns: const [], products: products,
              fallback: DateTime(2026, 9, 1), today: DateTime(2026, 12, 10)).single.units, 4);
    });
  });
}
