// A made-up distributor for trying "Ask depotOS AI" and for sales demos. No real shop, person or
// figure is in here, and nothing is read from or saved to the database.
import 'dart:math';

import 'package:an_agency/features/dashboard/data/dashboard_data.dart';
import 'package:an_agency/features/ask_ai/data/ask_data.dart';

const _products = {
  'Washing Powder 1kg': 420,
  'Dish Soap 500ml': 260,
  'Bath Soap Pack of 4': 340,
  'Shampoo 200ml': 480,
  'Toothpaste 150g': 290,
  'Black Tea 450g': 760,
  'Cooking Oil 1L': 560,
  'Biscuits Family Pack': 180,
  'Potato Chips Box': 620,
  'Mango Juice 1L': 240,
  'Red Chilli Powder 200g': 230,
  'Basmati Rice 5kg': 1850,
  'Floor Cleaner 1L': 390,
  'Matches Carton': 310,
};
const _bookers = {'b1': 'Booker One', 'b2': 'Booker Two', 'b3': 'Booker Three', 'b4': 'Booker Four'};
const _areas = ['North Market', 'Canal Road', 'Old City', 'Green Town'];
const _first = ['Star', 'City', 'Rose', 'Sunrise', 'Corner', 'Lucky', 'Family', 'Royal', 'Garden', 'Crescent'];
const _second = ['General Store', 'Mart', 'Traders', 'Super Store'];

AskBusiness sampleBusiness(DateTime now) {
  final r = Random(11);
  final names = _products.keys.toList();
  final shops = <AskShop>[];
  final invoices = <DashInvoice>[];
  final entries = <DashEntry>[];
  for (var s = 0; s < 40; s++) {
    final shop = AskShop('${_first[s % 10]} ${_second[s ~/ 10]}', area: _areas[s % 4]);
    shops.add(shop);
    if (s == 39) continue; // a new shop, no order yet
    final booker = 'b${s % 4 + 1}';
    final size = 1 + r.nextInt(4); // small shops to big ones
    final stoppedAt = s % 7 == 5 ? 34 + r.nextInt(45) : 0; // some shops went quiet
    final slowPayer = s % 7 == 3;
    final every = 5 + r.nextInt(5);
    for (var ago = 100 - r.nextInt(every); ago >= stoppedAt; ago -= every) {
      final date = DateTime(now.year, now.month, now.day - ago);
      final items = <Map>[];
      final first = r.nextInt(names.length);
      for (var k = 0; k < 3 + size; k++) {
        final p = names[(first + k * 3) % names.length];
        if (p == 'Matches Carton' && ago < 45) continue; // stopped selling
        final qty = (1 + r.nextInt(6)) * size * (p == 'Black Tea 450g' || p == 'Cooking Oil 1L' ? 2 : 1);
        items.add({'Product Name': p, 'QTY': qty, 'TP': _products[p]});
      }
      final amount = items.fold<double>(0, (t, it) => t + (it['QTY'] as int) * (it['TP'] as int));
      invoices.add(DashInvoice(
          id: 'demo-${invoices.length + 1}', date: date, amount: amount, customer: shop.name, userId: booker, area: shop.area, items: items));
      final paidAgo = ago - (slowPayer ? 30 : 4) - r.nextInt(8);
      if (paidAgo >= 0) {
        entries.add(DashEntry(
            date: DateTime(now.year, now.month, now.day - paidAgo), amount: slowPayer ? (amount * .6).roundToDouble() : amount, customer: shop.name, userId: booker));
      }
    }
  }
  return AskBusiness(now: now, invoices: invoices, entries: entries, shops: shops, products: names, bookers: _bookers);
}
