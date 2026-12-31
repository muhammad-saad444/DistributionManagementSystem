// Opening balances: what each shop owed on the day the company starts keeping its receivables here.
// Set by hand or from an Excel sheet; the shop's khata then starts from that amount.
//
//   khata_entries/{id}: type 'opening', userId (the booker), customer, amount (negative: the shop
//                       had paid in advance), date (the balance is as at the start of that day), note
//
// A shop with a booker has one. Everything dated before it is already inside it and isn't counted
// again (see startFromOpening in khata.dart); nothing old is changed or deleted, so removing the
// opening balance brings the earlier figures back.
import 'dart:math' as math;

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';

import '../account/account.dart';
import '../audit/audit.dart';
import '../inventory/stock_upload_data.dart' show StockSheetError, pickColumn, sheetNumber, sheetWords;
import '../khata.dart';
import '../khata_revision.dart';
import '../ui/excel_export.dart';

DateTime _d(DateTime t) => DateTime(t.year, t.month, t.day);

/// Shop and booker names as they are compared: any capitals, single spaces.
String nameKey(String s) => s.trim().toLowerCase().replaceAll(RegExp(r'\s+'), ' ');

/// One shop with one booker: its khata, and its opening balance if it has one.
class OpeningShop {
  final String uid; // the booker
  final String booker;
  final String shop;
  final String area;
  final bool listed; // in the booker's shop list now (not only in old invoices)
  final ShopKhata? khata;
  const OpeningShop({required this.uid, required this.booker, required this.shop, this.area = '', this.listed = true, this.khata});

  double get now => khata?.balance ?? 0;
  List<KhataLine> get _openings => [for (final l in khata?.lines ?? const <KhataLine>[]) if (l.opening) l];
  KhataLine? get opening => _openings.where((l) => !l.covered).firstOrNull;
  List<String> get openingIds => [for (final l in _openings) l.id];
  List<DateTime> get openingDates => [for (final l in _openings) l.date];

  /// What the shop will owe if its opening balance is [amount] at the start of [day]: that, plus
  /// the invoices and less the payments from that day on.
  double owesWith(double amount, DateTime day) {
    var t = amount;
    for (final l in khata?.lines ?? const <KhataLine>[]) {
      if (l.opening || _d(l.date).isBefore(_d(day))) continue;
      t += l.kind == KhataKind.payment ? -l.amount : l.amount;
    }
    return t;
  }
}

/// An opening balance as a signed amount: negative when the shop had paid in advance.
double openingAmount(KhataLine l) => l.kind == KhataKind.payment ? -l.amount : l.amount;

/// Every shop with its booker, by name: the shop list, and shops that are only in the khata (an
/// old booker's, say). [bookers]: names by uid. [customers]: the shops' records.
List<OpeningShop> openingShops(Map<String, KhataBook> books, Map<String, String> bookers, List<Map<String, dynamic>> customers) {
  final uidByName = {for (final e in bookers.entries) nameKey(e.value): e.key};
  final out = <String, OpeningShop>{};
  for (final m in customers) {
    final shop = (m['name'] ?? '').toString().trim();
    if (shop.isEmpty) continue;
    final name = (m['salesman'] ?? '').toString().trim();
    var uid = (m['salesmanUid'] ?? '').toString().trim();
    if (uid.isEmpty) uid = uidByName[nameKey(name)] ?? '';
    if (uid.isEmpty) continue; // no booker: it has no khata to put a balance in
    out.putIfAbsent(
        '$uid\u0000$shop',
        () => OpeningShop(
            uid: uid,
            booker: bookers[uid] ?? (name.isEmpty ? 'Booker' : name),
            shop: shop,
            area: (m['area'] ?? '').toString().trim(),
            khata: books[uid]?.shop(shop)));
  }
  for (final e in books.entries) {
    for (final s in e.value.shops) {
      out.putIfAbsent('${e.key}\u0000${s.customer}', () {
        final areas = [for (final l in s.lines) if (l.kind == KhataKind.invoice && l.note.trim().isNotEmpty) l.note.trim()];
        return OpeningShop(
            uid: e.key,
            booker: bookers[e.key] ?? 'Booker',
            shop: s.customer,
            area: areas.isEmpty ? '' : areas.last,
            listed: false,
            khata: s);
      });
    }
  }
  return out.values.toList()
    ..sort((a, b) {
      final c = nameKey(a.shop).compareTo(nameKey(b.shop));
      return c != 0 ? c : nameKey(a.booker).compareTo(nameKey(b.booker));
    });
}

Future<List<OpeningShop>> loadOpeningShops() async {
  final results = await Future.wait<Object>([
    loadCompanyKhata(),
    companyCol('sessions').get(),
    companyCol('customers').get(),
    loadCompanyUsers().catchError((Object _) => <AppUser>[]),
  ]);
  final names = <String, String>{for (final u in results[3] as List<AppUser>) u.uid: u.display};
  for (final d in (results[1] as QuerySnapshot<Map<String, dynamic>>).docs) {
    final m = d.data();
    final n = (m['username'] ?? m['email'] ?? '').toString().trim();
    if (n.isNotEmpty) names[(m['uid'] ?? d.id).toString()] = n; // the name reports and shops go by
  }
  return openingShops(results[0] as Map<String, KhataBook>, names,
      [for (final d in (results[2] as QuerySnapshot<Map<String, dynamic>>).docs) d.data()]);
}

// =============================================================================
// Excel
// =============================================================================

class OpeningRow {
  final int line; // the row number in the sheet
  final String shop;
  final String booker;
  final String area;
  final double amount;
  const OpeningRow({required this.line, required this.shop, this.booker = '', this.area = '', required this.amount});
}

class OpeningSheet {
  final List<OpeningRow> rows;
  final List<String> problems;
  final int blank; // shops left empty: they stay as they are
  const OpeningSheet(this.rows, this.problems, this.blank);
}

const _shopHeads = ['shop', 'shop name', 'customer', 'customer name', 'party', 'party name', 'store', 'store name', 'account', 'account name', 'name'];
const _bookerHeads = ['booker', 'order booker', 'salesman', 'sales man', 'salesperson'];
const _areaHeads = ['area', 'route', 'sector'];
const _amountHeads = [
  'opening balance', 'opening', 'balance', 'outstanding', 'receivable', 'receivables', 'closing balance', 'dues', 'due', 'udhaar', 'total owed', 'amount',
];

/// An amount as accounts sheets write it: "1,200", "Rs 500", "(300)", "300 Cr" (Cr, brackets and
/// minus: the shop's money with us).
double? openingNumber(Object? v) {
  if (v is num) return v.isFinite ? v.toDouble() : null;
  var s = (v ?? '').toString().trim().toLowerCase();
  var sign = 1;
  if (s.startsWith('(') && s.endsWith(')')) {
    sign = -1;
    s = s.substring(1, s.length - 1);
  } else if (RegExp(r'[\d\s]cr\.?$').hasMatch(s)) {
    sign = -1;
    s = s.replaceFirst(RegExp(r'cr\.?$'), '');
  } else {
    s = s.replaceFirst(RegExp(r'dr\.?$'), '');
  }
  final n = sheetNumber(s.replaceAll('/-', ''));
  return n == null || !n.isFinite ? null : sign * n.toDouble();
}

/// Reads a sheet with a shop column and a balance column (and booker and area, when there). The
/// headings are found by themselves, so a title above them is fine.
OpeningSheet parseOpeningSheet(List<List<Object?>> rows) {
  for (var h = 0; h < rows.length && h < 20; h++) {
    final heads = [for (final v in rows[h]) sheetWords(v)];
    final amount = pickColumn(heads, _amountHeads, unless: (x) => x.split(' ').any(const ['date', 'days', 'limit', 'no', 'number'].contains));
    if (amount == null) continue;
    final shop = pickColumn(heads, _shopHeads, taken: {amount}, unless: (x) => x.split(' ').any(const ['code', 'id', 'no', 'number', 'address', 'type'].contains));
    if (shop == null) continue;
    final booker = pickColumn(heads, _bookerHeads, taken: {amount, shop});
    final area = pickColumn(heads, _areaHeads, taken: {amount, shop, ?booker});

    final out = <OpeningRow>[];
    final problems = <String>[];
    var blank = 0;
    for (var i = h + 1; i < rows.length; i++) {
      final r = rows[i];
      String text(int? c) => c == null || c >= r.length ? '' : (r[c] ?? '').toString().trim();
      final name = text(shop);
      if (name.isEmpty || ['total', 'grand total'].contains(sheetWords(name))) continue;
      if (text(amount).isEmpty) {
        blank++;
        continue;
      }
      final n = openingNumber(r[amount]);
      if (n == null) {
        problems.add('Row ${i + 1} · $name: "${text(amount)}" is not an amount');
        continue;
      }
      out.add(OpeningRow(line: i + 1, shop: name, booker: text(booker), area: text(area), amount: n));
    }
    return OpeningSheet(out, problems, blank);
  }
  throw const StockSheetError('Couldn\'t find the headings. The sheet needs a "Shop" column and an "Opening balance" column.');
}

/// A shop and the opening balance it is to get.
class OpeningTarget {
  final OpeningShop shop;
  final double amount;
  final int rows; // sheet rows added together
  const OpeningTarget(this.shop, this.amount, {this.rows = 1});
}

class OpeningPlan {
  final List<OpeningTarget> targets;
  final List<OpeningShop> missing; // not in the sheet, with something owed (or in advance) now
  final List<String> problems;
  const OpeningPlan(this.targets, this.missing, this.problems);

  /// What the same shop also owes another booker, which the sheet doesn't touch.
  List<OpeningShop> alsoWith(OpeningShop s) => [for (final m in missing) if (m.uid != s.uid && nameKey(m.shop) == nameKey(s.shop)) m];
}

/// Matches the sheet's rows to shops by name, then by booker and area when several shops share the
/// name. A row that could be more than one shop is left out and said so, never guessed.
OpeningPlan planOpening(OpeningSheet sheet, List<OpeningShop> shops) {
  final byName = <String, List<OpeningShop>>{};
  for (final s in shops) {
    byName.putIfAbsent(nameKey(s.shop), () => []).add(s);
  }
  final sums = <OpeningShop, (double, int)>{};
  final problems = [...sheet.problems];
  for (final r in sheet.rows) {
    void no(String why) => problems.add('Row ${r.line} · ${r.shop}: $why');
    var found = byName[nameKey(r.shop)] ?? const <OpeningShop>[];
    if (found.isEmpty) {
      no('not in your shops. Check the spelling, or add the shop first');
      continue;
    }
    if (r.booker.isNotEmpty) {
      final his = [for (final s in found) if (nameKey(s.booker) == nameKey(r.booker)) s];
      if (his.isEmpty) {
        no('this shop is with ${found.map((s) => s.booker).toSet().join(' and ')}, not ${r.booker}');
        continue;
      }
      found = his;
    }
    if (found.length > 1 && r.area.isNotEmpty) {
      final there = [for (final s in found) if (nameKey(s.area) == nameKey(r.area)) s];
      if (there.isNotEmpty) found = there;
    }
    if (found.length > 1) {
      // A shop that was handed over: it goes to the booker who has it now.
      final current = [for (final s in found) if (s.listed) s];
      if (current.isNotEmpty) found = current;
    }
    if (found.length > 1) {
      no('${found.length} shops have this name (${found.map((s) => s.booker).toSet().join(', ')}). Fill in the Booker column');
      continue;
    }
    final before = sums[found.single] ?? (0.0, 0);
    sums[found.single] = (before.$1 + r.amount, before.$2 + 1);
  }
  return OpeningPlan(
    [for (final e in sums.entries) OpeningTarget(e.key, e.value.$1, rows: e.value.$2)],
    [for (final s in shops) if (!sums.containsKey(s) && s.now.abs() >= 0.5) s],
    problems,
  );
}

/// The shops as a sheet to fill in and upload back.
ExportSheet openingTemplateSheet(List<OpeningShop> shops) => ExportSheet(
      name: 'Opening balances',
      headers: const ['Shop', 'Booker', 'Area', 'Now in the app (Rs)', 'Opening balance (Rs)'],
      rows: [
        for (final s in shops)
          if (s.listed || s.now.abs() >= 0.5 || s.opening != null)
            [s.shop, s.booker, s.area, s.now.round(), s.opening == null ? null : openingAmount(s.opening!).round()],
      ],
    );

// =============================================================================
// Saving
// =============================================================================

/// The dates a save touches: the new day, and the opening balances it replaces. None may be in the
/// closed books.
Iterable<DateTime> openingDatesTouched(List<OpeningTarget> targets, DateTime day) => {_d(day), for (final t in targets) ...t.shop.openingDates};

/// Gives each shop its opening balance at the start of [day], in place of the one it had.
Future<void> saveOpenings(List<OpeningTarget> targets, DateTime day, {String note = ''}) async {
  final user = FirebaseAuth.instance.currentUser;
  if (user == null) throw Exception('Not logged in');
  final col = companyCol('khata_entries');
  // A shop's writes stay in one batch, so it never ends up with two or none.
  const perBatch = 100;
  try {
    for (var i = 0; i < targets.length; i += perBatch) {
      final batch = FirebaseFirestore.instance.batch();
      for (final t in targets.sublist(i, math.min(i + perBatch, targets.length))) {
        final ids = t.shop.openingIds;
        batch.set(ids.isEmpty ? col.doc() : col.doc(ids.first), {
          'type': 'opening',
          'userId': t.shop.uid,
          'customer': t.shop.shop,
          'amount': double.parse(t.amount.toStringAsFixed(2)),
          'date': Timestamp.fromDate(_d(day)),
          'note': note.trim(),
          'createdAt': FieldValue.serverTimestamp(),
          'createdBy': user.uid,
        });
        for (final id in ids.skip(1).take(3)) {
          batch.delete(col.doc(id));
        }
      }
      await batch.commit();
    }
  } finally {
    khataChanged(); // even if a later batch failed, the earlier ones count
  }
  if (targets.length == 1) {
    final t = targets.single, before = t.shop.opening;
    logAudit(
      area: AuditArea.payment,
      action: before == null ? AuditAction.create : AuditAction.edit,
      refId: t.shop.openingIds.firstOrNull ?? '',
      title: 'Opening balance · ${t.shop.shop} (${t.shop.booker})',
      amount: t.amount,
      changes: [
        AuditChange('Opening balance', before == null ? '' : auditValue(openingAmount(before)), auditValue(t.amount)),
        AuditChange('As at', before == null ? '' : auditValue(before.date), auditValue(_d(day))),
      ],
    );
  } else {
    logAudit(
      area: AuditArea.payment,
      action: AuditAction.create,
      refId: '',
      title: 'Opening balances for ${targets.length} shops',
      amount: targets.fold<double>(0, (s, t) => s + t.amount),
      changes: [AuditChange('As at', '', auditValue(_d(day))), if (note.trim().isNotEmpty) AuditChange('Note', '', note.trim())],
    );
  }
}

/// Removes a shop's opening balance: its earlier invoices and payments count again.
Future<void> removeOpening(OpeningShop s) async {
  final batch = FirebaseFirestore.instance.batch();
  for (final id in s.openingIds) {
    batch.delete(companyCol('khata_entries').doc(id));
  }
  await batch.commit();
  khataChanged();
  final o = s.opening;
  logAudit(
    area: AuditArea.payment,
    action: AuditAction.delete,
    refId: s.openingIds.firstOrNull ?? '',
    title: 'Opening balance · ${s.shop} (${s.booker})',
    amount: o == null ? null : openingAmount(o),
    changes: [if (o != null) AuditChange('As at', auditValue(o.date), '')],
  );
}
