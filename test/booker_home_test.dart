import 'package:an_agency/features/dashboard/screens/booker_dashboard.dart';
import 'package:an_agency/features/khata/data/khata_data.dart';
import 'package:an_agency/features/khata/data/khata_revision.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('the home screen reads from 10 days before the month', () {
    expect(homeFiguresFrom(DateTime(2026, 12, 28, 15)), DateTime(2026, 11, 21));
  });

  test('early in the month it still covers the 7-day chart', () {
    // 2 January: the chart starts on 27 December.
    expect(homeFiguresFrom(DateTime(2027, 1, 2)), DateTime(2026, 12, 17));
    expect(homeFiguresFrom(DateTime(2026, 3, 1)), DateTime(2026, 2, 13));
  });

  test('the credit check finds invoices saved with a space around the shop name', () {
    expect(shopNameSpellings(' Bismillah Store '),
        ['Bismillah Store', 'Bismillah Store ', ' Bismillah Store', ' Bismillah Store ']);
  });

  test('a change to a balance makes kept figures out of date', () {
    final before = khataRevision;
    khataChanged();
    expect(khataRevision, isNot(before));
  });
}
