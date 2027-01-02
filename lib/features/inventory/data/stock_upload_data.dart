// Stock from an Excel (or CSV) sheet: read the sheet, match its rows to products, and set each
// product's count to what the sheet says. New products in the sheet can be added on the way.
import 'dart:convert';
import 'dart:typed_data';

import 'package:excel/excel.dart';

import 'package:an_agency/core/export/excel_export.dart';
import 'package:an_agency/features/inventory/data/inventory_data.dart';
import 'package:an_agency/features/products/data/rates.dart';

/// One product line of an uploaded sheet.
class StockSheetRow {
  final int line; // the row number in the sheet, for messages
  final String name;
  final String code;
  final num qty;
  final num? price; // TP, when the sheet has it
  final num? cost;
  final num? dp; // the company's fixed DP
  const StockSheetRow({required this.line, required this.name, this.code = '', required this.qty, this.price, this.cost, this.dp});
}

class StockSheet {
  final List<StockSheetRow> rows;
  final List<String> problems; // rows that couldn't be read
  const StockSheet(this.rows, this.problems);
}

/// Thrown when the sheet has no product or quantity column.
class StockSheetError implements Exception {
  final String message;
  const StockSheetError(this.message);
  @override
  String toString() => message;
}

String sheetWords(Object? v) => (v ?? '').toString().trim().toLowerCase().replaceAll(RegExp(r'[^a-z0-9%]+'), ' ').trim();

// What a column's heading means. A heading counts when it is one of these, or starts with one.
const _nameHeads = ['product', 'product name', 'item', 'item name', 'name', 'description', 'sku name', 'article'];
const _codeHeads = ['code', 'product code', 'item code', 'sku', 'barcode'];
const _qtyHeads = ['quantity', 'qty', 'stock', 'in stock', 'closing', 'closing stock', 'balance', 'on hand', 'units', 'pcs', 'count', 'remaining'];
const _priceHeads = ['tp', 'price', 'trade price', 'rate', 'sale price', 'b2r'];
const dpHeads = ['dp', 'distributor price', 'dist price'];
const _costHeads = ['cost', 'cost price', 'purchase price'];
// Headings that mention stock or price but are money, not a count.
const _notQty = ['value', 'amount', 'price', 'rs', 'cost', 'level', 'rate'];

int _score(String head, List<String> names) {
  if (head.isEmpty) return 0;
  for (var i = 0; i < names.length; i++) {
    if (head == names[i]) return 100 - i;
  }
  for (var i = 0; i < names.length; i++) {
    if (head.startsWith('${names[i]} ')) return 50 - i;
  }
  return 0;
}

int? pickColumn(List<String> heads, List<String> names, {bool Function(String)? unless, Set<int> taken = const {}}) {
  int? best;
  var bestScore = 0;
  for (var c = 0; c < heads.length; c++) {
    if (taken.contains(c) || (unless?.call(heads[c]) ?? false)) continue;
    final s = _score(heads[c], names);
    if (s > bestScore) {
      best = c;
      bestScore = s;
    }
  }
  return best;
}

num? sheetNumber(Object? v) {
  if (v == null) return null;
  if (v is num) return v;
  final s = v.toString().replaceAll(',', '').replaceAll(RegExp(r'rs\.?', caseSensitive: false), '').trim();
  if (s.isEmpty) return null;
  return num.tryParse(s);
}

/// Reads the rows of a sheet. The heading row is found by itself (within the first 20 rows), so a
/// title above it is fine; it needs a product column and a quantity column. Rows with the same
/// product are added together.
StockSheet parseStockSheet(List<List<Object?>> rows) {
  for (var h = 0; h < rows.length && h < 20; h++) {
    final heads = [for (final v in rows[h]) sheetWords(v)];
    final name = pickColumn(heads, _nameHeads);
    if (name == null) continue;
    final qty = pickColumn(heads, _qtyHeads, unless: (x) => x.split(' ').any(_notQty.contains), taken: {name});
    if (qty == null) continue;
    final taken = {name, qty};
    final code = pickColumn(heads, _codeHeads, taken: taken);
    if (code != null) taken.add(code);
    final price = pickColumn(heads, _priceHeads, taken: taken);
    if (price != null) taken.add(price);
    final dp = pickColumn(heads, dpHeads, taken: taken);
    if (dp != null) taken.add(dp);
    final cost = pickColumn(heads, _costHeads, taken: taken);

    final byName = <String, StockSheetRow>{};
    final problems = <String>[];
    Object? at(List<Object?> r, int? c) => c == null || c >= r.length ? null : r[c];
    for (var i = h + 1; i < rows.length; i++) {
      final r = rows[i];
      final n = (at(r, name) ?? '').toString().trim();
      if (n.isEmpty) continue;
      if (sheetWords(n) == 'total' || sheetWords(n).startsWith('total ')) continue; // a totals row
      final q = sheetNumber(at(r, qty));
      if (q == null) {
        final raw = (at(r, qty) ?? '').toString().trim();
        problems.add('Row ${i + 1} · $n: ${raw.isEmpty ? 'no quantity' : '"$raw" is not a number'}');
        continue;
      }
      final key = n.toLowerCase();
      final before = byName[key];
      byName[key] = StockSheetRow(
        line: before?.line ?? i + 1,
        name: before?.name ?? n,
        code: (before?.code.isNotEmpty ?? false) ? before!.code : (at(r, code) ?? '').toString().trim(),
        qty: (before?.qty ?? 0) + q,
        price: before?.price ?? sheetNumber(at(r, price)),
        cost: before?.cost ?? sheetNumber(at(r, cost)),
        dp: before?.dp ?? sheetNumber(at(r, dp)),
      );
    }
    return StockSheet(byName.values.toList(), problems);
  }
  throw const StockSheetError(
      'Couldn\'t find the headings. The sheet needs a "Product" column and a "Quantity" (or "Stock") column.');
}

/// The cells of the first sheet of an .xlsx file, or of a .csv file.
List<List<Object?>> readSheetCells(Uint8List bytes, String fileName) {
  if (fileName.toLowerCase().endsWith('.csv')) return parseCsv(utf8.decode(bytes, allowMalformed: true));
  final Excel book;
  try {
    book = Excel.decodeBytes(bytes);
  } catch (_) {
    throw const StockSheetError("Couldn't open this file. Save it from Excel as .xlsx (or .csv) and try again.");
  }
  // The first sheet that has something in it.
  for (final sheet in book.tables.values) {
    final rows = [
      for (final r in sheet.rows)
        [
          for (final c in r)
            switch (c?.value) {
              null => null,
              IntCellValue(:final value) => value,
              DoubleCellValue(:final value) => value,
              final v => v.toString(),
            },
        ],
    ];
    if (rows.any((r) => r.any((v) => v != null && v.toString().trim().isNotEmpty))) return rows;
  }
  throw const StockSheetError('The file is empty.');
}

/// A small CSV reader: commas (or semicolons), quoted cells, "" inside quotes.
List<List<Object?>> parseCsv(String text) {
  final firstLine = text.split('\n').first;
  final sep = ';'.allMatches(firstLine).length > ','.allMatches(firstLine).length ? ';' : ',';
  final rows = <List<Object?>>[];
  var row = <Object?>[];
  final cell = StringBuffer();
  var quoted = false;
  for (var i = 0; i < text.length; i++) {
    final ch = text[i];
    if (quoted) {
      if (ch == '"' && i + 1 < text.length && text[i + 1] == '"') {
        cell.write('"');
        i++;
      } else if (ch == '"') {
        quoted = false;
      } else {
        cell.write(ch);
      }
    } else if (ch == '"') {
      quoted = true;
    } else if (ch == sep) {
      row.add(cell.toString());
      cell.clear();
    } else if (ch == '\n' || ch == '\r') {
      if (ch == '\r' && i + 1 < text.length && text[i + 1] == '\n') i++;
      row.add(cell.toString());
      cell.clear();
      rows.add(row);
      row = <Object?>[];
    } else {
      cell.write(ch);
    }
  }
  if (cell.isNotEmpty || row.isNotEmpty) {
    row.add(cell.toString());
    rows.add(row);
  }
  return rows;
}

/// A sheet row matched to its product (or to nothing yet: a new product).
class UploadLine {
  final StockSheetRow row;
  final StockProduct? product;
  final num now; // in the chosen warehouse now (0 for a new product)
  const UploadLine(this.row, this.product, this.now);

  bool get isNew => product == null;
  num get change => row.qty - now;
}

class UploadPlan {
  final List<UploadLine> lines;
  final List<StockProduct> missing; // products that aren't in the sheet
  const UploadPlan(this.lines, this.missing);

  List<UploadLine> get changed => [for (final l in lines) if (!l.isNew && l.change != 0) l];
  List<UploadLine> get unchanged => [for (final l in lines) if (!l.isNew && l.change == 0) l];
  List<UploadLine> get added => [for (final l in lines) if (l.isNew) l];
}

/// Matches each row to a product by code first, then by name (any capitals).
UploadPlan planUpload(StockSheet sheet, List<StockProduct> products, String warehouseId) {
  final byCode = {for (final p in products) if (p.code.isNotEmpty) p.code.toLowerCase(): p};
  final byName = {for (final p in products) p.name.toLowerCase(): p};
  final matched = <String>{};
  final lines = <UploadLine>[];
  for (final r in sheet.rows) {
    final p = (r.code.isEmpty ? null : byCode[r.code.toLowerCase()]) ?? byName[r.name.trim().toLowerCase()];
    if (p != null && matched.contains(p.id)) continue; // the same product twice (by code and by name)
    if (p != null) matched.add(p.id);
    lines.add(UploadLine(r, p, p?.inWarehouse(warehouseId) ?? 0));
  }
  lines.sort((a, b) => a.row.line.compareTo(b.row.line));
  return UploadPlan(lines, [for (final p in products) if (p.active && !matched.contains(p.id)) p]);
}

/// What an upload did.
class UploadResult {
  final int changed;
  final int added;
  const UploadResult(this.changed, this.added);
}

/// Saves the upload: adds the new products (if [addNew]), then sets every matched product's count
/// in [warehouseId] (and, with [zeroMissing], every product not in the sheet to 0). Before stock is
/// tracked, the sheet becomes the opening stock (in Main).
Future<UploadResult> applyStockUpload(
  UploadPlan plan, {
  required String warehouseId,
  bool addNew = true,
  bool zeroMissing = false,
  String fileName = '',
}) async {
  final note = fileName.isEmpty ? 'Stock sheet uploaded' : 'Stock sheet uploaded ($fileName)';
  final targets = <String, num>{}; // product id → count
  var added = 0;
  if (addNew) {
    for (final l in plan.added) {
      final r = l.row;
      final id = await saveProduct({
        'productName': r.name.trim(),
        'productCode': r.code,
        'productCategory': '',
        'productSize': '',
        'pricing': 'fixed',
        'dbPrice': r.price ?? 0,
        if ((r.dp ?? 0) > 0 && (r.price ?? 0) > 0) ...rateFields([ProductRate(dp: r.dp!, tp: r.price!)], DateTime.now()),
        if (r.cost != null) 'costPrice': r.cost,
        'active': true,
      });
      targets[id] = r.qty;
      added++;
    }
  }
  for (final l in plan.lines) {
    if (!l.isNew) targets[l.product!.id] = l.row.qty;
  }
  if (zeroMissing) {
    for (final p in plan.missing) {
      targets[p.id] = 0;
    }
  }

  final products = await loadProductIndex(fresh: true);
  final started = await ensureStockTracking();
  if (started == null) {
    // Stock isn't tracked yet: what the sheet says is the opening stock, the rest keep the count
    // worked out for them.
    final (rows, at) = await computeOpeningStock();
    await startStockTracking({for (final r in rows) r.product: targets[r.product.id] ?? r.suggested}, at);
    return UploadResult(targets.length, added);
  }
  final counts = {for (final p in products.all) if (targets.containsKey(p.id)) p: targets[p.id]!};
  final changed = await setStockCounts(counts, warehouseId: warehouseId, note: note);
  return UploadResult(changed, added);
}

/// Every product with what is in stock, as a sheet that can be filled in and uploaded again.
ExportSheet stockTemplateSheet(List<StockProduct> products, String warehouseId) => ExportSheet(
      name: 'Stock',
      headers: const ['Product', 'Code', 'Quantity', 'TP (Rs)', 'Cost (Rs)'],
      rows: [
        for (final p in products)
          if (p.active) [p.name, p.code.isEmpty ? null : p.code, p.inWarehouse(warehouseId), p.salePrice, p.costPrice > 0 ? p.costPrice : null],
      ],
    );
