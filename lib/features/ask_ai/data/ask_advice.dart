// Business suggestions: the app works out what the company's history shows, Claude suggests what to
// do about it. Shops, areas, bookers and products are sent as codes ("Shop-3"), never by name; the
// names go back in here. Records that look wrong are left out, and the user is told.
import 'dart:math';

import 'package:intl/intl.dart';

import 'package:an_agency/features/dashboard/data/dashboard_data.dart';
import 'package:an_agency/features/ask_ai/data/ask_data.dart';

/// What is sent, the names behind its codes, and what was left out of it.
class AdviceFacts {
  final Map<String, Object?> facts;
  final Map<String, String> names; // code → name
  final List<String> leftOut; // in the user's words
  const AdviceFacts(this.facts, this.names, this.leftOut);
}

final _testName = RegExp(r'\btest(ing)?\b', caseSensitive: false);
num _n(dynamic v) => v is num ? v : num.tryParse((v ?? '').toString().trim()) ?? 0;
DateTime _day(DateTime t) => DateTime.utc(t.year, t.month, t.day);
int _pct(double now, double before) => ((now - before) / before * 100).round();

/// Null when there is too little history to advise on. [dues]: the company keeps a khata.
AdviceFacts? adviceFacts(AskBusiness b, {bool dues = true}) {
  final names = <String, String>{}, codes = <String, String>{};
  String code(String kind, String name) => codes.putIfAbsent('$kind\u0000${name.trim().toLowerCase()}', () {
        final c = '$kind-${names.keys.where((k) => k.startsWith('$kind-')).length + 1}';
        names[c] = name.trim();
        return c;
      });
  final leftOut = <String>[];
  final today = _day(b.now);
  int ago(DateTime d) => today.difference(_day(d)).inDays;

  // Test shops, and invoices a hundred times the usual size (a slip in a price or quantity).
  final real = b.invoices.where((i) => ago(i.date) >= 0 && i.amount > 0 && !_testName.hasMatch(i.customer)).toList();
  if (real.length < b.invoices.where((i) => ago(i.date) >= 0 && i.amount > 0).length) leftOut.add('test shops');
  if (real.length < 10) return null;
  final sizes = [for (final i in real) i.amount]..sort();
  final huge = sizes[sizes.length ~/ 2] * 100;
  final odd = real.where((i) => i.amount > huge).length;
  if (odd > 0) leftOut.add('$odd ${odd == 1 ? 'invoice' : 'invoices'} far too big to be right');
  final invoices = real.where((i) => i.amount <= huge).toList();
  final oddShops = {for (final i in real) if (i.amount > huge) i.customer.trim().toLowerCase()};
  final entries = b.entries.where((e) => ago(e.date) >= 0 && !_testName.hasMatch(e.customer) && !oddShops.contains(e.customer.trim().toLowerCase())).toList();

  bool recent(DateTime d) => ago(d) < 30;
  bool before(DateTime d) => ago(d) >= 30 && ago(d) < 60;
  /// Sales of the last 30 days and the 30 before, by whatever [of] says.
  Map<String, List<double>> two(Iterable<(String, double)> Function(DashInvoice) of) {
    final m = <String, List<double>>{};
    for (final i in invoices) {
      if (!recent(i.date) && !before(i.date)) continue;
      for (final (name, v) in of(i)) {
        if (name.trim().isEmpty) continue;
        m.putIfAbsent(name.trim(), () => [0, 0])[recent(i.date) ? 0 : 1] += v;
      }
    }
    return m;
  }

  Map<String, Object?> line(String kind, String name, List<double> v) => {
        'name': code(kind, name),
        'last_30_days': v[0].round(),
        'the_30_days_before': v[1].round(),
        if (v[1] > 0) 'change_percent': _pct(v[0], v[1]),
      };
  List<MapEntry<String, List<double>>> biggest(Map<String, List<double>> m, int n) =>
      (m.entries.toList()..sort((x, y) => (y.value[0] + y.value[1]).compareTo(x.value[0] + x.value[1]))).take(n).toList();
  List<MapEntry<String, List<double>>> falling(Map<String, List<double>> m, int n) =>
      (m.entries.where((e) => e.value[0] < e.value[1]).toList()..sort((x, y) => (x.value[0] - x.value[1]).compareTo(y.value[0] - y.value[1]))).take(n).toList();

  final first = invoices.map((i) => i.date).reduce((x, y) => x.isBefore(y) ? x : y);
  final months = <Map<String, Object?>>[];
  for (var k = 5; k >= 0; k--) {
    final m = DateTime(b.now.year, b.now.month - k);
    if (DateTime(first.year, first.month).isAfter(m)) continue;
    final of = invoices.where((i) => i.date.year == m.year && i.date.month == m.month);
    months.add({
      'month': '${m.year}-${m.month.toString().padLeft(2, '0')}',
      if (k == 0) 'days_so_far': b.now.day,
      'sales': of.fold<double>(0, (t, i) => t + i.amount).round(),
      'invoices': of.length,
      'shops_that_bought': {for (final i in of) i.customer.trim().toLowerCase()}.length,
    });
  }

  double total(bool Function(DateTime) when) => invoices.where((i) => when(i.date)).fold(0, (t, i) => t + i.amount);
  final sold = total(recent), soldBefore = total(before);
  final byShop = two((i) => [(i.customer, i.amount)]);
  final last = <String, DateTime>{}, worth = <String, double>{}, shopName = <String, String>{};
  for (final i in invoices) {
    final s = i.customer.trim().toLowerCase();
    if (s.isEmpty) continue;
    shopName[s] = i.customer;
    if (last[s] == null || i.date.isAfter(last[s]!)) last[s] = i.date;
    worth[s] = (worth[s] ?? 0) + i.amount;
  }
  final quiet = last.keys.where((s) => !recent(last[s]!)).toList()..sort((x, y) => worth[y]!.compareTo(worth[x]!));
  final buying = byShop.values.map((v) => v[0]).where((v) => v > 0).toList()..sort((x, y) => y.compareTo(x));
  final byArea = two((i) => [(i.area, i.amount)]);
  final byProduct = two((i) => [
        for (final it in i.items)
          (
            (it['Product Name'] ?? it['productName'] ?? '').toString(),
            ((_n(it['QTY'] ?? it['qty']) - _n(it['returnQty'] ?? it['returnedQty'])) * _n(it['TP'])).toDouble(),
          ),
      ]);
  final byBooker = two((i) => [(b.bookers[i.userId] ?? '', i.amount)]);
  final visits = <String, Set<String>>{};
  for (final i in invoices.where((i) => recent(i.date))) {
    visits.putIfAbsent((b.bookers[i.userId] ?? '').trim(), () => {}).add(i.customer.trim().toLowerCase());
  }
  final unsold = b.products.where((p) => (byProduct[p.trim()]?[0] ?? 0) <= 0).toList();

  Map<String, Object?>? owed;
  if (dues) {
    final paid = entries.where((e) => e.payment && ago(e.date) < 90).fold<double>(0, (t, e) => t + e.amount);
    // Hardly any payments entered: the shops may well have paid, so what they owe isn't known.
    if (paid < total((d) => ago(d) < 90) * .1) {
      leftOut.add('money owed, as few payments are entered');
    } else {
      final s = DashboardStats.compute(now: b.now, invoices: invoices, entries: entries, bookerNames: b.bookers);
      owed = {
        'total': s.outstanding.round(),
        'shops_owing': s.shopsOwing,
        'older_than_30_days': s.overdueAmount.round(),
        'biggest': [
          for (final d in s.topDues) {'name': code('Shop', d.customer), 'owes': d.balance.round(), 'oldest_unpaid_days': d.oldestOpenDays},
        ],
      };
    }
  }

  return AdviceFacts({
    'currency': 'Rs',
    'history_starts': '${first.year}-${first.month.toString().padLeft(2, '0')}',
    'last_30_days': {'sales': sold.round(), if (soldBefore > 0) 'change_percent': _pct(sold, soldBefore)},
    'the_30_days_before': {'sales': soldBefore.round()},
    'months': months,
    'shops': {
      'bought_in_last_30_days': buying.length,
      if (sold > 0) 'share_of_sales_from_5_biggest_percent': (buying.take(5).fold<double>(0, (t, v) => t + v) / sold * 100).round(),
      'stopped_buying': quiet.length,
      'biggest_that_stopped': [
        for (final s in quiet.take(6)) {'name': code('Shop', shopName[s]!), 'bought_before': worth[s]!.round(), 'days_since_last_order': ago(last[s]!)},
      ],
      'buying_less': [for (final e in falling(byShop, 5).where((e) => e.value[0] > 0)) line('Shop', e.key, e.value)],
    },
    'areas': [for (final e in biggest(byArea, 8)) line('Area', e.key, e.value)],
    'products': {
      'best_sellers': [for (final e in biggest(byProduct, 6)) line('Product', e.key, e.value)],
      'falling': [for (final e in falling(byProduct, 5)) line('Product', e.key, e.value)],
      'on_sale': b.products.length,
      'not_sold_in_last_30_days': unsold.length,
    },
    'bookers': [
      for (final e in biggest(byBooker, 10)) {...line('Booker', e.key, e.value), 'shops_sold_to_in_last_30_days': visits[e.key]?.length ?? 0},
    ],
    'money_owed': ?owed,
  }, names, leftOut);
}

/// Claude's [reply] with the real names, less any suggestion that rests on a figure it wasn't given.
AskAnswer adviceAnswer(Map<String, dynamic> reply, AdviceFacts f) {
  final money = NumberFormat('#,##0');
  // Commas in the amounts first: a name may have a number of its own.
  String named(Object? s) => (s as String)
      .trim()
      .replaceAllMapped(RegExp(r'(?<![\d,.-])\d{5,12}(?![\d,.]*\d)'), (m) => money.format(int.parse(m[0]!)))
      .replaceAllMapped(RegExp(r'\b(Shop|Area|Product|Booker)-\d+\b'), (m) => f.names[m[0]] ?? 'one of your ${m[1]!.toLowerCase()}s');
  final known = <double>{};
  void collect(Object? v) {
    if (v is num) known.add(v.abs().toDouble());
    if (v is Map) v.values.forEach(collect);
    if (v is Iterable) v.forEach(collect);
  }

  collect(f.facts);
  // Checked before the names go in: a name may have a number of its own.
  bool given(String s) => RegExp(r'\d[\d,]*(\.\d+)?').allMatches(s).every((m) {
        final n = double.parse(m[0]!.replaceAll(',', ''));
        return n < 1000 || known.any((k) => (k - n).abs() <= max(1, k * .01)) || (n >= 2000 && n < 2100);
      });
  final points = [
    for (final p in (reply['suggestions'] as List).cast<Map<String, dynamic>>())
      if (given('${p['title']} ${p['why']}')) AskPoint(named(p['title']), named(p['why']), named(p['action'])),
  ];
  if (points.isEmpty) throw const FormatException('no suggestion rests on the figures');
  final summary = reply['summary'] as String;
  return AskAnswer(
    'Suggestions for your business',
    detail: given(summary) ? named(summary) : '',
    points: points,
    basis: "Written by AI from your sales history${f.leftOut.isEmpty ? '' : ', leaving out ${f.leftOut.join(', ')}'}. "
        "It can be wrong and doesn't know your costs, so check before you act.",
    next: const ['Which shops stopped ordering?', 'Which products are slowest?', 'How is each booker doing this month?'],
  );
}
