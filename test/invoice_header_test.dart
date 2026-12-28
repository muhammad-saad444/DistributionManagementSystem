// The top of a printed invoice (lib/invoices/invoice_pdf.dart).
import 'dart:io';

import 'package:an_agency/invoices/company_profile.dart';
import 'package:an_agency/invoices/invoice_pdf.dart';
import 'package:an_agency/invoices/invoice_tax.dart';
import 'package:flutter_test/flutter_test.dart';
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

  test('prints with only a shop name and area', () => prints('plain', invoice, profile));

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
          address: 'Shop 4, Main Bazaar near Jama Masjid, Block 8', contact: '0300 1234567', ntn: '7654321-0', cnic: '42101-1234567-1', creditLimit: 50000),
      booker: 'someone.with.a.long.address@example.com',
    );
  });
}
