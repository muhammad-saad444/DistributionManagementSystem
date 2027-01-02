// DP and TP for many products at once, from an Excel (or CSV) sheet: read it, match its rows to
// products, and give each one its new rates from a chosen day.
import 'package:cloud_firestore/cloud_firestore.dart';

import 'package:an_agency/core/account/account.dart';
import 'package:an_agency/core/export/excel_export.dart';
import 'package:an_agency/features/audit/data/audit.dart';
import 'package:an_agency/features/inventory/data/inventory_data.dart';
import 'package:an_agency/features/inventory/data/stock_upload_data.dart';
import 'package:an_agency/features/products/data/rates.dart';

const _names = ['product', 'product name', 'item', 'item name', 'name', 'description', 'sku name', 'article'];
const _codes = ['code', 'product code', 'item code', 'sku', 'barcode'];
const _tps = ['tp', 'trade price', 'b2r', 'sale price', 'price'];
const _b2bs = ['b2b', 'wholesale', 'wholesale price'];
const _b2cs = ['b2c', 'mrp', 'retail', 'retail price', 'consumer price'];

class RateRow {
  final int line;
  final String name;
  final String code;
  final num? dp;
  final num? tp;
  final num? b2b;
  final num? b2c;
  const RateRow({required this.line, required this.name, this.code = '', this.dp, this.tp, this.b2b, this.b2c});
}

/// The rows of a rates sheet. It needs a Product column and a DP column; the heading row is found by
/// itself. Rows with no DP are left alone, so the template can be filled in a part at a time.
(List<RateRow>, List<String>) parseRatesSheet(List<List<Object?>> cells) {
  for (var h = 0; h < cells.length && h < 20; h++) {
    final heads = [for (final v in cells[h]) sheetWords(v)];
    final taken = <int>{};
    int? col(List<String> names) {
      final c = pickColumn(heads, names, taken: taken);
      if (c != null) taken.add(c);
      return c;
    }

    final name = col(_names), dp = col(dpHeads);
    if (name == null || dp == null) continue;
    final code = col(_codes), tp = col(_tps), b2b = col(_b2bs), b2c = col(_b2cs);
    final rows = <RateRow>[];
    final problems = <String>[];
    for (var i = h + 1; i < cells.length; i++) {
      Object? at(int? c) => c == null || c >= cells[i].length ? null : cells[i][c];
      String text(int? c) => (at(c) ?? '').toString().trim();
      final n = text(name);
      if (n.isEmpty || sheetWords(n) == 'total' || text(dp).isEmpty) continue;
      var ok = true;
      num? price(int? c, String label) {
        if (text(c).isEmpty) return null;
        final v = sheetNumber(at(c));
        if (v == null || v < 0) {
          if (ok) problems.add('Row ${i + 1} · $n: $label "${text(c)}" is not a price');
          ok = false;
        }
        return v;
      }

      final row = RateRow(
          line: i + 1, name: n, code: text(code), dp: price(dp, 'DP'), tp: price(tp, 'TP'), b2b: price(b2b, 'B2B'), b2c: price(b2c, 'B2C'));
      if (!ok) continue;
      if (row.dp == 0) {
        problems.add('Row ${i + 1} · $n: the DP is 0');
        continue;
      }
      rows.add(row);
    }
    return (rows, problems);
  }
  throw const StockSheetError('Couldn\'t find the headings. The sheet needs a "Product" column and a "DP" column.');
}

/// A sheet row with its product (null: not in the product list yet) and the rate it gets.
class RateLine {
  final RateRow row;
  final StockProduct? product;
  final ProductRate? was; // the rate it has on the start day
  final ProductRate rate;
  const RateLine(this.row, this.product, this.was, this.rate);

  bool get isNew => product == null;
  bool get same => was?.sameAs(rate) ?? false;
}

class RatesPlan {
  final List<RateLine> lines;
  final List<String> problems;
  const RatesPlan(this.lines, this.problems);
  List<RateLine> get changed => [for (final l in lines) if (!l.isNew && !l.same) l];
  List<RateLine> get added => [for (final l in lines) if (l.isNew) l];
  int get same => lines.where((l) => l.same).length;
}

/// Matches rows to products by code, then by name. Prices the sheet leaves empty stay as they are.
RatesPlan planRates(List<RateRow> rows, List<StockProduct> products, DateTime from, {List<String> problems = const []}) {
  final byCode = {for (final p in products) if (p.code.isNotEmpty) p.code.toLowerCase(): p};
  final byName = {for (final p in products) p.name.toLowerCase(): p};
  final seen = <String>{};
  final lines = <RateLine>[];
  final bad = [...problems];
  for (final r in rows) {
    final p = (r.code.isEmpty ? null : byCode[r.code.toLowerCase()]) ?? byName[r.name.toLowerCase()];
    if (!seen.add(p?.id ?? 'new ${r.name.toLowerCase()}')) {
      bad.add('Row ${r.line} · ${r.name}: this product is in the sheet twice; the first row is used');
      continue;
    }
    final was = p == null ? null : rateOn(p.rates, from);
    final tp = (r.tp ?? 0) > 0 ? r.tp! : was?.tp ?? p?.salePrice ?? 0;
    if (tp <= 0) {
      bad.add('Row ${r.line} · ${r.name}: no TP');
      continue;
    }
    lines.add(RateLine(
      r,
      p,
      was,
      ProductRate(
        from: p == null ? '' : rateDay(from),
        dp: r.dp!,
        tp: tp,
        b2b: r.b2b ?? was?.b2b ?? p?.b2bPrice ?? 0,
        b2c: r.b2c ?? was?.b2c ?? p?.b2cPrice ?? 0,
      ),
    ));
  }
  return RatesPlan(lines, bad);
}

/// Saves the plan. Each product's rates are read again first, so a change made meanwhile isn't lost.
Future<(int, int)> applyRates(RatesPlan plan, {bool addNew = true, String fileName = ''}) async {
  final col = companyCol('products');
  final changed = plan.changed;
  final today = DateTime.now();
  final now = {for (final d in (await col.get()).docs) d.id: d.data()};
  final changes = <AuditChange>[];
  for (var i = 0; i < changed.length; i += 400) {
    final batch = FirebaseFirestore.instance.batch();
    for (final l in changed.skip(i).take(400)) {
      final before = now[l.product!.id];
      if (before == null) continue; // deleted meanwhile
      batch.update(col.doc(l.product!.id), rateFields(addRate(ratesOf(before), l.rate, before: before), today));
      changes.add(AuditChange(l.product!.name, l.was == null ? '' : 'DP ${l.was!.dp}, TP ${l.was!.tp}',
          'DP ${l.rate.dp}, TP ${l.rate.tp} from ${l.rate.from}'));
    }
    await batch.commit();
  }
  var added = 0;
  if (addNew) {
    for (final l in plan.added) {
      await saveProduct({
        'productName': l.row.name,
        'productCode': l.row.code,
        'productCategory': '',
        'productSize': 'Piece',
        'active': true,
        ...rateFields([l.rate], today),
      });
      added++;
    }
  }
  if (changes.isNotEmpty) {
    await logAudit(
      area: AuditArea.product,
      action: AuditAction.edit,
      refId: 'rates',
      title: 'DP and TP from Excel${fileName.isEmpty ? '' : ' ($fileName)'} · ${changes.length} products',
      changes: changes.take(200).toList(),
    );
  }
  await loadProductIndex(fresh: true);
  return (changes.length, added);
}

/// Every active product with its rates, to fill in and upload again.
ExportSheet ratesTemplate(List<StockProduct> products) => ExportSheet(
      name: 'DP and TP',
      headers: const ['Product', 'Code', 'DP (Rs)', 'TP (Rs)', 'B2B (Rs)', 'B2C (Rs)'],
      rows: [
        for (final p in products)
          if (p.active)
            [
              p.name,
              p.code.isEmpty ? null : p.code,
              p.fixedDp && p.costPrice > 0 ? p.costPrice : null,
              p.salePrice > 0 ? p.salePrice : null,
              p.b2bPrice > 0 ? p.b2bPrice : null,
              p.b2cPrice > 0 ? p.b2cPrice : null,
            ],
      ],
    );
