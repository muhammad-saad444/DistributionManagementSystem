// Editing an invoice's lines in the office: the product fills size and TP at the shop's price.
import 'package:an_agency/features/invoices/screens/invoice_lines_editor.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final soap = {
    'productName': 'Soap 100g',
    'productSize': 'Carton',
    'dbPrice': 13.75,
    'b2bPrice': 12.5,
    'unitsPerCarton': 12,
    'taxRate': '0',
  };

  test('a picked product fills size, TP at the shop\'s price, carton size and tax rate', () {
    final line = <String, dynamic>{'Product Name': 'soap', 'QTY': '24', 'BNS': '0'};
    expect(fillFromProduct(line, soap, 'b2r'), isTrue);
    expect(line['Product Name'], 'Soap 100g');
    expect(line['Size'], 'Carton');
    expect(line['TP'], '13.75'); // not cut to 13
    expect(line['perCarton'], '12');
    expect(line['GST'], '0');
    expect(line['Gross Total'], '330.00');

    final wholesale = <String, dynamic>{'QTY': '2'};
    fillFromProduct(wholesale, soap, 'b2b');
    expect(wholesale['TP'], '12.50');
  });

  test('a product with no price yet is not used', () {
    expect(fillFromProduct(<String, dynamic>{}, {'productName': 'New'}, 'b2r'), isFalse);
  });

  test('the sales date comes from the invoice', () {
    expect(invoiceDay({'salesDate': '05-11-2026'}), DateTime(2026, 11, 5));
  });
}
