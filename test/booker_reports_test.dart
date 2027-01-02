// A booker's own DSR and load sheet: worked out from the day's invoices, and read back as saved.
import 'package:an_agency/features/dsr/data/dsr_data.dart';
import 'package:an_agency/features/dsr/data/saved_reports.dart';
import 'package:an_agency/features/load_sheets/data/load_sheet_data.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter_test/flutter_test.dart';

final _invoices = <String, Map<String, dynamic>>{
  'b': {
    'invoiceNumber': '10',
    'customer': 'Bilal Store',
    'total': 200,
    'grandTotal': 180,
    'items': [
      {'Product Name': 'Soap', 'QTY': '4', 'BNS': '0.5', 'Gross Total': '200'},
    ],
  },
  'a': {
    'invoiceNumber': '9',
    'customer': 'Ali Store',
    'total': 350, // no grandTotal: no discount
    'items': [
      {'Product Name': 'Soap', 'QTY': '3', 'returnQty': 1, 'BNS': '1', 'Gross Total': '150'},
      {'Product Name': 'Soap', 'QTY': '2', 'Gross Total': '100'}, // the same product twice
      {'Product Name': 'Salt', 'QTY': '10', 'FOC': '2', 'Gross Total': '100'},
      {'Product Name': '', 'QTY': '7', 'Gross Total': '700'}, // an empty line
    ],
  },
};

void main() {
  test('DSR: one row per invoice in number order, with returns and bonus shown beside what was sold', () {
    final rows = buildDsrRows(_invoices, {'a': 'Saddar'});
    expect([for (final r in rows) r.invoiceNumber], ['9', '10']);
    expect(rows.first.productQty, {'Soap': 5, 'Salt': 10});
    expect(rows.first.returnQty, {'Soap': 1, 'Salt': 0});
    expect(rows.first.bonusQty, {'Soap': 1.0, 'Salt': 2.0});
    expect((rows.first.area, rows.last.area), ('Saddar', ''));
    expect((rows.first.netSale, rows.first.discount), (350.0, 0.0));
    expect((rows.last.totalSale, rows.last.discount, rows.last.netSale), (200.0, 20.0, 180.0));
  });

  test('load sheet: goods added up by product, the total after discounts', () {
    final s = buildLoadSheet(_invoices.values);
    expect([for (final r in s.items) r.toMap()], [
      {'productName': 'Salt', 'qty': 10, 'bns': 2.0, 'amount': 100.0},
      {'productName': 'Soap', 'qty': 9, 'bns': 1.5, 'amount': 450.0},
    ]);
    expect(s.totals.toMap(), {'sumQty': 19, 'sumBns': 3.5, 'sumAmount': 530.0, 'uniqueProducts': 2});
  });

  test('saved reports read back the same, and old ones with parts missing still open', () {
    final at = Timestamp(1000, 0);
    final dsr = InvoiceDsrReport(dateStr: '2027-01-02', generatedAt: at, rows: buildDsrRows(_invoices, const {}), userId: 'u', userEmail: 'e');
    expect(InvoiceDsrReport.fromFirestore(dsr.toFirestore()).toFirestore(), dsr.toFirestore());
    expect(InvoiceDsrReport.fromSaved(dsr.toFirestore()).toFirestore(), dsr.toFirestore());

    final goods = buildLoadSheet(_invoices.values);
    final sheet = LoadSheet(dateStr: '2027-01-02', generatedAt: at, userId: 'u', userEmail: 'e', items: goods.items, totals: goods.totals, areas: 'Saddar');
    expect(LoadSheet.fromFirestore(sheet.toFirestore()).toFirestore(), sheet.toFirestore());

    final old = InvoiceDsrReport.fromSaved({
      'rows': [
        {'netSale': 5},
      ],
    });
    expect((old.dateStr, old.userEmail, old.rows.single.customer, old.rows.single.netSale), ('', null, 'N/A', 5.0));
  });

  test('a report\'s day, as saved and as invoices write it', () {
    expect((reportDay(DateTime(2027, 1, 2)), salesDayText(DateTime(2027, 1, 2))), ('2027-01-02', '02-01-2027'));
  });
}
