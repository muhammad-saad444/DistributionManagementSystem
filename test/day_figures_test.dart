// The office's figures for one day: the DSR and load sheet it computes, and the Booker Credit Report.
import 'package:an_agency/features/dsr/data/day_reports.dart';
import 'package:an_agency/features/khata/data/booker_credit_data.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('DSR and load sheet: returns taken off, bonus and discounts counted, rows by invoice number', () {
    final r = buildDayReports({
      'b': {
        'invoiceNumber': '10',
        'customer': 'Bilal Store',
        'total': 200,
        'grandTotal': 180,
        'items': [
          {'Product Name': 'Soap', 'QTY': '4', 'TP': '50', 'BNS': '0.5'},
        ],
      },
      'a': {
        'invoiceNumber': '9',
        'customer': 'Ali Store',
        'total': '300',
        'grandTotal': '300',
        'items': [
          {'Product Name': 'Soap', 'QTY': '5', 'returnQty': 1, 'TP': '50', 'BNS': '1'},
          {'Product Name': 'Salt', 'QTY': '10', 'TP': '10', 'FOC': '2'},
        ],
      },
    }, {'a': 'Saddar', 'b': ''});

    expect([for (final row in r.rows) row['invoiceNumber']], ['9', '10']);
    expect(r.rows.first['productQty'], {'Soap': 4, 'Salt': 10});
    expect(r.rows.first['productBns'], {'Soap': 1.0, 'Salt': 2.0});
    expect(r.rows.first['area'], 'Saddar');
    expect(r.rows.last['discount'], 20.0);
    expect(r.items.firstWhere((i) => i['productName'] == 'Soap'), {'productName': 'Soap', 'qty': 8, 'bns': 1.5, 'amount': 400});
    expect(r.areas, 'Saddar');
    expect(r.totals, {'sumQty': 18, 'sumAmount': 480.0, 'uniqueProducts': 2}); // 500 less the 20 discount
  });

  test('credit report: each booker\'s sales, recoveries and payment, the busiest first', () {
    final rows = buildDayCredit(
      bookers: [
        {'uid': 'u1', 'username': 'One', 'email': '1@x'},
        {'uid': 'u2', 'username': 'Two', 'email': '2@x'},
      ],
      invoices: [
        {'userId': 'u2', 'grandTotal': 500},
        {'userId': 'u2', 'total': '100'}, // no discount saved
        {'userId': 'u1', 'grandTotal': 50},
        {'userId': 'gone', 'grandTotal': 999},
      ],
      credits: [
        {'userId': 'u2', 'amountReceived': '250'},
      ],
      entries: [
        {'userId': 'u1', 'type': 'payment', 'amount': 30},
        {'userId': 'u1', 'type': 'udhaar', 'amount': 1000},
      ],
      recoveries: [
        {'userId': 'u1', 'amountPaid': 5},
      ],
    );
    expect([for (final r in rows) r['userId']], ['u2', 'u1']);
    expect(rows.first, {
      'userId': 'u2', 'username': 'Two', 'email': '2@x', //
      'totalSale': 600.0, 'recovered': 0.0, 'amountReceived': 250.0, 'balance': 350.0, 'marketDue': 0.0, 'shopsOwing': 0,
    });
    expect(rows.last['recovered'], 35.0);
  });

  test('shop ledger: a shop is one row whatever its capitals, with only that day\'s payments', () {
    final rows = buildShopLedger(
      date: DateTime(2026, 12, 5, 15),
      invoices: [
        {'customer': 'Ali Store ', 'area': 'Saddar', 'grandTotal': 300},
        {'customer': 'ALI STORE', 'grandTotal': '200'},
        {'customer': 'Bilal', 'grandTotal': 80},
      ],
      recoveries: [
        {'customerName': 'ali store', 'amountPaid': 50},
      ],
      entries: [
        {'customer': 'Ali Store', 'type': 'payment', 'amount': 100, 'date': Timestamp.fromDate(DateTime(2026, 12, 5))},
        {'customer': 'Ali Store', 'type': 'payment', 'amount': 70, 'date': Timestamp.fromDate(DateTime(2026, 12, 4))},
        {'customer': 'Bilal', 'type': 'udhaar', 'amount': 40, 'date': Timestamp.fromDate(DateTime(2026, 12, 5))},
      ],
    );
    expect(rows, [
      {'customerName': 'Ali Store', 'area': 'Saddar', 'totalSales': 500.0, 'recovered': 150.0, 'balance': 350.0},
      {'customerName': 'Bilal', 'area': '-', 'totalSales': 80.0, 'recovered': 0.0, 'balance': 80.0},
    ]);
  });
}
