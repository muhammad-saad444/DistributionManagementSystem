// Principal claims: working them out from sales and returns, what is still due, and how a claim
// the supplier adjusts lowers what we owe them.
import 'package:an_agency/features/accounts/data/cashbook_data.dart';
import 'package:an_agency/features/purchasing/data/claims_data.dart';
import 'package:an_agency/features/inventory/data/inventory_data.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter_test/flutter_test.dart';

StockProduct product(String name, String supplier, {num cost = 0, num tp = 100}) => StockProduct(
      id: name,
      name: name,
      supplier: supplier,
      category: '',
      size: '',
      salePrice: tp,
      costPrice: cost,
      stock: 0,
      baseSize: 0,
    );

Map<String, dynamic> invoice(DateTime day, List<Map<String, dynamic>> items) =>
    {'salesDateTs': Timestamp.fromDate(day), 'items': items};

void main() {
  final products = ProductIndex([
    product('Soap', 'Lever', cost: 80),
    product('Shampoo', 'Lever', cost: 0, tp: 150), // never bought yet: claimed at its trade price
    product('Biscuit', 'Peek'),
  ]);
  final nov1 = DateTime(2026, 11, 1), nov30 = DateTime(2026, 11, 30);

  test('scheme free goods: free units on the principal\'s products in the period', () {
    final lines = schemeLines([
      invoice(DateTime(2026, 11, 3), [
        {'Product Name': 'Soap', 'QTY': '24', 'BNS': '2'},
        {'Product Name': 'Biscuit', 'QTY': '12', 'BNS': '1'}, // another principal
      ]),
      invoice(DateTime(2026, 11, 30, 18), [
        {'Product Name': 'soap ', 'QTY': '12', 'FOC': '1'}, // last day counts, any spelling case
        {'Product Name': 'Shampoo', 'QTY': '6', 'BNS': '1'},
      ]),
      invoice(DateTime(2026, 12, 1), [
        {'Product Name': 'Soap', 'QTY': '12', 'BNS': '1'}, // after the period
      ]),
    ], products, 'Lever', nov1, nov30);
    expect(lines.map((l) => (l.product, l.qty, l.rate)), [('Shampoo', 1, 150), ('Soap', 3, 80)]);
    expect(lines.fold<num>(0, (t, l) => t + l.amount), 390);
  });

  test('damage claims count damaged and expired returns, not good ones', () {
    final lines = damageLines([
      {
        'date': Timestamp.fromDate(DateTime(2026, 11, 10)),
        'lines': [
          {'product': 'Soap', 'qty': 2, 'condition': 'damaged'},
          {'product': 'Soap', 'qty': 5, 'condition': 'good'},
          {'product': 'Soap', 'qty': 1, 'condition': 'expired'},
          {'product': 'Biscuit', 'qty': 4, 'condition': 'damaged'},
        ],
      },
      {
        'date': Timestamp.fromDate(DateTime(2026, 10, 31)),
        'lines': [
          {'product': 'Soap', 'qty': 9, 'condition': 'damaged'}, // before the period
        ],
      },
    ], products, 'Lever', nov1, nov30);
    expect(lines.single.product, 'Soap');
    expect(lines.single.qty, 3);
    expect(lines.single.amount, 240);
  });

  group('a claim', () {
    final claim = Claim(
      id: 'c1',
      supplierId: 's1',
      supplierName: 'Lever',
      kind: ClaimKind.scheme,
      from: nov1,
      to: nov30,
      date: DateTime(2026, 12, 2),
      amount: 10000,
      settlements: [
        ClaimSettlement(DateTime(2026, 12, 10), 6000, claimAdjusted, reference: 'CN-7'),
        ClaimSettlement(DateTime(2026, 12, 12), 1000, 'Cash'),
      ],
    );

    test('what is received and still due', () {
      expect(claim.received, 7000);
      expect(claim.adjusted, 6000);
      expect(claim.due, 3000);
      expect(claim.status, 'Part received');
      expect(claim.copyWith(writtenOff: 3000).status, 'Closed short');
      expect(claim.copyWith(writtenOff: 3000).due, 0);
      expect(claim.copyWith(settlements: [...claim.settlements, ClaimSettlement(DateTime(2026, 12, 20), 3000, 'Cheque')]).status,
          'Received');
    });

    test('only the adjusted part lowers what we owe the supplier', () {
      final supplier = Supplier(id: 's1', name: 'Lever', openingDate: DateTime(2026, 1, 1));
      final bill = Purchase(
        id: 'b1',
        isReturn: false,
        supplierId: 's1',
        supplierName: 'Lever',
        billNo: '1',
        date: DateTime(2026, 11, 1),
        lines: [PurchaseLine(productId: 'p', productName: 'Soap', qty: 1, unitCost: 50000)],
      );
      final book = PayablesBook([supplier], [bill], const [], claim.credits);
      expect(book.balanceOf('s1'), 44000);
      expect(book.billStatus(bill).paid, 6000);
      final ledger = supplierLedger(book, 's1');
      expect(ledger.last.title, 'Claim adjusted');
      expect(ledger.last.debit, 6000);
      expect(ledger.last.balance, 44000);
    });

    test('money they paid goes into the cash book; the credit note does not', () {
      final lines = buildCashLines(claims: [
        {'supplierName': 'Lever', 'settlements': [for (final s in claim.settlements) s.toMap()]},
      ]);
      expect(lines.single.amount, 1000);
      expect(lines.single.source, CashSource.claim);
      expect(lines.single.account, MoneyAccount.cash);
    });

    test('claiming the same period twice is spotted', () {
      expect(overlapping([claim], 's1', ClaimKind.scheme, DateTime(2026, 11, 20), DateTime(2026, 12, 5)), [claim]);
      expect(overlapping([claim], 's1', ClaimKind.damage, nov1, nov30), isEmpty);
      expect(overlapping([claim], 's1', ClaimKind.scheme, DateTime(2026, 12, 1), DateTime(2026, 12, 31)), isEmpty);
    });
  });
}
