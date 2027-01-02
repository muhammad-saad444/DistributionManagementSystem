// Opening balances: what each shop owed on the day the company starts keeping its receivables here.
// Set by hand or from an Excel sheet; the shop's khata then starts from that amount.
//
//   khata_entries/{id}: type 'opening', userId (the booker), customer, amount (negative: the shop
//                       had paid in advance), date (the balance is as at the start of that day), note
//
// A shop with a booker has one. Everything dated before it is already inside it and isn't counted
// again (see startFromOpening in khata.dart); nothing old is changed or deleted, so removing the
// opening balance brings the earlier figures back.
//
// A new company's shops can come in with their balances: the sheet's shops that aren't in the app
// are added to `customers` in the same save (only when the admin asks for it).
import 'dart:math' as math;

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';

import 'package:an_agency/core/account/account.dart';
import 'package:an_agency/features/audit/data/audit.dart';
import 'package:an_agency/features/customers/data/booker_shops.dart' show forgetBookerShops;
import 'package:an_agency/features/inventory/data/stock_upload_data.dart' show StockSheetError, pickColumn, sheetNumber, sheetWords;
import 'package:an_agency/features/khata/data/khata_data.dart';
import 'package:an_agency/features/products/data/price_tiers.dart' show shopTypes;
import 'package:an_agency/features/khata/data/khata_revision.dart';
import 'package:an_agency/core/export/excel_export.dart';
import 'package:an_agency/core/providers/shared_lists.dart';

DateTime _d(DateTime t) => DateTime(t.year, t.month, t.day);

/// Shop and booker names as they are compared: any capitals, single spaces.
String nameKey(String s) => s.trim().toLowerCase().replaceAll(RegExp(r'\s+'), ' ');

/// A booker a new shop can be given to.
class OpeningBooker {
  final String uid;
  final String name;
  final String email;
  const OpeningBooker(this.uid, this.name, {this.email = ''});
}

/// What the Opening balances page works with.
class OpeningData {
  final List<OpeningShop> shops;
  final List<OpeningBooker> bookers;
  final List<String> areas;
  const OpeningData(this.shops, {this.bookers = const [], this.areas = const []});
}

/// The details of a shop that is to be added, as Add Shop saves them.
class ShopDetails {
  final String contact;
  final String address;
  final String cnic;
  final String type; // one of [shopTypes]
  const ShopDetails({this.contact = '', this.address = '', this.cnic = '', this.type = 'Retailer'});
}

/// One shop with one booker: its khata, and its opening balance if it has one.
class OpeningShop {
  final String uid; // the booker
  final String booker;
  final String shop;
  final String area;
  final bool listed; // in the booker's shop list now (not only in old invoices)
  final ShopKhata? khata;
  final ShopDetails? adding; // not in the app yet: saving adds the shop too
  const OpeningShop(
      {required this.uid, required this.booker, required this.shop, this.area = '', this.listed = true, this.khata, this.adding});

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

Future<OpeningData> loadOpeningShops() async {
  final results = await Future.wait<Object>([
    loadCompanyKhata(),
    sharedDocs(sessionsList),
    sharedDocs(shopsList),
    loadCompanyUsers(fresh: true).catchError((Object _) => <AppUser>[]), // a booker may have just been added
    sharedDocs(areasList).then((docs) => [for (final d in docs) '${d.data()['name'] ?? ''}'.trim()]).catchError((Object _) => <String>[]),
  ]);
  final users = results[3] as List<AppUser>;
  final names = <String, String>{for (final u in users) u.uid: u.display};
  for (final d in results[1] as List<SharedDoc>) {
    final m = d.data();
    final n = (m['username'] ?? m['email'] ?? '').toString().trim();
    if (n.isNotEmpty) names[(m['uid'] ?? d.id).toString()] = n; // the name reports and shops go by
  }
  final shops = openingShops(results[0] as Map<String, KhataBook>, names,
      [for (final d in results[2] as List<SharedDoc>) d.data()]);
  return OpeningData(
    shops,
    bookers: [
      for (final u in users)
        if (u.role == Role.booker && u.isActive) OpeningBooker(u.uid, names[u.uid] ?? u.display, email: u.email),
    ]..sort((a, b) => nameKey(a.name).compareTo(nameKey(b.name))),
    areas: _spellings([...results[4] as List<String>, for (final s in shops) s.area]).values.toList()
      ..sort((a, b) => nameKey(a).compareTo(nameKey(b))),
  );
}

/// Each name once, in the spelling that came first.
Map<String, String> _spellings(Iterable<String> names) {
  final out = <String, String>{};
  for (final n in names) {
    if (n.trim().isNotEmpty) out.putIfAbsent(nameKey(n), () => n.trim());
  }
  return out;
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
  final ShopDetails details; // used only when the shop is new
  const OpeningRow(
      {required this.line, required this.shop, this.booker = '', this.area = '', required this.amount, this.details = const ShopDetails()});
}

class OpeningSheet {
  final List<OpeningRow> rows;
  final List<String> problems;
  final List<OpeningRow> blanks; // no balance written: a shop in the app stays as it is, a new one owes 0
  final int examples; // the demo sheet's own rows, never read as shops
  const OpeningSheet(this.rows, this.problems, {this.blanks = const [], this.examples = 0});
}

const _shopHeads = ['shop', 'shop name', 'customer', 'customer name', 'party', 'party name', 'store', 'store name', 'account', 'account name', 'name'];
const _bookerHeads = ['booker', 'order booker', 'salesman', 'sales man', 'salesperson'];
const _areaHeads = ['area', 'route', 'sector'];
const _contactHeads = ['phone', 'mobile', 'contact', 'cell', 'whatsapp'];
const _addressHeads = ['address', 'shop address', 'customer address', 'party address'];
const _cnicHeads = ['cnic', 'id card', 'nic'];
const _typeHeads = ['shop type', 'customer type', 'type'];

/// The demo sheet's shops start with this, so a sheet uploaded with them still in it adds none.
const exampleMark = 'Example: ';
bool _isExample(String shop) => RegExp(r'^example\s*:', caseSensitive: false).hasMatch(shop);

/// A phone or ID card number as typed. Excel keeps 03001234567 as the number 3001234567.
String _digitsCell(Object? v, {bool phone = false}) {
  var s = v is num ? v.toStringAsFixed(0) : (v ?? '').toString().trim();
  if (RegExp(r'^\d+\.0$').hasMatch(s)) s = s.substring(0, s.length - 2);
  return phone && RegExp(r'^3\d{9}$').hasMatch(s) ? '0$s' : s;
}

/// Add Shop's types, from the words sheets use.
String shopTypeFrom(String s) {
  final w = sheetWords(s);
  if (w.contains('whole') || w == 'b2b') return 'Wholesaler';
  if (w.contains('consumer') || w == 'b2c') return 'Consumer';
  return 'Retailer';
}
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
    final taken = {amount, shop, ?booker, ?area};
    final contact = pickColumn(heads, _contactHeads, taken: taken, unless: (x) => x.contains('person') || x.contains('name'));
    final address = pickColumn(heads, _addressHeads, taken: taken);
    final cnic = pickColumn(heads, _cnicHeads, taken: taken);
    final type = pickColumn(heads, _typeHeads, taken: taken);

    final out = <OpeningRow>[];
    final problems = <String>[];
    final blanks = <OpeningRow>[];
    var examples = 0;
    for (var i = h + 1; i < rows.length; i++) {
      final r = rows[i];
      String text(int? c) => c == null || c >= r.length ? '' : (r[c] ?? '').toString().trim();
      Object? cell(int? c) => c == null || c >= r.length ? null : r[c];
      final name = text(shop).replaceAll(RegExp(r'\s+'), ' ');
      if (name.isEmpty || ['total', 'grand total'].contains(sheetWords(name))) continue;
      if (_isExample(name)) {
        examples++;
        continue;
      }
      OpeningRow row(double n) => OpeningRow(
          line: i + 1,
          shop: name,
          booker: text(booker),
          area: text(area),
          amount: n,
          details: ShopDetails(
              contact: _digitsCell(cell(contact), phone: true), address: text(address), cnic: _digitsCell(cell(cnic)), type: shopTypeFrom(text(type))));
      if (text(amount).isEmpty) {
        blanks.add(row(0));
        continue;
      }
      final n = openingNumber(r[amount]);
      if (n == null) {
        problems.add('Row ${i + 1} · $name: "${text(amount)}" is not an amount');
        continue;
      }
      out.add(row(n));
    }
    return OpeningSheet(out, problems, blanks: blanks, examples: examples);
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
  final List<OpeningTarget> adding; // shops that aren't in the app yet
  final Map<OpeningTarget, String> lookLike; // of [adding]: the shop in the app it may be a misspelling of
  final List<String> unknown; // rows whose shop isn't in the app
  final int noBooker; // of those, the ones with no booker written
  final int blank; // shops in the app with nothing written: no change
  const OpeningPlan(this.targets, this.missing, this.problems,
      {this.adding = const [], this.lookLike = const {}, this.unknown = const [], this.noBooker = 0, this.blank = 0});

  /// What the same shop also owes another booker, which the sheet doesn't touch.
  List<OpeningShop> alsoWith(OpeningShop s) => [for (final m in missing) if (m.uid != s.uid && nameKey(m.shop) == nameKey(s.shop)) m];
}

/// Finds names that differ by one letter (added, missing, changed or swapped), or only in spaces and
/// signs. Names with different numbers ("Shop 1", "Shop 2") are different shops.
class SimilarNames {
  final _byPart = <String, String>{};

  static Set<String> _parts(String name) {
    final k = name.toLowerCase().replaceAll(RegExp(r'[\s\p{P}\p{S}]+', unicode: true), '');
    final digits = k.replaceAll(RegExp(r'\D'), '');
    return {
      '$digits|$k',
      // Short names differ by a letter too easily.
      if (k.length >= 6)
        for (var i = 0; i < k.length; i++) '$digits|${k.substring(0, i)}${k.substring(i + 1)}',
    };
  }

  void add(String name) {
    for (final p in _parts(name)) {
      _byPart.putIfAbsent(p, () => name);
    }
  }

  String? find(String name) => _parts(name).map((p) => _byPart[p]).nonNulls.firstOrNull;
}

/// Matches the sheet's rows to shops by name, then by booker and area when several shops share the
/// name. A row that could be more than one shop is left out and said so, never guessed.
///
/// [addNew]: shops that aren't in the app are added, to the booker the row names, or to
/// [forNoBooker] when it names none. Otherwise they are left out, and only listed as unknown.
OpeningPlan planOpening(OpeningSheet sheet, List<OpeningShop> shops,
    {bool addNew = false, List<OpeningBooker> bookers = const [], OpeningBooker? forNoBooker, List<String> areas = const []}) {
  final byName = <String, List<OpeningShop>>{};
  for (final s in shops) {
    byName.putIfAbsent(nameKey(s.shop), () => []).add(s);
  }
  final sums = <OpeningShop, (double, int)>{};
  final problems = [...sheet.problems];
  final fresh = <String, OpeningTarget>{};
  final areaNames = _spellings([...areas, for (final s in shops) s.area]);
  final unknown = <String>[];
  var noBooker = 0;

  void add(OpeningRow r, void Function(String) no) {
    final OpeningBooker who;
    if (r.booker.isEmpty) {
      if (forNoBooker == null) return no('no booker written. Choose one above, or fill in the Booker column');
      who = forNoBooker;
    } else {
      final k = nameKey(r.booker);
      final his = [for (final b in bookers) if (nameKey(b.name) == k || nameKey(b.email) == k) b];
      if (his.isEmpty) return no('there is no booker called "${r.booker}" in the app. Check the spelling, or create their login first');
      if (his.length > 1) return no('${his.length} bookers are called "${r.booker}". Write the booker\'s email instead');
      who = his.single;
    }
    final area = r.area.isEmpty ? '' : areaNames.putIfAbsent(nameKey(r.area), () => r.area);
    final key = '${who.uid}\u0000${nameKey(r.shop)}';
    final before = fresh[key];
    if (before != null && nameKey(before.shop.area) != nameKey(area)) {
      return no('${who.name} has this name twice, in different areas. Give one a different name, such as "${r.shop} 2"');
    }
    fresh[key] = before == null
        ? OpeningTarget(OpeningShop(uid: who.uid, booker: who.name, shop: r.shop, area: area, listed: false, adding: r.details), r.amount)
        : OpeningTarget(before.shop, before.amount + r.amount, rows: before.rows + 1);
  }

  for (final r in [...sheet.rows, for (final b in sheet.blanks) if (!byName.containsKey(nameKey(b.shop))) b]) {
    void no(String why) => problems.add('Row ${r.line} · ${r.shop}: $why');
    var found = byName[nameKey(r.shop)] ?? const <OpeningShop>[];
    if (found.isEmpty) {
      unknown.add('Row ${r.line} · ${r.shop}');
      if (r.booker.isEmpty) noBooker++;
      if (addNew) add(r, no);
      continue;
    }
    if (r.booker.isNotEmpty) {
      final his = [for (final s in found) if (nameKey(s.booker) == nameKey(r.booker)) s];
      if (his.isEmpty) {
        no('this shop is with ${found.map((s) => s.booker).toSet().join(' and ')}, not ${r.booker}. If it is another shop, use Add shop');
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
  final lookLike = <OpeningTarget, String>{};
  if (fresh.isNotEmpty) {
    final known = SimilarNames();
    for (final s in shops) {
      known.add(s.shop);
    }
    for (final t in fresh.values) {
      final like = known.find(t.shop.shop);
      if (like != null) lookLike[t] = like;
    }
  }
  return OpeningPlan(
    [for (final e in sums.entries) OpeningTarget(e.key, e.value.$1, rows: e.value.$2)],
    [for (final s in shops) if (!sums.containsKey(s) && s.now.abs() >= 0.5) s],
    problems,
    adding: fresh.values.toList(),
    lookLike: lookLike,
    unknown: unknown,
    noBooker: noBooker,
    blank: sheet.blanks.where((b) => byName.containsKey(nameKey(b.shop))).length,
  );
}

/// The demo sheet: made-up shops that show how to fill it in, and what each column is for. It never
/// holds the company's own shops.
List<ExportSheet> openingDemoSheets() => const [
      ExportSheet(
        name: 'Opening balances',
        headers: ['Shop', 'Booker', 'Area', 'Opening balance (Rs)', 'Phone', 'Address', 'CNIC', 'Shop type'],
        rows: [
          ['${exampleMark}Bismillah Store', 'Ahmed', 'Main Bazaar', 25000, '0300-0000001', 'Shop 12, Main Bazaar', '00000-0000000-1', 'Retailer'],
          ['${exampleMark}City Traders', 'Ahmed', 'Station Road', 140500, '0300-0000002', 'Plot 5, Station Road', '00000-0000000-2', 'Wholesaler'],
          ['${exampleMark}New Mart', 'Bilal', 'Canal Road', 0, '0300-0000003', '', '', 'Retailer'],
          ['${exampleMark}Madina Store', 'Bilal', 'Canal Road', -3000, '', '', '', 'Retailer'],
        ],
      ),
      ExportSheet(
        name: 'How to fill',
        headers: ['Column', 'Needed?', 'What to write'],
        rows: [
          ['Shop', 'Yes', 'The shop\'s name, one shop in each row'],
          ['Booker', 'For new shops', 'The booker\'s name exactly as it is in the app. Create the booker\'s login first'],
          ['Area', 'No', 'The shop\'s area'],
          ['Opening balance (Rs)', 'Yes', 'What the shop owes you. 0 if it owes nothing. With a minus (-3000) if it has paid you in advance'],
          ['Phone, Address, CNIC', 'No', 'Saved with a new shop only'],
          ['Shop type', 'No', 'Retailer, Wholesaler or Consumer. Empty means Retailer'],
          [null, null, null],
          ['Example rows', null, 'Delete the rows that start with "Example:" and write your own shops. If any stay, the app skips them'],
        ],
      ),
    ];

// =============================================================================
// Saving
// =============================================================================

/// The dates a save touches: the new day, and the opening balances it replaces. None may be in the
/// closed books.
Iterable<DateTime> openingDatesTouched(List<OpeningTarget> targets, DateTime day) => {_d(day), for (final t in targets) ...t.shop.openingDates};

/// A new shop's record, the same as Add Shop saves.
Map<String, Object?> newShopRecord(OpeningShop s, String code) {
  final d = s.adding!;
  return {
    'code': code,
    'name': s.shop,
    'contact': d.contact,
    'cnic': d.cnic,
    'ntn': '',
    'address': d.address,
    'type': d.type,
    'priceTier': shopTypes[d.type] ?? 'b2r',
    'area': s.area,
    'salesman': s.booker,
    'salesmanUid': s.uid,
  };
}

/// Gives each shop its opening balance at the start of [day], in place of the one it had. A shop
/// that is not in the app yet is added together with its balance, so neither is saved alone.
Future<void> saveOpenings(List<OpeningTarget> targets, DateTime day, {String note = ''}) async {
  final user = FirebaseAuth.instance.currentUser;
  if (user == null) throw Exception('Not logged in');
  final col = companyCol('khata_entries');
  // A shop's writes stay in one batch, so it never ends up with two or none.
  const perBatch = 100;
  final code = DateTime.now().millisecondsSinceEpoch.toString().substring(6);
  var n = 0;
  final added = [for (final t in targets) if (t.shop.adding != null) t];
  try {
    for (var i = 0; i < targets.length; i += perBatch) {
      final batch = FirebaseFirestore.instance.batch();
      for (final t in targets.sublist(i, math.min(i + perBatch, targets.length))) {
        if (t.shop.adding != null) {
          batch.set(companyCol('customers').doc(),
              {...newShopRecord(t.shop, 'CUST-$code-${++n}'), 'createdAt': FieldValue.serverTimestamp()});
        }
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
    if (added.isNotEmpty) forgetBookerShops();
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
        if (added.isNotEmpty) AuditChange('New shop', '', t.shop.shop),
      ],
    );
  } else {
    logAudit(
      area: AuditArea.payment,
      action: AuditAction.create,
      refId: '',
      title: 'Opening balances for ${targets.length} shops',
      amount: targets.fold<double>(0, (s, t) => s + t.amount),
      changes: [AuditChange('As at', '', auditValue(_d(day))), if (added.isNotEmpty) AuditChange('New shops', '', '${added.length}'), if (note.trim().isNotEmpty) AuditChange('Note', '', note.trim())],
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
