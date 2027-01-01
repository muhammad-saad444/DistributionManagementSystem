// Trade schemes: free-goods offers ("12 + 1": buy 12, get 1 free). Book Order fills the free goods
// (FOC) from the quantity; the booker may give fewer, never more. A scheme can run between two
// dates and for some kinds of shop only (B2B, B2R, B2C).
//
// Schemes are kept on their own, in `schemes` (see [Scheme]): a name, the principal it comes from,
// who pays for the free goods (the principal, or us), the deal, the dates, the kinds of shop, and
// the products it covers. Ended schemes stay as history.
//
// Before that, a scheme was set on the product itself (schemeBuy, schemeFree, schemeFrom, schemeTo,
// schemeTiers). Those still work until they are moved ([moveProductSchemes]).
//
// An invoice line given free goods under a scheme keeps `scheme` (its id) and `schemeFunded`
// ('principal' or 'us'), so claims count only what the principal pays for.
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';

import 'package:an_agency/core/account/account.dart';
import 'package:an_agency/features/audit/data/audit.dart';
import 'package:an_agency/core/providers/shared_lists.dart';

/// The deal itself: buy [buy], get [free] free, between two dates, for some kinds of shop.
class TradeScheme {
  final int buy;
  final int free;
  final DateTime? from; // first day (inclusive)
  final DateTime? to; // last day (inclusive)
  final Set<String> tiers; // empty: all shops
  // When it comes from a saved scheme (empty for one set on the product the old way):
  final String id;
  final String name;
  final String fundedBy; // 'principal' or 'us'

  const TradeScheme({
    required this.buy,
    required this.free,
    this.from,
    this.to,
    this.tiers = const {},
    this.id = '',
    this.name = '',
    this.fundedBy = '',
  });

  static int _int(dynamic v) => (num.tryParse('${v ?? 0}') ?? 0).toInt();
  static DateTime? _date(dynamic v) => v is Timestamp ? v.toDate() : (v is DateTime ? v : null);

  /// The scheme set on the product the old way, or null when it has none.
  static TradeScheme? of(Map<String, dynamic>? product) {
    if (product == null) return null;
    final buy = _int(product['schemeBuy']);
    final free = _int(product['schemeFree']);
    if (buy <= 0 || free <= 0) return null;
    return TradeScheme(
      buy: buy,
      free: free,
      from: _date(product['schemeFrom']),
      to: _date(product['schemeTo']),
      tiers: {for (final t in (product['schemeTiers'] as List? ?? const [])) t.toString()},
    );
  }

  /// The product fields of the old way ([scheme] null: none, which is how a moved scheme is cleared).
  static Map<String, dynamic> fields(TradeScheme? scheme) => {
        'schemeBuy': scheme?.buy ?? 0,
        'schemeFree': scheme?.free ?? 0,
        'schemeFrom': scheme?.from == null ? null : Timestamp.fromDate(scheme!.from!),
        'schemeTo': scheme?.to == null ? null : Timestamp.fromDate(scheme!.to!),
        'schemeTiers': scheme?.tiers.toList() ?? const <String>[],
      };

  String get label => '$buy + $free';

  /// What an invoice line given free goods under it keeps.
  Map<String, String> get lineFields => id.isEmpty ? const {} : {'scheme': id, 'schemeFunded': fundedBy};

  /// Whether a shop of [tier] gets it on [day].
  bool appliesTo(String tier, DateTime day) {
    final d = DateTime(day.year, day.month, day.day);
    if (from != null && d.isBefore(DateTime(from!.year, from!.month, from!.day))) return false;
    if (to != null && d.isAfter(DateTime(to!.year, to!.month, to!.day))) return false;
    return tiers.isEmpty || tiers.contains(tier);
  }

  /// Whether it is running (or starts later) rather than over.
  bool isCurrent(DateTime day) => to == null || !DateTime(day.year, day.month, day.day).isAfter(DateTime(to!.year, to!.month, to!.day));

  /// Free units for [qty] sold: a full [free] for every full [buy].
  int freeFor(num qty) => qty <= 0 ? 0 : (qty ~/ buy) * free;

  /// Free units per unit sold, to choose the better of two schemes.
  double get rate => buy <= 0 ? 0 : free / buy;
}

/// Who pays for a scheme's free goods.
const schemeByPrincipal = 'principal';
const schemeByUs = 'us';

enum SchemeState { upcoming, running, ended }

/// A saved scheme.
class Scheme {
  final String id;
  final String name;
  final String supplierId;
  final String supplierName;
  final String fundedBy; // schemeByPrincipal or schemeByUs
  final int buy;
  final int free;
  final DateTime? from;
  final DateTime? to;
  final Set<String> tiers;
  final List<String> products; // product names
  final String note;

  const Scheme({
    this.id = '',
    required this.name,
    this.supplierId = '',
    this.supplierName = '',
    this.fundedBy = schemeByPrincipal,
    required this.buy,
    required this.free,
    this.from,
    this.to,
    this.tiers = const {},
    this.products = const [],
    this.note = '',
  });

  factory Scheme.fromMap(String id, Map<String, dynamic> m) => Scheme(
        id: id,
        name: '${m['name'] ?? ''}',
        supplierId: '${m['supplierId'] ?? ''}',
        supplierName: '${m['supplierName'] ?? ''}',
        fundedBy: m['fundedBy'] == schemeByUs ? schemeByUs : schemeByPrincipal,
        buy: TradeScheme._int(m['buy']),
        free: TradeScheme._int(m['free']),
        from: TradeScheme._date(m['from']),
        to: TradeScheme._date(m['to']),
        tiers: {for (final t in (m['tiers'] as List? ?? const [])) t.toString()},
        products: [for (final p in (m['products'] as List? ?? const [])) '$p'],
        note: '${m['note'] ?? ''}',
      );

  Map<String, dynamic> toMap() => {
        'name': name,
        'supplierId': supplierId,
        'supplierName': supplierName,
        'fundedBy': fundedBy,
        'buy': buy,
        'free': free,
        'from': from == null ? null : Timestamp.fromDate(from!),
        'to': to == null ? null : Timestamp.fromDate(to!),
        'tiers': tiers.toList(),
        'products': products,
        // For finding the schemes a product is in, whatever its spelling.
        'productKeys': [for (final p in products) p.trim().toLowerCase()],
        'note': note,
      };

  TradeScheme get deal =>
      TradeScheme(buy: buy, free: free, from: from, to: to, tiers: tiers, id: id, name: name, fundedBy: fundedBy);

  String get label => deal.label;
  bool get byPrincipal => fundedBy == schemeByPrincipal;

  bool covers(String productName) {
    final k = productName.trim().toLowerCase();
    return k.isNotEmpty && products.any((p) => p.trim().toLowerCase() == k);
  }

  SchemeState stateOn(DateTime day) {
    final d = DateTime(day.year, day.month, day.day);
    if (from != null && d.isBefore(DateTime(from!.year, from!.month, from!.day))) return SchemeState.upcoming;
    if (to != null && d.isAfter(DateTime(to!.year, to!.month, to!.day))) return SchemeState.ended;
    return SchemeState.running;
  }

  Scheme copyWith({DateTime? to}) => Scheme(
        id: id,
        name: name,
        supplierId: supplierId,
        supplierName: supplierName,
        fundedBy: fundedBy,
        buy: buy,
        free: free,
        from: from,
        to: to ?? this.to,
        tiers: tiers,
        products: products,
        note: note,
      );
}

/// The scheme a line of [productName] gets for a shop of [tier] on [day]: the most generous saved
/// scheme running for it, or else the one set on the product the old way ([product]).
TradeScheme? pickScheme(List<Scheme> schemes, Map<String, dynamic>? product, String tier, DateTime day, {String? productName}) {
  final name = productName ?? '${product?['productName'] ?? ''}';
  TradeScheme? best;
  for (final s in schemes) {
    if (!s.covers(name)) continue;
    final d = s.deal;
    if (!d.appliesTo(tier, day)) continue;
    if (best == null || d.rate > best.rate) best = d;
  }
  if (best != null) return best;
  final old = TradeScheme.of(product);
  return old != null && old.appliesTo(tier, day) ? old : null;
}

// -----------------------------------------------------------------------------
// Reading and saving
// -----------------------------------------------------------------------------

List<Scheme>? _cache;
DateTime? _cacheAt;
String? _cacheCompany;

/// Every saved scheme, kept for two minutes ([fresh] reads again). A company whose rules don't
/// let this person read schemes simply has none.
Future<List<Scheme>> loadSchemes({bool fresh = false}) async {
  final at = _cacheCompany == Account.companyId ? _cacheAt : null;
  if (!fresh && _cache != null && at != null && DateTime.now().difference(at).inMinutes < 2) return _cache!;
  try {
    final snap = await companyCol('schemes').get();
    _cache = [for (final d in snap.docs) Scheme.fromMap(d.id, d.data())];
  } catch (_) {
    _cache = const [];
  }
  _cacheAt = DateTime.now();
  _cacheCompany = Account.companyId;
  return _cache!;
}

/// The schemes read last (empty until [loadSchemes] has run).
List<Scheme> get cachedSchemes => _cacheCompany == Account.companyId ? (_cache ?? const []) : const [];

void _forget() => _cacheAt = null;

Future<void> saveScheme(Scheme s) async {
  final ref = s.id.isEmpty ? companyCol('schemes').doc() : companyCol('schemes').doc(s.id);
  await ref.set({
    ...s.toMap(),
    if (s.id.isEmpty) 'createdAt': FieldValue.serverTimestamp(),
    if (s.id.isEmpty) 'by': Account.user?.display ?? FirebaseAuth.instance.currentUser?.email ?? '',
    'updatedAt': FieldValue.serverTimestamp(),
  }, SetOptions(merge: true));
  _forget();
  await logAudit(
    area: AuditArea.product,
    action: s.id.isEmpty ? AuditAction.create : AuditAction.edit,
    refId: ref.id,
    title: 'Scheme ${s.name} (${s.label})',
    changes: [
      AuditChange('Products', '', '${s.products.length}'),
      AuditChange('Paid by', '', s.byPrincipal ? s.supplierName : 'Us'),
    ],
  );
}

/// Ends [s] today (it stays as history).
Future<void> endScheme(Scheme s) async {
  final now = DateTime.now();
  final yesterday = DateTime(now.year, now.month, now.day - 1);
  // Not started yet: it ends before it starts, so it never runs.
  final end = s.from != null && s.from!.isAfter(yesterday) ? DateTime(s.from!.year, s.from!.month, s.from!.day - 1) : yesterday;
  await companyCol('schemes').doc(s.id).update({'to': Timestamp.fromDate(end), 'updatedAt': FieldValue.serverTimestamp()});
  _forget();
  await logAudit(area: AuditArea.product, action: AuditAction.edit, refId: s.id, title: 'Scheme ${s.name} ended');
}

Future<void> deleteScheme(Scheme s) async {
  await companyCol('schemes').doc(s.id).delete();
  _forget();
  await logAudit(area: AuditArea.product, action: AuditAction.delete, refId: s.id, title: 'Scheme ${s.name} (${s.label})');
}

/// Moves schemes set on products the old way into saved schemes: products with the same deal,
/// dates, shops and supplier become one scheme. Returns how many schemes were made.
Future<int> moveProductSchemes(Map<String, String> supplierIdByName) async {
  final docs = await sharedDocs(productsList);
  final groups = <String, (TradeScheme, String, List<DocumentReference<Map<String, dynamic>>>, List<String>)>{};
  for (final d in docs) {
    final m = d.data();
    final s = TradeScheme.of(m);
    if (s == null) continue;
    final supplier = '${m['productSupplier'] ?? ''}'.trim();
    final tiers = s.tiers.toList()..sort();
    final key = [supplier.toLowerCase(), s.buy, s.free, s.from?.toIso8601String(), s.to?.toIso8601String(), tiers.join(',')].join('|');
    final g = groups.putIfAbsent(key, () => (s, supplier, [], []));
    g.$3.add(d.reference);
    g.$4.add('${m['productName'] ?? ''}'.trim());
  }
  if (groups.isEmpty) return 0;
  // Firestore takes up to 500 writes per batch.
  var batch = FirebaseFirestore.instance.batch();
  var writes = 0;
  Future<void> room() async {
    if (++writes < 400) return;
    await batch.commit();
    batch = FirebaseFirestore.instance.batch();
    writes = 0;
  }

  for (final (deal, supplier, refs, names) in groups.values) {
    final scheme = Scheme(
      name: '${supplier.isEmpty ? 'Scheme' : supplier} ${deal.label}',
      supplierId: supplierIdByName[supplier.toLowerCase()] ?? '',
      supplierName: supplier,
      fundedBy: schemeByPrincipal,
      buy: deal.buy,
      free: deal.free,
      from: deal.from,
      to: deal.to,
      tiers: deal.tiers,
      products: names,
      note: 'Moved from the products',
    );
    batch.set(companyCol('schemes').doc(), {...scheme.toMap(), 'createdAt': FieldValue.serverTimestamp(), 'by': 'Moved from products'});
    await room();
    for (final r in refs) {
      batch.update(r, TradeScheme.fields(null));
      await room();
    }
  }
  if (writes > 0) await batch.commit();
  _forget();
  await logAudit(area: AuditArea.product, action: AuditAction.edit, refId: 'schemes', title: 'Schemes moved from products into Schemes',
      changes: [AuditChange('Schemes', '', '${groups.length}')]);
  return groups.length;
}
