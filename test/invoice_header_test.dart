// The top of a printed invoice (lib/features/invoices/data/invoice_pdf.dart).
import 'dart:io';

import 'package:an_agency/features/company/data/company_profile.dart';
import 'package:an_agency/features/invoices/data/invoice_pdf.dart';
import 'package:an_agency/features/invoices/data/invoice_tax.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

void main() {
  final items = [
    for (var i = 1; i <= 6; i++) {'Product Name': 'Sample product $i', 'Size': 'Pack', 'QTY': '12', 'TP': '150'},
  ];
  final invoice = <String, dynamic>{
    'invoiceNumber': '3413',
    'salesDate': '17-10-2026',
    'customer': 'Amir Zainab',
    'items': items,
    'grandTotal': 10800,
  };
  const profile = CompanyProfile(legalName: 'A.N Agency', address: 'KARACHI', phone: '03002570112');

  // PRINT_TO=folder keeps the PDFs, to look at them.
  Future<void> prints(String name, Map<String, dynamic> inv, CompanyProfile p, {Buyer? buyer, String booker = 'Noor', String area = 'Azizabad'}) async {
    final doc = pw.Document()..addPage(invoicePdfPage(inv, profile: p, buyer: buyer, booker: booker, area: area));
    final bytes = await doc.save();
    expect(bytes.length, greaterThan(1000));
    final to = Platform.environment['PRINT_TO'];
    if (to != null) File('$to/$name.pdf').writeAsBytesSync(bytes);
  }

  test('the date carries its weekday, and an odd date is left alone', () {
    expect(dayWithWeekday('17-10-2026'), 'Sat, 17-10-2026');
    expect(dayWithWeekday('31-02-2026'), '31-02-2026');
    expect(dayWithWeekday('2026-10-17'), '2026-10-17');
    expect(dayWithWeekday(''), '');
  });

  group('the shop on the invoice', () {
    Map<String, dynamic> shop(String uid, String area, {String contact = '0', String cnic = '00000-0000000-0', String salesman = ''}) =>
        {'name': 'Bismillah ', 'salesmanUid': uid, 'salesman': salesman, 'area': area, 'contact': contact, 'cnic': cnic, 'ntn': 'ooo'};

    test('its phone and CNIC are found', () {
      final b = pickBuyer([shop('a', 'X', contact: ' 03001234567', cnic: '42101-1234567-1')])!;
      expect((b.contact, b.cnic, b.ntn), ('03001234567', '42101-1234567-1', ''));
    });

    test('fillers are not printed', () {
      for (final f in ['0', 'no', 'ooooooooooo', '00000000000', '']) {
        expect(pickBuyer([shop('a', 'X', contact: f)])!.contact, '');
      }
      expect(pickBuyer([shop('a', 'X')])!.cnic, '');
    });

    test('of shops with the same name, the booker\'s own and then the area\'s', () {
      final shops = [
        shop('a', 'X', contact: '03001111112'),
        shop('b', 'X', contact: '03002222223'),
        shop('b', 'Y', contact: '03003333334'),
        shop('', 'Z', contact: '03004444445', salesman: 'Noor '),
      ];
      expect(pickBuyer(shops, userId: 'a', area: 'Y')!.contact, '03001111112');
      expect(pickBuyer(shops, userId: 'b', area: 'y ')!.contact, '03003333334');
      expect(pickBuyer(shops, userId: 'c', booker: 'NOOR')!.contact, '03004444445');
      expect(pickBuyer(shops, userId: 'b')!.contact, '', reason: 'unsure which shop');
    });

    test('the same shop saved twice, once without a phone', () {
      expect(pickBuyer([shop('a', 'X'), shop('a', 'X', contact: '03001111112')], userId: 'a')!.contact, '03001111112');
    });

    test('no such shop', () => expect(pickBuyer([]), isNull));
  });

  test('prints with only a shop name and area', () => prints('plain', invoice, profile));

  test('prints the shop\'s contact and CNIC',
      () => prints('contact', invoice, profile, buyer: const Buyer(contact: '0300 1234567', cnic: '42101-1234567-1')));

  test('the customer address is the area only', () async {
    final buyer = pickBuyer([
      {'name': 'Mehran', 'area': 'WATERPUMP', 'address': 'university road', 'contact': '03001234567'},
    ]);
    final doc = pw.Document(compress: false)
      ..addPage(invoicePdfPage(invoice, profile: profile, buyer: buyer, booker: 'Noor', area: 'Waterpump'));
    final text = String.fromCharCodes(await doc.save());
    expect(text, contains('WATERPUMP'));
    expect(text, contains('03001234567'));
    expect(text.toUpperCase(), isNot(contains('UNIVERSITY')));
  });

  test('prints with nothing filled in', () => prints('empty', {'items': []}, const CompanyProfile(legalName: 'X'), booker: '', area: ''));

  test('prints long details and a sales tax invoice', () async {
    await prints(
      'full',
      {...invoice, 'customer': 'Al Madina Super Store and General Merchants Wholesale', ...computeTax(items, 10800, rate: 18, inclusive: true).fields},
      const CompanyProfile(
          legalName: 'Muhammad Saad Brothers Distribution and Trading Company (Pvt) Ltd',
          address: 'Plot 14-C, Block 8, Federal B Area, Karachi',
          phone: '03002570112',
          email: 'office@example.com',
          ntn: '1234567-8',
          strn: '32-77-8761-234-56'),
      buyer: const Buyer(
          contact: '0300 1234567', ntn: '7654321-0', cnic: '42101-1234567-1', creditLimit: 50000),
      booker: 'someone.with.a.long.address@example.com',
    );
  });

  test('item numbers up to 999 stay on one line', () {
    final pdf = PdfDocument();
    final font = pw.Font.helvetica().getFont(pw.Context(document: pdf));
    // The widest number, at the size the goods are printed in, and the padding on both sides.
    expect(font.stringMetrics('999').advanceWidth * 9 + 10, lessThan(invoiceNumberColumn));
    expect(font.stringMetrics('10').advanceWidth * 9 + 10, greaterThan(20)); // why 20 was too narrow
  });
}
