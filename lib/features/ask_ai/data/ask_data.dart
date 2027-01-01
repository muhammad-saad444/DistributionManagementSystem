// "Ask depotOS AI": what can be asked, and the answers.
//
// The AI only turns the user's words into an [AskQuery] (which report, which days). Every figure is
// then worked out here from the company's own records, so the AI never does the sums and never sees
// them. Only suggestions for the business are written by the AI (ask_advice.dart).
import 'package:intl/intl.dart';

import 'package:an_agency/features/dashboard/data/dashboard_data.dart';

enum AskTopic { sales, dues, stopped, products, bookers, advice }

enum AskPeriod { today, yesterday, thisWeek, lastWeek, thisMonth, lastMonth }

class AskQuery {
  final AskTopic topic;
  final AskPeriod period; // sales, products and bookers
  final int days; // stopped: no order for this many days
  final bool slowest; // products: slowest sellers first
  const AskQuery(this.topic, {this.period = AskPeriod.thisMonth, this.days = 30, this.slowest = false});
}

/// Turns a question into a query; null when it isn't something that can be answered yet.
typedef Understand = Future<AskQuery?> Function(String question);

class AskShop {
  final String name;
  final String area;
  const AskShop(this.name, {this.area = ''});
}

/// The records the answers come from.
class AskBusiness {
  final DateTime now;
  final List<DashInvoice> invoices;
  final List<DashEntry> entries;
  final List<AskShop> shops;
  final List<String> products;
  final Map<String, String> bookers; // user id → name
  const AskBusiness({
    required this.now,
    required this.invoices,
    required this.entries,
    required this.shops,
    required this.products,
    required this.bookers,
  });
}

class AskRow {
  final String title;
  final String sub;
  final String value;
  final double share; // 0..1, of the biggest row; the length of its bar
  const AskRow(this.title, this.value, {this.sub = '', this.share = 0});
}

/// One suggestion: what to do, why, and the first step.
class AskPoint {
  final String title;
  final String why;
  final String action;
  const AskPoint(this.title, this.why, this.action);
}

/// Suggestions for the business; null when there is nothing to suggest.
typedef Advise = Future<AskAnswer?> Function(String question);

class AskAnswer {
  final String headline;
  final String detail;
  final List<AskRow> rows;
  final List<AskPoint> points;
  final String basis; // what was counted, in the user's words
  final List<String> next; // questions that follow on
  const AskAnswer(this.headline, {this.detail = '', this.rows = const [], this.points = const [], this.basis = '', this.next = const []});
}

const askForAdvice = 'How can I grow my business?';

const askExamples = [
  'How are sales this month?',
  'Which shops owe the most?',
  'Which shops stopped ordering?',
  'What are the best selling products?',
  'How is each booker doing this week?',
];

final _money = NumberFormat('#,##0');
final _dayMonth = DateFormat('d MMM');
String _rs(num v) => 'Rs ${_money.format(v.round())}';
String _count(int n, String one, [String? many]) => '${_money.format(n)} ${n == 1 ? one : many ?? '${one}s'}';
DateTime _day(DateTime t) => DateTime(t.year, t.month, t.day);
num _n(dynamic v) => v is num ? v : num.tryParse((v ?? '').toString().trim()) ?? 0;

/// First and last day, both included.
class DaySpan {
  final DateTime from, to;
  const DaySpan(this.from, this.to);
  bool has(DateTime t) => !_day(t).isBefore(from) && !_day(t).isAfter(to);
  String get label => from == to ? _dayMonth.format(from) : '${_dayMonth.format(from)} – ${_dayMonth.format(to)}';
}

/// The days of [p], and the days to compare them with (the same number of days one step earlier).
(DaySpan, DaySpan) spansOf(AskPeriod p, DateTime now) {
  final t = _day(now);
  DateTime back(DateTime d, int days) => DateTime(d.year, d.month, d.day - days);
  final monday = back(t, t.weekday - 1);
  final first = DateTime(t.year, t.month);
  final prevFirst = DateTime(t.year, t.month - 1), prevLast = DateTime(t.year, t.month, 0);
  switch (p) {
    case AskPeriod.today:
      return (DaySpan(t, t), DaySpan(back(t, 1), back(t, 1)));
    case AskPeriod.yesterday:
      return (DaySpan(back(t, 1), back(t, 1)), DaySpan(back(t, 2), back(t, 2)));
    case AskPeriod.thisWeek:
      return (DaySpan(monday, t), DaySpan(back(monday, 7), back(t, 7)));
    case AskPeriod.lastWeek:
      return (DaySpan(back(monday, 7), back(monday, 1)), DaySpan(back(monday, 14), back(monday, 8)));
    case AskPeriod.thisMonth:
      final same = DateTime(t.year, t.month - 1, t.day);
      return (DaySpan(first, t), DaySpan(prevFirst, same.isAfter(prevLast) ? prevLast : same));
    case AskPeriod.lastMonth:
      return (DaySpan(prevFirst, prevLast), DaySpan(DateTime(t.year, t.month - 2), DateTime(t.year, t.month - 1, 0)));
  }
}

const _periodName = {
  AskPeriod.today: 'today',
  AskPeriod.yesterday: 'yesterday',
  AskPeriod.thisWeek: 'this week',
  AskPeriod.lastWeek: 'last week',
  AskPeriod.thisMonth: 'this month',
  AskPeriod.lastMonth: 'last month',
};

AskAnswer answer(AskQuery q, AskBusiness b) => switch (q.topic) {
      AskTopic.sales => _sales(q, b),
      AskTopic.dues => _dues(b),
      AskTopic.stopped => _stopped(q, b),
      AskTopic.products => _products(q, b),
      AskTopic.bookers => _bookers(q, b),
      AskTopic.advice => throw ArgumentError('advice is asked for, not worked out'),
    };

AskAnswer _sales(AskQuery q, AskBusiness b) {
  final (span, before) = spansOf(q.period, b.now);
  double sold = 0, soldBefore = 0, recovered = 0;
  var count = 0;
  final areas = <String, double>{};
  for (final i in b.invoices) {
    if (span.has(i.date)) {
      sold += i.amount;
      count++;
      final a = i.area.trim().isEmpty ? 'No area' : i.area.trim();
      areas[a] = (areas[a] ?? 0) + i.amount;
    } else if (before.has(i.date)) {
      soldBefore += i.amount;
    }
  }
  for (final e in b.entries) {
    if (e.payment && span.has(e.date)) recovered += e.amount;
  }
  final name = _periodName[q.period]!;
  var change = '';
  if (soldBefore > 0) {
    final pct = ((sold - soldBefore) / soldBefore * 100).round();
    final than = '${before.label} (${_rs(soldBefore)})';
    change = pct == 0 ? ' About the same as $than.' : ' ${pct.abs()}% ${pct > 0 ? 'more' : 'less'} than $than.';
  }
  final top = areas.entries.toList()..sort((x, y) => y.value.compareTo(x.value));
  return AskAnswer(
    count == 0 ? 'No sales $name' : '${_rs(sold)} sold $name',
    detail: '${_count(count, 'invoice')}${b.entries.isEmpty ? '' : ', ${_rs(recovered)} recovered'}.$change',
    rows: [for (final a in top.take(5)) AskRow(a.key, _rs(a.value), share: a.value / top.first.value)],
    basis: 'Invoices dated ${span.label}, after discount${top.isEmpty ? '' : ', by area'}.',
    next: ['How is each booker doing $name?', 'Which shops owe the most?'],
  );
}

AskAnswer _dues(AskBusiness b) {
  // The dashboard's own arithmetic, so both always show the same balances.
  final s = DashboardStats.compute(now: b.now, invoices: b.invoices, entries: b.entries, bookerNames: b.bookers);
  const next = ['Which shops stopped ordering?', 'How are sales this month?'];
  if (s.topDues.isEmpty) return const AskAnswer('No shop owes anything', basis: 'All invoices, less all payments.', next: next);
  return AskAnswer(
    '${_rs(s.outstanding)} owed by ${_count(s.shopsOwing, 'shop')}',
    detail: s.overdueAmount < 0.5
        ? 'Nothing is more than 30 days old.'
        : '${_rs(s.overdueAmount)} of it is more than 30 days old.',
    rows: [
      for (final d in s.topDues)
        AskRow(d.customer, _rs(d.balance),
            sub: [if (d.booker.isNotEmpty) d.booker, if (d.oldestOpenDays > 0) 'oldest unpaid ${_count(d.oldestOpenDays, 'day')}'].join(' · '),
            share: d.balance / s.topDues.first.balance),
    ],
    basis: 'All invoices, less all payments, up to today.${s.shopsOwing > s.topDues.length ? ' Biggest ${s.topDues.length} shown.' : ''}',
    next: next,
  );
}

AskAnswer _stopped(AskQuery q, AskBusiness b) {
  // Shops go by name on invoices. Where two shops share a name, the area tells them apart.
  String low(String s) => s.trim().toLowerCase();
  final shops = <String, AskShop>{for (final s in b.shops) if (low(s.name).isNotEmpty) '${low(s.name)}\u0000${low(s.area)}': s}.values.toList();
  final seen = <String>{}, shared = <String>{};
  for (final s in shops) {
    if (!seen.add(low(s.name))) shared.add(low(s.name));
  }
  String key(String name, String area) => shared.contains(low(name)) ? '${low(name)}\u0000${low(area)}' : low(name);
  final last = <String, DateTime>{};
  final total = <String, double>{};
  for (final i in b.invoices) {
    final shop = key(i.customer, i.area);
    if (last[shop] == null || i.date.isAfter(last[shop]!)) last[shop] = i.date;
    total[shop] = (total[shop] ?? 0) + i.amount;
  }
  final today = DateTime.utc(b.now.year, b.now.month, b.now.day);
  final quiet = <(AskShop, int)>[];
  var never = 0;
  for (final s in shops) {
    final d = last[key(s.name, s.area)];
    if (d == null) {
      never++;
      continue;
    }
    final days = today.difference(DateTime.utc(d.year, d.month, d.day)).inDays;
    if (days >= q.days) quiet.add((s, days));
  }
  // The shops worth most to win back come first.
  double worth((AskShop, int) x) => total[key(x.$1.name, x.$1.area)] ?? 0;
  quiet.sort((x, y) => worth(y).compareTo(worth(x)));
  final days = _count(q.days, 'day');
  return AskAnswer(
    quiet.isEmpty ? 'Every shop ordered in the last $days' : '${_count(quiet.length, 'shop')} with no order for $days or more',
    detail: never == 0 ? '' : '${_count(never, 'more shop', 'more shops')} never ordered.',
    rows: [
      for (final x in quiet.take(8))
        AskRow(x.$1.name, '${_count(x.$2, 'day')} ago', sub: [if (x.$1.area.isNotEmpty) x.$1.area, 'bought ${_rs(worth(x))} before'].join(' · ')),
    ],
    basis: 'Shops that ordered before, biggest buyers first.${quiet.length > 8 ? ' First 8 shown.' : ''}',
    next: [if (q.days != 60) 'Which shops have not ordered for 60 days?', 'Which shops owe the most?'],
  );
}

AskAnswer _products(AskQuery q, AskBusiness b) {
  final (span, _) = spansOf(q.period, b.now);
  final value = {for (final p in b.products) p.trim(): 0.0};
  final units = <String, num>{};
  for (final i in b.invoices.where((i) => span.has(i.date))) {
    for (final it in i.items) {
      final name = (it['Product Name'] ?? it['productName'] ?? '').toString().trim();
      if (name.isEmpty) continue;
      final qty = _n(it['QTY'] ?? it['qty']) - _n(it['returnQty'] ?? it['returnedQty']);
      value[name] = (value[name] ?? 0) + qty * _n(it['TP']);
      units[name] = (units[name] ?? 0) + qty;
    }
  }
  final name = _periodName[q.period]!;
  final unsold = value.values.where((v) => v <= 0).length;
  final list = value.entries.where((e) => q.slowest || e.value > 0).toList()
    ..sort((x, y) => q.slowest ? x.value.compareTo(y.value) : y.value.compareTo(x.value));
  final shown = list.take(5).toList();
  final next = [q.slowest ? 'What are the best selling products?' : 'Which products are slowest?', 'How are sales $name?'];
  if (shown.isEmpty || unsold == value.length) {
    return AskAnswer('No products sold $name', basis: 'Invoices dated ${span.label}.', next: next);
  }
  final most = shown.map((e) => e.value).reduce((x, y) => x > y ? x : y);
  return AskAnswer(
    q.slowest ? '${shown.first.key} is the slowest $name' : '${shown.first.key} sold the most $name',
    detail: unsold == 0 ? '' : '${_count(unsold, 'product')} did not sell at all.',
    rows: [
      for (final e in shown)
        AskRow(e.key, _rs(e.value), sub: '${_count((units[e.key] ?? 0).round(), 'unit')} sold', share: most <= 0 ? 0 : (e.value / most).clamp(0, 1).toDouble()),
    ],
    basis: 'Invoices dated ${span.label}, less returns, before discount.',
    next: next,
  );
}

AskAnswer _bookers(AskQuery q, AskBusiness b) {
  final (span, _) = spansOf(q.period, b.now);
  final list = {for (final e in b.bookers.entries) e.key: BookerDay(e.key, e.value)};
  BookerDay of(String id) => list.putIfAbsent(id, () => BookerDay(id, 'Unknown booker'));
  for (final i in b.invoices.where((i) => span.has(i.date))) {
    of(i.userId)
      ..sales += i.amount
      ..invoices += 1;
  }
  for (final e in b.entries.where((e) => e.payment && span.has(e.date))) {
    of(e.userId).recovered += e.amount;
  }
  final best = list.values.toList()..sort((x, y) => y.sales.compareTo(x.sales));
  final name = _periodName[q.period]!;
  final top = best.isEmpty ? 0.0 : best.first.sales;
  return AskAnswer(
    top <= 0 ? 'No booker has sales $name' : '${best.first.name} sold the most $name',
    detail: '${best.where((x) => x.invoices > 0).length} of ${_count(best.length, 'booker')} made invoices.',
    rows: [
      for (final x in best)
        AskRow(x.name, _rs(x.sales),
            sub: '${_count(x.invoices, 'invoice')}${b.entries.isEmpty ? '' : ' · ${_rs(x.recovered)} recovered'}', share: top <= 0 ? 0 : (x.sales / top).clamp(0, 1).toDouble()),
    ],
    basis: 'Invoices and payments dated ${span.label}.',
    next: ['How are sales $name?', 'Which shops owe the most?'],
  );
}
