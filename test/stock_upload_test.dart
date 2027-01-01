// Stock from an uploaded sheet: finding the columns, reading rows, and matching them to products.
import 'package:an_agency/core/account/account.dart';
import 'package:an_agency/features/inventory/data/inventory_data.dart';
import 'package:an_agency/features/inventory/data/stock_upload_data.dart';
import 'package:an_agency/core/export/excel_export.dart';
import 'package:flutter_test/flutter_test.dart';

StockProduct _p(String id, String name, {String code = '', num stock = 0, Map<String, num> by = const {}}) => StockProduct(
    id: id, name: name, code: code, supplier: '', category: '', size: '', salePrice: 100, costPrice: 80, stock: stock, baseSize: 0, stockBy: by);

void main() {
  test('finds the headings under a title and reads the rows', () {
    final sheet = parseStockSheet([
      ['Bridge Asia stock', null],
      [null],
      ['Sr', 'Item Name', 'Item Code', 'Rate', 'Closing Stock', 'Stock Value'],
      [1, 'Soap', 'S1', '95', '1,200', 114000],
      [2, 'soap', '', null, 30, null], // the same product again: added together
      [3, 'Shampoo', 'SH', 210.5, '', null], // no quantity
      [4, 'Biscuit', null, null, 'ten', null],
      [null, 'Total', null, null, 1230, null],
    ]);
    expect(sheet.rows.map((r) => r.name), ['Soap']);
    expect(sheet.rows.single.qty, 1230);
    expect(sheet.rows.single.code, 'S1');
    expect(sheet.rows.single.price, 95);
    expect(sheet.problems.length, 2);
    expect(sheet.problems.first, contains('no quantity'));
  });

  test('a sheet without a quantity column is refused', () {
    expect(() => parseStockSheet([['Product', 'Price'], ['Soap', 10]]), throwsA(isA<StockSheetError>()));
  });

  test('the exported stock sheet can be uploaded again', () {
    final xlsx = buildXlsx(title: 'Stock sheet', company: 'Test', sheets: [
      stockTemplateSheet([_p('a', 'Soap', code: 'S1', stock: 12)], mainWarehouseId),
    ]);
    final sheet = parseStockSheet(readSheetCells(xlsx, 'stock.xlsx'));
    expect(sheet.rows.single.name, 'Soap');
    expect(sheet.rows.single.qty, 12);
    expect(sheet.rows.single.price, 100);
  });

  test('csv files, with quotes', () {
    final rows = parseCsv('Product,Qty\r\n"Soap, large",5\n"Say ""hi""",2\n');
    expect(parseStockSheet(rows).rows.map((r) => '${r.name}=${r.qty}'), ['Soap, large=5', 'Say "hi"=2']);
  });

  test('rows match products by code, then name; the rest are new', () {
    final products = [_p('a', 'Soap', code: 'S1', stock: 10), _p('b', 'Shampoo', stock: 4), _p('c', 'Biscuit', stock: 7)];
    final plan = planUpload(
      const StockSheet([
        StockSheetRow(line: 2, name: 'Soap bar', code: 's1', qty: 15),
        StockSheetRow(line: 3, name: 'shampoo', qty: 4),
        StockSheetRow(line: 4, name: 'Toothpaste', qty: 9),
      ], []),
      products,
      mainWarehouseId,
    );
    expect(plan.changed.single.product!.id, 'a');
    expect(plan.changed.single.change, 5);
    expect(plan.unchanged.single.product!.id, 'b');
    expect(plan.added.single.row.name, 'Toothpaste');
    expect(plan.missing.single.id, 'c');
  });

  test('counts are per warehouse', () {
    final p = _p('a', 'Soap', stock: 10, by: {'main': 6, 'north': 4});
    final plan = planUpload(const StockSheet([StockSheetRow(line: 2, name: 'Soap', qty: 9)], []), [p], 'north');
    expect(plan.changed.single.now, 4);
    expect(plan.changed.single.change, 5);
  });

  test('modules added later are on for companies saved before them', () {
    expect(modulesFrom({'crm': true, 'purchases': false}), {'crm', 'accounts', 'salesorders', 'purchaseorders'});
    expect(modulesFrom({'crm': true, 'accounts': false, 'salesorders': false, 'purchaseorders': false}), {'crm'});
    expect(modulesFrom(null), allModules.toSet());
  });
}
