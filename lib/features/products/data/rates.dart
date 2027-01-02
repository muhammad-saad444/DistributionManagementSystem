// Fixed DP and TP: the company's own rates. DP is what the distributor pays for a unit, TP what shops
// pay. A product set this way ("pricing": "dp") keeps every rate it has had in `rates`, each with the
// day it started, so a sale is always priced and costed at the rate of its own day:
//   rates: [{from: '', dp: 95, tp: 105, was: true}, {from: '2027-01-10', dp: 100, tp: 110, b2b: 0, b2c: 0}]
// An empty `from` means "from the beginning". `was` marks what the product cost before it was given a
// fixed DP: it keeps older months' profit as it was, and bills from then aren't compared with a DP.
// dbPrice, b2bPrice, retailPrice and dpPrice hold the rate in force when the product was last saved.

num _n(dynamic v) => v is num ? v : num.tryParse((v ?? '').toString().trim()) ?? 0;

/// A day as saved in a rate: 2027-01-10 (sorts as text).
String rateDay(DateTime d) =>
    '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

class ProductRate {
  final String from; // the first day it applies; '' from the beginning
  final num dp;
  final num tp;
  final num b2b; // 0 = sells at TP
  final num b2c;
  final bool was; // the cost before the product had a fixed DP
  const ProductRate({this.from = '', required this.dp, required this.tp, this.b2b = 0, this.b2c = 0, this.was = false});

  factory ProductRate.fromMap(Map m) => ProductRate(
        from: (m['from'] ?? '').toString(),
        dp: _n(m['dp']),
        tp: _n(m['tp']),
        b2b: _n(m['b2b']),
        b2c: _n(m['b2c']),
        was: m['was'] == true,
      );

  Map<String, dynamic> toMap() => {'from': from, 'dp': dp, 'tp': tp, 'b2b': b2b, 'b2c': b2c, if (was) 'was': true};

  DateTime? get fromDate => DateTime.tryParse(from);

  num priceFor(String tier) => switch (tier) { 'b2b' when b2b > 0 => b2b, 'b2c' when b2c > 0 => b2c, _ => tp };

  bool sameAs(ProductRate o) => !was && !o.was && dp == o.dp && tp == o.tp && b2b == o.b2b && b2c == o.b2c;
}

bool hasFixedDp(Map<String, dynamic>? product) => product?['pricing'] == 'dp';

/// Every rate saved on a product, oldest first.
List<ProductRate> ratesOf(Map<String, dynamic>? product) => [
      for (final r in (product?['rates'] as List? ?? const [])) if (r is Map) ProductRate.fromMap(r),
    ]..sort((a, b) => a.from.compareTo(b.from));

/// The rate for [day]: the last one that had started, or the first one for days before any.
ProductRate? rateOn(List<ProductRate> rates, DateTime day) {
  if (rates.isEmpty) return null;
  final d = rateDay(day);
  var found = rates.first;
  for (final r in rates) {
    if (r.from.compareTo(d) <= 0) found = r;
  }
  return found;
}

/// The fixed DP in force on [day], or null when the product had none yet.
num? dpInForce(List<ProductRate> rates, DateTime day) {
  final r = rateOn(rates, day);
  return r == null || r.was || r.from.compareTo(rateDay(day)) > 0 ? null : r.dp;
}

/// The product fields for these rates, with the prices in force on [today].
Map<String, dynamic> rateFields(List<ProductRate> rates, DateTime today) {
  final now = rateOn(rates, today)!;
  return {
    'pricing': 'dp',
    'rates': [for (final r in rates) r.toMap()],
    'dpPrice': now.dp,
    'dbPrice': now.tp,
    'b2bPrice': now.b2b,
    'retailPrice': now.b2c,
  };
}

/// [rates] with [add] in them; a rate that started on the same day is replaced. [before] is the
/// product as saved until now (null for a new one): when it gets its first fixed DP from a given day,
/// what it cost and sold for until then is kept for the days before.
List<ProductRate> addRate(List<ProductRate> rates, ProductRate add, {Map<String, dynamic>? before}) {
  final list = [...rates];
  if (list.isEmpty && before != null && add.from.isNotEmpty) {
    final cost = _n(before['costPrice']);
    final tp = _n(before['dbPrice'] ?? before['dbPrie']);
    if (cost > 0 || tp > 0) {
      list.add(ProductRate(dp: cost, tp: tp, b2b: _n(before['b2bPrice']), b2c: _n(before['retailPrice']), was: true));
    }
  }
  return [for (final r in list) if (r.from != add.from) r, add]..sort((a, b) => a.from.compareTo(b.from));
}
