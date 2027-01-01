// Principal claims: what a supplier (the principal company) owes the distributor back.
//   - scheme free goods: the free units given to shops under the principal's trade schemes,
//   - damaged / expired goods taken back from shops,
//   - discounts the principal agreed to bear, and anything else agreed (lodged by hand).
//
// A claim is lodged for a supplier and a period, with its lines worked out from sales and returns
// (or entered by hand). The supplier settles it in parts: by adjusting it against what we owe them
// (it then lowers the supplier's balance and shows in their ledger), or by paying cash, bank
// transfer or cheque (money in, in the cash book). What they refuse can be written off.
//
// Saved in `claims`: supplierId, supplierName, kind, from, to, date, ref, lines [{product, qty,
// rate}], amount, note, settlements [{date, amount, how, reference, note}], writtenOff,
// writeOffReason, by, createdAt.
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';

import 'package:an_agency/core/account/account.dart';
import 'package:an_agency/features/audit/data/audit.dart';
import 'package:an_agency/features/returns/data/returns_data.dart' show ReturnCondition, conditionNamed;
import 'package:an_agency/features/inventory/data/inventory_data.dart';

enum ClaimKind { scheme, damage, discount, other }

extension ClaimKindX on ClaimKind {
  String get label => switch (this) {
        ClaimKind.scheme => 'Scheme free goods',
        ClaimKind.damage => 'Damaged / expired',
        ClaimKind.discount => 'Discount',
        ClaimKind.other => 'Other',
      };

  /// Whether its lines can be worked out from sales.
  bool get fromSales => this == ClaimKind.scheme || this == ClaimKind.damage;
}

ClaimKind claimKindNamed(String? s) => ClaimKind.values.where((k) => k.name == s).firstOrNull ?? ClaimKind.other;

/// How the supplier settles a claim. "Adjusted" lowers what we owe them; the rest is money in.
const claimSettleMethods = [claimAdjusted, 'Cash', 'Bank transfer', 'Cheque'];

num _n(dynamic v) => num.tryParse('${v ?? 0}') ?? 0;
DateTime? _d(dynamic v) => v is Timestamp ? v.toDate() : (v is DateTime ? v : null);

class ClaimLine {
  final String product;
  final num qty;
  final num rate;
  const ClaimLine(this.product, this.qty, this.rate);

  num get amount => qty * rate;

  Map<String, dynamic> toMap() => {'product': product, 'qty': qty, 'rate': rate};
  static ClaimLine fromMap(Map m) => ClaimLine('${m['product'] ?? ''}', _n(m['qty']), _n(m['rate']));
}

class ClaimSettlement {
  final DateTime date;
  final num amount;
  final String how;
  final String reference; // credit note no., transaction ID, cheque no.
  final String note;
  const ClaimSettlement(this.date, this.amount, this.how, {this.reference = '', this.note = ''});

  bool get adjusted => how == claimAdjusted;

  Map<String, dynamic> toMap() =>
      {'date': Timestamp.fromDate(date), 'amount': amount, 'how': how, 'reference': reference, 'note': note};
  static ClaimSettlement fromMap(Map m) => ClaimSettlement(
        _d(m['date']) ?? DateTime(2000),
        _n(m['amount']),
        '${m['how'] ?? ''}',
        reference: '${m['reference'] ?? ''}',
        note: '${m['note'] ?? ''}',
      );
}

class Claim {
  final String id;
  final String supplierId;
  final String supplierName;
  final ClaimKind kind;
  final DateTime? from; // the period it covers (inclusive)
  final DateTime? to;
  final DateTime date; // lodged on
  final String ref; // the principal's claim number, if they gave one
  final List<ClaimLine> lines;
  final num amount;
  final String note;
  final List<ClaimSettlement> settlements;
  final num writtenOff;
  final String writeOffReason;

  const Claim({
    this.id = '',
    required this.supplierId,
    required this.supplierName,
    required this.kind,
    this.from,
    this.to,
    required this.date,
    this.ref = '',
    this.lines = const [],
    required this.amount,
    this.note = '',
    this.settlements = const [],
    this.writtenOff = 0,
    this.writeOffReason = '',
  });

  factory Claim.fromMap(String id, Map<String, dynamic> m) => Claim(
        id: id,
        supplierId: '${m['supplierId'] ?? ''}',
        supplierName: '${m['supplierName'] ?? ''}',
        kind: claimKindNamed(m['kind']?.toString()),
        from: _d(m['from']),
        to: _d(m['to']),
        date: _d(m['date']) ?? _d(m['createdAt']) ?? DateTime(2000),
        ref: '${m['ref'] ?? ''}',
        lines: [for (final l in (m['lines'] as List? ?? const [])) if (l is Map) ClaimLine.fromMap(l)],
        amount: _n(m['amount']),
        note: '${m['note'] ?? ''}',
        settlements: [for (final s in (m['settlements'] as List? ?? const [])) if (s is Map) ClaimSettlement.fromMap(s)],
        writtenOff: _n(m['writtenOff']),
        writeOffReason: '${m['writeOffReason'] ?? ''}',
      );

  Map<String, dynamic> toMap() => {
        'supplierId': supplierId,
        'supplierName': supplierName,
        'kind': kind.name,
        'from': from == null ? null : Timestamp.fromDate(from!),
        'to': to == null ? null : Timestamp.fromDate(to!),
        'date': Timestamp.fromDate(date),
        'ref': ref,
        'lines': [for (final l in lines) l.toMap()],
        'amount': amount,
        'note': note,
        'settlements': [for (final s in settlements) s.toMap()],
        'writtenOff': writtenOff,
        'writeOffReason': writeOffReason,
      };

  num get received => settlements.fold<num>(0, (t, s) => t + s.amount);
  num get adjusted => settlements.where((s) => s.adjusted).fold<num>(0, (t, s) => t + s.amount);

  /// Still to come from the supplier.
  num get due {
    final d = amount - received - writtenOff;
    return d < 0 ? 0 : d;
  }

  bool get isClosed => due < 1;
  String get status {
    if (!isClosed) return received >= 1 ? 'Part received' : 'Open';
    return writtenOff >= 1 ? 'Closed short' : 'Received';
  }

  String get title => kind.label;

  /// The supplier's credits from this claim (see [ClaimCredit]).
  List<ClaimCredit> get credits => [
        for (final s in settlements)
          if (s.adjusted && s.amount > 0) ClaimCredit(supplierId, id, '$title claim', s.date, s.amount, s.reference),
      ];

  Claim copyWith({List<ClaimSettlement>? settlements, num? writtenOff, String? writeOffReason}) => Claim(
        id: id,
        supplierId: supplierId,
        supplierName: supplierName,
        kind: kind,
        from: from,
        to: to,
        date: date,
        ref: ref,
        lines: lines,
        amount: amount,
        note: note,
        settlements: settlements ?? this.settlements,
        writtenOff: writtenOff ?? this.writtenOff,
        writeOffReason: writeOffReason ?? this.writeOffReason,
      );
}

// -----------------------------------------------------------------------------
// Working a claim out from sales
// -----------------------------------------------------------------------------

/// What one unit is claimed at: what we paid for it, or its trade price before the first purchase.
num claimRate(StockProduct p) => p.costPrice > 0 ? p.costPrice : p.salePrice;

bool _sameDayOrAfter(DateTime d, DateTime from) => !d.isBefore(DateTime(from.year, from.month, from.day));
bool _sameDayOrBefore(DateTime d, DateTime to) => d.isBefore(DateTime(to.year, to.month, to.day + 1));

List<ClaimLine> _sum(Map<String, num> qty, Map<String, StockProduct> products) => [
      for (final e in qty.entries)
        if (e.value > 0) ClaimLine(products[e.key]!.name, e.value, claimRate(products[e.key]!)),
    ]..sort((a, b) => a.product.toLowerCase().compareTo(b.product.toLowerCase()));

/// The supplier's products: those whose supplier is [supplierName].
Map<String, StockProduct> _supplied(ProductIndex products, String supplierName) {
  final s = supplierName.trim().toLowerCase();
  return {for (final p in products.all) if (p.supplier.trim().toLowerCase() == s) p.name.toLowerCase(): p};
}

/// Scheme free goods: free units (BNS / FOC) on invoices dated [from]..[to] for [supplierName]'s
/// products, one line per product. Free goods under a scheme we pay for ourselves
/// (`schemeFunded: 'us'`) aren't claimed; lines from before schemes were named count as before.
List<ClaimLine> schemeLines(List<Map<String, dynamic>> invoices, ProductIndex products, String supplierName,
    DateTime from, DateTime to) {
  final mine = _supplied(products, supplierName);
  final qty = <String, num>{};
  for (final inv in invoices) {
    final ts = inv['salesDateTs'];
    final day = ts is Timestamp ? ts.toDate() : null;
    if (day == null || !_sameDayOrAfter(day, from) || !_sameDayOrBefore(day, to)) continue;
    for (final it in (inv['items'] as List? ?? const [])) {
      if (it is! Map) continue;
      final key = '${it['Product Name'] ?? ''}'.trim().toLowerCase();
      if (!mine.containsKey(key)) continue;
      if (it['schemeFunded'] == 'us') continue;
      final free = _n(it['BNS'] ?? it['FOC']);
      if (free > 0) qty[key] = (qty[key] ?? 0) + free;
    }
  }
  return _sum(qty, mine);
}

/// Damaged and expired goods taken back from shops (returns dated [from]..[to]) for
/// [supplierName]'s products.
List<ClaimLine> damageLines(List<Map<String, dynamic>> returns, ProductIndex products, String supplierName,
    DateTime from, DateTime to) {
  final mine = _supplied(products, supplierName);
  final qty = <String, num>{};
  for (final r in returns) {
    final day = _d(r['date']);
    if (day == null || !_sameDayOrAfter(day, from) || !_sameDayOrBefore(day, to)) continue;
    for (final l in (r['lines'] as List? ?? const [])) {
      if (l is! Map) continue;
      if (conditionNamed(l['condition']?.toString()) == ReturnCondition.good) continue;
      final key = '${l['product'] ?? ''}'.trim().toLowerCase();
      if (!mine.containsKey(key)) continue;
      qty[key] = (qty[key] ?? 0) + _n(l['qty']);
    }
  }
  return _sum(qty, mine);
}

/// Claims of the same kind for the same supplier whose period overlaps [from]..[to]: to warn
/// before the same goods are claimed twice.
List<Claim> overlapping(List<Claim> claims, String supplierId, ClaimKind kind, DateTime from, DateTime to,
    {String exceptId = ''}) =>
    [
      for (final c in claims)
        if (c.id != exceptId && c.supplierId == supplierId && c.kind == kind && c.from != null && c.to != null &&
            !c.from!.isAfter(to) && !c.to!.isBefore(from))
          c,
    ];

/// Reads the sales and returns a claim for [kind] needs and works out its lines.
Future<List<ClaimLine>> workOutClaim(ClaimKind kind, String supplierName, DateTime from, DateTime to) async {
  final products = await loadProductIndex(fresh: true);
  final start = Timestamp.fromDate(DateTime(from.year, from.month, from.day));
  final end = Timestamp.fromDate(DateTime(to.year, to.month, to.day + 1));
  if (kind == ClaimKind.scheme) {
    final snap = await companyCol('invoices')
        .where('salesDateTs', isGreaterThanOrEqualTo: start)
        .where('salesDateTs', isLessThan: end)
        .get();
    return schemeLines([for (final d in snap.docs) d.data()], products, supplierName, from, to);
  }
  if (kind == ClaimKind.damage) {
    final snap = await companyCol('returns')
        .where('date', isGreaterThanOrEqualTo: start)
        .where('date', isLessThan: end)
        .get();
    return damageLines([for (final d in snap.docs) d.data()], products, supplierName, from, to);
  }
  return const [];
}

/// What could be claimed from a supplier but isn't yet: since the end of their last claim of that
/// kind (or [since] when they have none).
class Unclaimed {
  final Supplier supplier;
  final ClaimKind kind;
  final DateTime from;
  final DateTime to;
  final List<ClaimLine> lines;
  const Unclaimed(this.supplier, this.kind, this.from, this.to, this.lines);

  num get amount => lines.fold<num>(0, (t, l) => t + l.amount);
  num get units => lines.fold<num>(0, (t, l) => t + l.qty);
}

/// The day after the last [kind] claim from [supplierId] ends, or [fallback] when there is none.
DateTime unclaimedFrom(List<Claim> claims, String supplierId, ClaimKind kind, DateTime fallback) {
  DateTime? last;
  for (final c in claims) {
    if (c.supplierId != supplierId || c.kind != kind || c.to == null) continue;
    if (last == null || c.to!.isAfter(last)) last = c.to;
  }
  return last == null ? fallback : DateTime(last.year, last.month, last.day + 1);
}

/// Scheme free goods and damaged goods not claimed yet, per supplier, worked out from
/// [invoices] and [returns] up to [today].
List<Unclaimed> unclaimed({
  required List<Supplier> suppliers,
  required List<Claim> claims,
  required List<Map<String, dynamic>> invoices,
  required List<Map<String, dynamic>> returns,
  required ProductIndex products,
  required DateTime fallback,
  required DateTime today,
  DateTime? floor, // the first day the sales were read from
}) {
  final out = <Unclaimed>[];
  for (final s in suppliers) {
    for (final kind in const [ClaimKind.scheme, ClaimKind.damage]) {
      var from = unclaimedFrom(claims, s.id, kind, fallback);
      if (floor != null && from.isBefore(floor)) from = floor;
      if (from.isAfter(today)) continue;
      final lines = kind == ClaimKind.scheme
          ? schemeLines(invoices, products, s.name, from, today)
          : damageLines(returns, products, s.name, from, today);
      final u = Unclaimed(s, kind, from, today, lines);
      if (u.amount >= 1) out.add(u);
    }
  }
  return out..sort((a, b) => b.amount.compareTo(a.amount));
}

/// Reads what [unclaimed] needs: sales and returns from the earliest day any supplier's unclaimed
/// period starts (at most a year back; three months when nothing was ever claimed).
Future<List<Unclaimed>> loadUnclaimed(List<Supplier> suppliers, List<Claim> claims) async {
  final now = DateTime.now();
  final today = DateTime(now.year, now.month, now.day);
  final fallback = DateTime(now.year, now.month - 3, 1);
  final yearAgo = DateTime(now.year - 1, now.month, now.day);
  final active = suppliers.where((s) => s.active).toList();
  if (active.isEmpty) return const [];
  var earliest = today;
  for (final s in active) {
    for (final kind in const [ClaimKind.scheme, ClaimKind.damage]) {
      final f = unclaimedFrom(claims, s.id, kind, fallback);
      if (f.isBefore(earliest)) earliest = f;
    }
  }
  if (earliest.isBefore(yearAgo)) earliest = yearAgo;
  final start = Timestamp.fromDate(earliest);
  final results = await Future.wait<Object>([
    loadProductIndex(),
    companyCol('invoices').where('salesDateTs', isGreaterThanOrEqualTo: start).get(),
    companyCol('returns').where('date', isGreaterThanOrEqualTo: start).get(),
  ]);
  return unclaimed(
    suppliers: active,
    claims: claims,
    invoices: [for (final d in (results[1] as QuerySnapshot<Map<String, dynamic>>).docs) d.data()],
    returns: [for (final d in (results[2] as QuerySnapshot<Map<String, dynamic>>).docs) d.data()],
    products: results[0] as ProductIndex,
    fallback: earliest.isAfter(fallback) ? earliest : fallback,
    today: today,
    floor: earliest,
  );
}

// -----------------------------------------------------------------------------
// Saving
// -----------------------------------------------------------------------------

Future<List<Claim>> loadClaims() async {
  final snap = await companyCol('claims').get();
  return [for (final d in snap.docs) Claim.fromMap(d.id, d.data())]..sort((a, b) => b.date.compareTo(a.date));
}

String _who() => Account.user?.display ?? FirebaseAuth.instance.currentUser?.email ?? '';

Future<void> saveClaim(Claim c) async {
  final ref = c.id.isEmpty ? companyCol('claims').doc() : companyCol('claims').doc(c.id);
  await ref.set({
    ...c.toMap(),
    if (c.id.isEmpty) 'createdAt': FieldValue.serverTimestamp(),
    if (c.id.isEmpty) 'by': _who(),
    'updatedAt': FieldValue.serverTimestamp(),
  }, SetOptions(merge: true));
  await logAudit(
    area: AuditArea.purchase,
    action: c.id.isEmpty ? AuditAction.create : AuditAction.edit,
    refId: ref.id,
    title: '${c.title} claim · ${c.supplierName}',
    amount: c.amount.toDouble(),
  );
}

/// Records what the supplier gave against [c].
Future<void> addClaimSettlement(Claim c, ClaimSettlement s) async {
  await companyCol('claims').doc(c.id).update({
    'settlements': [...c.settlements.map((x) => x.toMap()), s.toMap()],
    'updatedAt': FieldValue.serverTimestamp(),
  });
  await logAudit(
    area: AuditArea.purchase,
    action: AuditAction.edit,
    refId: c.id,
    title: '${c.title} claim · ${c.supplierName}: received',
    amount: s.amount.toDouble(),
    changes: [AuditChange('Received', auditValue(c.received), auditValue(c.received + s.amount)), AuditChange('How', '', s.how)],
  );
}

/// Takes back a settlement recorded by mistake.
Future<void> removeClaimSettlement(Claim c, int index) async {
  final s = c.settlements[index];
  final left = [...c.settlements]..removeAt(index);
  await companyCol('claims').doc(c.id).update({
    'settlements': [for (final x in left) x.toMap()],
    'updatedAt': FieldValue.serverTimestamp(),
  });
  await logAudit(
    area: AuditArea.purchase,
    action: AuditAction.delete,
    refId: c.id,
    title: '${c.title} claim · ${c.supplierName}: receipt removed',
    amount: s.amount.toDouble(),
    changes: [AuditChange('Received', auditValue(c.received), auditValue(c.received - s.amount))],
  );
}

/// Closes [c] without the rest: the supplier refused it.
Future<void> writeOffClaim(Claim c, String reason) async {
  await companyCol('claims').doc(c.id).update({
    'writtenOff': c.due + c.writtenOff,
    'writeOffReason': reason.trim(),
    'updatedAt': FieldValue.serverTimestamp(),
  });
  await logAudit(
    area: AuditArea.purchase,
    action: AuditAction.edit,
    refId: c.id,
    title: '${c.title} claim · ${c.supplierName}: written off',
    amount: c.due.toDouble(),
    reason: reason,
  );
}

Future<void> deleteClaim(Claim c) async {
  await companyCol('claims').doc(c.id).delete();
  await logAudit(
    area: AuditArea.purchase,
    action: AuditAction.delete,
    refId: c.id,
    title: '${c.title} claim · ${c.supplierName}',
    amount: c.amount.toDouble(),
  );
}
