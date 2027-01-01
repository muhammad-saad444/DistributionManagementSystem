// Paying suppliers: proof before saving, which bills a payment pays, bill status, bounced
// cheques, and the debit/credit ledger.
import 'dart:typed_data';

import 'package:an_agency/features/inventory/data/inventory_data.dart';
import 'package:an_agency/features/purchasing/data/supplier_payments.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;

Purchase bill(String id, DateTime date, num total, {bool isReturn = false, String no = ''}) => Purchase(
      id: id,
      isReturn: isReturn,
      supplierId: 's1',
      supplierName: 'Supplier',
      billNo: no.isEmpty ? id : no,
      date: date,
      lines: [PurchaseLine(productId: 'p', productName: 'Soap', qty: 1, unitCost: total)],
    );

SupplierPayment payment(String id, DateTime date, num amount, {List<BillShare> bills = const [], String status = '', String method = 'Bank transfer'}) =>
    SupplierPayment(id, 's1', 'Supplier', amount, date, method, '', bills: bills, status: status, proofId: 'pr_$id', chequeNo: method == 'Cheque' ? '42' : '');

void main() {
  final supplier = Supplier(id: 's1', name: 'Supplier', paymentTermsDays: 30, openingDate: DateTime(2026, 1, 1));
  final jan = DateTime(2026, 1, 10), feb = DateTime(2026, 2, 10), mar = DateTime(2026, 3, 10);

  group('proof before saving', () {
    final proof = ProofFile(Uint8List(10), 'p.jpg', 'image/jpeg');
    test('a transfer needs its transaction ID and a screenshot', () {
      expect(paymentProblem(method: 'Bank transfer', amount: 500, proof: proof), 'Enter the transaction ID');
      expect(paymentProblem(method: 'JazzCash / Easypaisa', amount: 500, reference: 'T1'), 'Attach the transfer screenshot or receipt');
      expect(paymentProblem(method: 'Bank transfer', amount: 500, reference: 'T1', proof: proof), isNull);
    });
    test("a cheque needs its number, bank, date and photo", () {
      expect(paymentProblem(method: 'Cheque', amount: 500, chequeNo: '1', proof: proof), "Enter the cheque's bank");
      expect(paymentProblem(method: 'Cheque', amount: 500, chequeNo: '1', chequeBank: 'HBL', proof: proof), "Choose the cheque's date");
      expect(paymentProblem(method: 'Cheque', amount: 500, chequeNo: '1', chequeBank: 'HBL', chequeDate: jan), 'Attach a photo of the cheque');
    });
    test('cash needs who received it and the signed receipt', () {
      expect(paymentProblem(method: 'Cash', amount: 500, proof: proof), 'Enter who received the cash');
      expect(paymentProblem(method: 'Cash', amount: 500, receivedBy: 'Akram'), 'Attach a photo of the signed receipt');
      expect(paymentProblem(method: 'Cash', amount: 0, receivedBy: 'Akram', proof: proof), 'Enter an amount above zero');
    });
  });

  test('a payment is spread over the chosen bills in order; the rest is an advance', () {
    final shares = splitOverBills(1500, [(bill('b1', jan, 1000), 1000), (bill('b2', feb, 800), 800)]);
    expect(shares.map((s) => (s.purchaseId, s.amount)), [('b1', 1000), ('b2', 500)]);
    expect(splitOverBills(300, [(bill('b1', jan, 1000), 0), (bill('b2', feb, 800), 800)]).single.purchaseId, 'b2');
  });

  group('bill status', () {
    test('a payment naming a bill pays that bill, even if an older one is open', () {
      final book = PayablesBook(
        [supplier],
        [bill('b1', jan, 1000), bill('b2', feb, 800)],
        [payment('p1', mar, 800, bills: const [BillShare('b2', 'b2', 800)])],
      );
      expect(book.billStatus(book.purchases[1]).isPaid, isTrue);
      expect(book.billStatus(book.purchases[0]).label, 'Unpaid');
      expect(book.unpaidBills('s1').single.$1.id, 'b1');
    });

    test('money not tied to a bill pays the opening balance, then the oldest bills', () {
      final withOpening = Supplier(id: 's1', name: 'Supplier', openingBalance: 300, openingDate: DateTime(2026, 1, 1));
      final book = PayablesBook([withOpening], [bill('b1', jan, 1000), bill('b2', feb, 800)], [payment('p1', mar, 900)]);
      expect(book.openingDueOf('s1'), 0);
      final b1 = book.billStatus(book.purchases[0]);
      expect(b1.isPart, isTrue);
      expect(b1.due, 400);
      expect(book.billStatus(book.purchases[1]).due, 800);
      expect(book.balanceOf('s1'), 1200);
    });

    test('paying just the opening balance leaves the bill unpaid', () {
      final withOpening = Supplier(id: 's1', name: 'Supplier', openingBalance: 10000, openingDate: DateTime(2026, 11, 5));
      final book = PayablesBook([withOpening], [bill('b1', DateTime(2026, 11, 5), 270000)], [payment('p1', DateTime(2026, 12, 1), 10000)]);
      expect(book.openingDueOf('s1'), 0);
      expect(book.billStatus(book.purchases.single).label, 'Unpaid');
      expect(book.balanceOf('s1'), 270000);
    });

    test('paying just the bill leaves the opening balance due', () {
      final withOpening = Supplier(id: 's1', name: 'Supplier', openingBalance: 10000, openingDate: DateTime(2026, 11, 5));
      final book = PayablesBook(
        [withOpening],
        [bill('b1', DateTime(2026, 11, 5), 270000)],
        [payment('p1', DateTime(2026, 12, 1), 270000, bills: const [BillShare('b1', '1', 270000)])],
      );
      expect(book.billStatus(book.purchases.single).isPaid, isTrue);
      expect(book.openingDueOf('s1'), 10000);
    });

    test('goods returned count towards the oldest bill', () {
      final book = PayablesBook([supplier], [bill('b1', jan, 1000), bill('r1', feb, 1000, isReturn: true)], const []);
      expect(book.billStatus(book.purchases[0]).isPaid, isTrue);
      expect(book.balanceOf('s1'), 0);
    });

    test('a bounced cheque stops counting: the bill is unpaid again', () {
      final paid = [payment('c1', feb, 1000, method: 'Cheque', status: 'issued', bills: const [BillShare('b1', 'b1', 1000)])];
      final bounced = [payment('c1', feb, 1000, method: 'Cheque', status: 'bounced', bills: const [BillShare('b1', 'b1', 1000)])];
      expect(PayablesBook([supplier], [bill('b1', jan, 1000)], paid).billStatus(bill('b1', jan, 1000)).isPaid, isTrue);
      final book = PayablesBook([supplier], [bill('b1', jan, 1000)], bounced);
      expect(book.billStatus(book.purchases.single).isPaid, isFalse);
      expect(book.balanceOf('s1'), 1000);
      expect(book.paidTo('s1'), 0);
    });

    test('overdue: unpaid past the supplier\'s terms', () {
      final book = PayablesBook([supplier], [bill('b1', jan, 1000), bill('b2', mar, 800)], const []);
      expect(book.overdueOf('s1', today: DateTime(2026, 3, 20)), 1000);
      expect(book.billStatus(book.purchases[0]).overdueOn(DateTime(2026, 3, 20)), isTrue);
      expect(book.billStatus(book.purchases[1]).overdueOn(DateTime(2026, 3, 20)), isFalse);
    });
  });

  test('the ledger: credit for bills, debit for payments and returns, a running balance', () {
    final withOpening = Supplier(id: 's1', name: 'Supplier', openingBalance: 200, openingDate: DateTime(2026, 1, 1));
    final book = PayablesBook(
      [withOpening],
      [bill('b1', jan, 1000), bill('r1', mar, 100, isReturn: true)],
      [
        payment('p1', feb, 500),
        payment('c1', feb, 300, method: 'Cheque', status: 'bounced'),
      ],
    );
    final rows = supplierLedger(book, 's1');
    expect(rows.map((r) => r.title), ['Opening balance', 'Bill b1', 'Payment', 'Payment', 'Cheque 42 bounced', 'Goods returned r1']);
    expect(rows.map((r) => r.credit), [200, 1000, 0, 0, 300, 0]);
    expect(rows.map((r) => r.debit), [0, 0, 500, 300, 0, 100]);
    expect(rows.map((r) => r.balance), [200, 1200, 700, 400, 700, 600]);
    expect(rows.last.balance, book.balanceOf('s1'));
  });

  test('a photo is shrunk to a small JPEG; a big PDF is refused', () {
    final big = img.Image(width: 3000, height: 2000);
    img.fill(big, color: img.ColorRgb8(200, 120, 40));
    final proof = proofFromBytes(Uint8List.fromList(img.encodePng(big)), 'receipt.png');
    expect(proof.type, 'image/jpeg');
    expect(proof.name, 'receipt.jpg');
    expect(proof.bytes.length, lessThan(maxProofBytes));
    expect(img.decodeJpg(proof.bytes)!.width, 1600);
    expect(() => proofFromBytes(Uint8List(maxProofBytes + 1), 'bank.pdf'), throwsA(isA<ProofProblem>()));
    expect(proofFromBytes(Uint8List(1000), 'bank.pdf').isPdf, isTrue);
  });
}
