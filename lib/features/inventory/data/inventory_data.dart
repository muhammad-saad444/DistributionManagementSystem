// Stock, purchases and supplier balances.
//
// How stock moves:
//   - Each product has a running `stock` count (units on hand).
//   - Every change to it is written together with a row in `stock_moves`, in one batch, so the
//     count and its history always agree:
//       opening        – the count admin entered when stock tracking started
//       purchase       – goods received from a supplier (+)
//       purchase_return– goods sent back to a supplier (−)
//       sale           – a booker's invoice: QTY + FOC/bonus (−)
//       sale_change    – an invoice edited or a shop return processed (difference, ±)
//       sale_cancel    – an invoice deleted (+)
//       adjust         – a stock count, damage or expiry correction (±)
//   - Each invoice remembers what it took out of stock (`stockApplied`: productId → units), so an
//     edit, return or delete only moves the difference.
//
// Collections:
//   - `settings/stock`: { startedAt } – when stock tracking began. Before that nothing is tracked.
//   - `purchases`: supplier bills and returns, with lines and the cost of each unit.
//   - `supplier_payments`: money paid to suppliers.
//   - `stock_moves`: the history described above.
// Queries filter on a single field and sort on the device, so no composite indexes are needed.
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:an_agency/core/account/account.dart';
import 'package:an_agency/features/audit/data/audit.dart';
import 'package:an_agency/features/products/data/packs.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/foundation.dart';
import 'package:an_agency/features/products/data/price_tiers.dart';
import 'package:an_agency/features/khata/data/khata_revision.dart';
import 'package:an_agency/core/providers/shared_lists.dart';
import 'package:an_agency/core/data/fast_firestore.dart';
import 'package:an_agency/features/products/data/rates.dart';
export 'package:an_agency/features/products/data/price_tiers.dart';

final _db = FirebaseFirestore.instance;

DateTime? _asDate(dynamic v) {
  if (v is Timestamp) return v.toDate();
  if (v is DateTime) return v;
  return null;
}

num _asNum(dynamic v) => v is num ? v : (num.tryParse('${v ?? ''}'.trim()) ?? 0);

String _who() => FirebaseAuth.instance.currentUser?.email ?? '';

// =============================================================================
// Products
// =============================================================================

class StockProduct {
  final String id;
  final String name;
  final String supplier;
  final String category;
  final String size;
  final String brand; // brand or principal company, for grouping (optional)
  final String code; // the product code (optional)
  final bool active; // inactive products are hidden from new bills and invoices
  final num reorderLevel; // warn when stock falls to this (0 = no warning)
  // How TP is set. Profit % (markup): every purchase sets TP = cost + markupPct%. Fixed: TP is typed
  // (e.g. a principal's printed trade price) and purchases only change the cost.
  final bool fixedTp;
  final num markupPct;
  final num salePrice; // dbPrice: the trade price bookers sell at
  final num b2bPrice; // wholesale price (0 = sells at TP)
  final num b2cPrice; // consumer price / MRP, saved as retailPrice (0 = sells at TP)
  final num? b2bMarkupPct; // profit % products: the B2B and B2C profit %, when set
  final num? b2cMarkupPct;
  final num costPrice; // what a unit costs: the fixed DP, else the last purchase cost (0 until the first purchase)
  final num lastCost; // the last purchase cost, whatever the DP
  final List<ProductRate> rates; // fixed DP and TP products: every rate, oldest first (empty for others)
  final num? stock; // null until stock tracking starts; the total across warehouses
  final num baseSize; // the old "Base Size" field, used to suggest opening stock
  // Units per warehouse id. Stock from before warehouses existed isn't in here: it counts as Main.
  final int perCarton; // units in a carton (0 = not sold by the carton)
  final Map<String, num> stockBy;

  const StockProduct({
    required this.id,
    required this.name,
    required this.supplier,
    required this.category,
    required this.size,
    this.brand = '',
    this.code = '',
    this.active = true,
    this.reorderLevel = 0,
    this.fixedTp = true,
    this.markupPct = 0,
    required this.salePrice,
    this.b2bPrice = 0,
    this.b2cPrice = 0,
    this.b2bMarkupPct,
    this.b2cMarkupPct,
    required this.costPrice,
    num? lastCost,
    this.rates = const [],
    required this.stock,
    required this.baseSize,
    this.stockBy = const {},
    this.perCarton = 0,
  }) : lastCost = lastCost ?? costPrice;

  factory StockProduct.fromDoc(DocumentSnapshot<Map<String, dynamic>> doc) =>
      StockProduct.fromMap(doc.id, doc.data() ?? const {});

  factory StockProduct.fromMap(String id, Map<String, dynamic> m) {
    final rates = hasFixedDp(m) ? ratesOf(m) : const <ProductRate>[];
    final rate = rateOn(rates, DateTime.now());
    return StockProduct(
      id: id,
      name: (m['productName'] ?? '').toString().trim(),
      supplier: (m['productSupplier'] ?? '').toString(),
      category: (m['productCategory'] ?? '').toString(),
      size: (m['productSize'] ?? '').toString(),
      brand: (m['brand'] ?? '').toString(),
      code: (m['productCode'] ?? '').toString().trim(),
      active: m['active'] != false,
      reorderLevel: _asNum(m['reorderLevel']),
      // Products from before pricing modes keep the TP they were given.
      fixedTp: m['pricing'] != 'markup',
      markupPct: _asNum(m['markupPct']),
      salePrice: rate?.tp ?? _asNum(m['dbPrice'] ?? m['dbPrie']),
      b2bPrice: rate?.b2b ?? _asNum(m['b2bPrice']),
      b2cPrice: rate?.b2c ?? _asNum(m['retailPrice']),
      b2bMarkupPct: m['b2bMarkupPct'] is num ? m['b2bMarkupPct'] as num : null,
      b2cMarkupPct: m['b2cMarkupPct'] is num ? m['b2cMarkupPct'] as num : null,
      costPrice: rate?.dp ?? _asNum(m['costPrice']),
      lastCost: _asNum(m['costPrice']),
      rates: rates,
      stock: m['stock'] is num ? m['stock'] as num : null,
      baseSize: _asNum(m['baseSize']),
      stockBy: m['stockBy'] is Map
          ? {for (final e in (m['stockBy'] as Map).entries) e.key.toString(): _asNum(e.value)}
          : const {},
      perCarton: perCartonOf(m),
    );
  }

  num get onHand => stock ?? 0;

  /// Whether the product has a fixed DP (and TP).
  bool get fixedDp => rates.isNotEmpty;

  /// What a unit sold on [day] cost: that day's DP, else the last purchase cost.
  num costOn(DateTime day) => rateOn(rates, day)?.dp ?? costPrice;

  /// The fixed DP in force on [day], or null when there was none.
  num? dpOn(DateTime day) => dpInForce(rates, day);

  bool get isLow => reorderLevel > 0 && stock != null && onHand <= reorderLevel;
  num get stockValue => onHand > 0 ? onHand * costPrice : 0;

  /// Units in one warehouse. Every stock change updates both the total and its warehouse, so
  /// whatever of the total isn't assigned to a warehouse is the stock from before warehouses
  /// existed, which is in Main.
  num inWarehouse(String warehouseId) {
    final assigned = stockBy.values.fold<num>(0, (s, v) => s + v);
    return (stockBy[warehouseId] ?? 0) + (warehouseId == mainWarehouseId ? onHand - assigned : 0);
  }
}

// =============================================================================
// Warehouses
// =============================================================================

/// Every company has Main, even before anyone sets warehouses up (it holds all older stock).
const mainWarehouseId = 'main';

class Warehouse {
  final String id;
  final String name;
  final String address;
  final String inCharge;
  final String phone;
  final bool active;
  const Warehouse({
    required this.id,
    required this.name,
    this.address = '',
    this.inCharge = '',
    this.phone = '',
    this.active = true,
  });

  factory Warehouse.fromDoc(DocumentSnapshot<Map<String, dynamic>> doc) {
    final m = doc.data() ?? const {};
    return Warehouse(
      id: doc.id,
      name: (m['name'] ?? '').toString().trim(),
      address: (m['address'] ?? '').toString().trim(),
      inCharge: (m['inCharge'] ?? '').toString().trim(),
      phone: (m['phone'] ?? '').toString().trim(),
      active: m['active'] != false,
    );
  }

  Map<String, dynamic> toMap() => {'name': name, 'address': address, 'inCharge': inCharge, 'phone': phone, 'active': active};
}

List<Warehouse>? _warehouseCache;
String? _warehouseCacheCompany;

/// The company's warehouses, Main first ([activeOnly]: leave out switched-off ones).
Future<List<Warehouse>> loadWarehouses({bool activeOnly = false, bool fresh = false}) async {
  if (fresh || _warehouseCache == null || _warehouseCacheCompany != Account.companyId) {
    final snap = await companyCol('warehouses').get();
    final list = snap.docs.map(Warehouse.fromDoc).where((w) => w.name.isNotEmpty).toList();
    if (!list.any((w) => w.id == mainWarehouseId)) list.add(const Warehouse(id: mainWarehouseId, name: 'Main warehouse'));
    list.sort((a, b) => a.id == mainWarehouseId ? -1 : (b.id == mainWarehouseId ? 1 : a.name.toLowerCase().compareTo(b.name.toLowerCase())));
    _warehouseCache = list;
    _warehouseCacheCompany = Account.companyId;
  }
  return [for (final w in _warehouseCache!) if (!activeOnly || w.active || w.id == mainWarehouseId) w];
}

/// Warehouse names by id, for labels (unknown ids show as the id).
Future<Map<String, String>> warehouseNames() async => {for (final w in await loadWarehouses()) w.id: w.name};

/// Adds a warehouse (empty [Warehouse.id]) or saves changes to one. Main can't be switched off.
Future<void> saveWarehouse(Warehouse w) async {
  final data = {...w.toMap(), if (w.id == mainWarehouseId) 'active': true};
  if (w.id.isEmpty) {
    await companyCol('warehouses').add({...data, 'createdAt': FieldValue.serverTimestamp()});
  } else {
    await companyCol('warehouses').doc(w.id).set(data, SetOptions(merge: true));
  }
  _warehouseCache = null;
}

/// The warehouse a booker's sales come from (their assigned one, else Main).
Future<String> warehouseForBooker(String? assigned) async {
  if (assigned == null || assigned.isEmpty) return mainWarehouseId;
  final all = await loadWarehouses();
  return all.any((w) => w.id == assigned && w.active) ? assigned : mainWarehouseId;
}

/// The signed-in booker's warehouse.
Future<String> myWarehouseId() => warehouseForBooker(Account.user?.warehouseId);

/// Sets the warehouse a booker sells from.
Future<void> assignBookerWarehouse(String uid, String warehouseId) =>
    _db.collection('users').doc(uid).update({'warehouseId': warehouseId});

/// Products by lower-case name. Invoices refer to products by name, so this is how a sale finds
/// the product it takes stock from.
class ProductIndex {
  final List<StockProduct> all;
  final Map<String, StockProduct> _byName;
  /// Each product's saved fields by lower-case name, for the invoice screen's prices and schemes.
  final Map<String, Map<String, dynamic>> _data;
  ProductIndex(this.all, {Map<String, Map<String, dynamic>> data = const {}})
      : _byName = {for (final p in all) p.name.toLowerCase(): p},
        _data = data;

  StockProduct? byName(String name) => _byName[name.trim().toLowerCase()];

  /// The product's saved fields (prices, size, scheme), or null if it isn't in the list.
  Map<String, dynamic>? dataByName(String name) => _data[name.trim().toLowerCase()];
}

ProductIndex? _productCache;
DateTime? _productCacheAt;
String? _productCacheCompany;

/// Every product, from the shared list, which keeps itself up to date. [fresh] asks the server again:
/// for code that works out new stock or costs from what it reads.
Future<ProductIndex> loadProductIndex({bool fresh = false}) async {
  final shared = fresh ? null : _sharedIndex();
  if (shared != null) return shared;
  // Not confirmed by the server yet (a weak signal): what was read in the last few minutes will do.
  final at = _productCacheCompany == Account.companyId ? _productCacheAt : null;
  if (!fresh && _productCache != null && at != null && DateTime.now().difference(at).inMinutes < 5) {
    return _productCache!;
  }
  // One read at a time: callers arriving while it's on its way share it.
  if (!fresh && _productLoading != null && _productLoadingCompany == Account.companyId) return _productLoading!;
  _productLoadingCompany = Account.companyId;
  final loading = _readProductIndex(fresh: fresh);
  _productLoading = loading;
  try {
    return await loading;
  } finally {
    if (identical(_productLoading, loading)) _productLoading = null;
  }
}

Future<ProductIndex>? _productLoading;
String? _productLoadingCompany;

List<SharedDoc>? _indexedDocs;
ProductIndex? _index;

/// The shared list's products by name, worked out once for each change of the list.
ProductIndex? _sharedIndex() {
  final docs = docsNow(productsList);
  if (docs == null) return null;
  if (!identical(docs, _indexedDocs)) {
    _index = productIndexOf(docs);
    _indexedDocs = docs;
  }
  return _index;
}

Future<ProductIndex> _readProductIndex({required bool fresh}) async {
  Future<List<SharedDoc>> read() async => (await quickQuery(companyCol('products'))).docs;
  final docs = fresh
      ? await read()
      : await sharedDocs(productsList,
          wait: const Duration(seconds: 4),
          orElse: () async => (await companyCol('products').get(const GetOptions(source: Source.cache))).docs);
  _productCache = productIndexOf(docs);
  _productCacheAt = DateTime.now();
  _productCacheCompany = Account.companyId;
  return _productCache!;
}

ProductIndex productIndexOf(List<SharedDoc> docs) {
  final list = docs.map(StockProduct.fromDoc).where((p) => p.name.isNotEmpty).toList()
    ..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
  final data = <String, Map<String, dynamic>>{};
  for (final d in docs) {
    final name = (d.data()['productName'] ?? '').toString().trim().toLowerCase();
    if (name.isNotEmpty) data.putIfAbsent(name, d.data);
  }
  return ProductIndex(list, data: data);
}

/// The last loaded products, without waiting (for showing stock next to search results).
ProductIndex? get cachedProductIndex => _sharedIndex() ?? (_productCacheCompany == Account.companyId ? _productCache : null);

void _forgetProducts() => _productCacheAt = null;

/// TP for a cost and a profit % on cost, to the paisa: 9 at 5% is 9.45.
num tpFromCost(num cost, num markupPct) => (cost * (100 + markupPct)).round() / 100;

/// Another product already using [name] (any capitals), or null. [exceptId] skips the product
/// being edited.
Future<StockProduct?> findDuplicateProduct(String name, {String? exceptId}) async {
  final p = (await loadProductIndex(fresh: true)).byName(name);
  return p == null || p.id == exceptId ? null : p;
}

/// Adds a product, or updates the one with [id]. [openingStock] is only used when adding: once
/// stock is tracked it goes into Main as an opening stock move; before that it's kept as the old
/// "Base Size", which the stock setup screen offers as the starting count.
Future<String> saveProduct(Map<String, dynamic> data, {String? id, num openingStock = 0}) async {
  final name = (data['productName'] ?? '').toString().trim();
  final fields = {...data, 'productName': name, 'productName_lower': name.toLowerCase()};
  final col = companyCol('products');
  if (id != null) {
    final before = (await col.doc(id).get()).data();
    await col.doc(id).update(fields);
    _forgetProducts();
    // Price and scheme changes matter for money: keep a record of them.
    final diff = fieldChanges(before, fields, const {
      'productName': 'Name',
      'dpPrice': 'DP',
      'dbPrice': 'TP',
      'b2bPrice': 'Wholesale price',
      'retailPrice': 'Retail price',
      'markupPct': 'Markup %',
      'pricing': 'Pricing',
      'schemeBuy': 'Scheme buy',
      'schemeFree': 'Scheme free',
      'active': 'Active',
      'taxRate': 'Sales tax %',
    });
    if (diff.isNotEmpty) {
      await logAudit(area: AuditArea.product, action: AuditAction.edit, refId: id, title: 'Product · $name', changes: diff);
    }
    return id;
  }
  final added = await col.add({
    ...fields,
    'baseSize': openingStock == 0 ? '' : '$openingStock',
    'createdAt': FieldValue.serverTimestamp(),
  });
  if (openingStock != 0) {
    await setNewProductStock(added.id, name, openingStock, unitCost: num.tryParse('${fields['costPrice'] ?? 0}') ?? 0);
  }
  _forgetProducts();
  return added.id;
}

// =============================================================================
// Tracking start
// =============================================================================

// A getter, not a final: it must follow whichever company is open.
DocumentReference<Map<String, dynamic>> get _settingsRef => companyCol('settings').doc('stock');
DateTime? _startedAt;
bool _startedKnown = false;
String? _startedCompany; // the company _startedAt belongs to

/// When stock tracking began, or null if admin hasn't set up opening stock yet.
Future<DateTime?> stockStartedAt({bool fresh = false}) async {
  // Once started it never goes back, so only the "not started" answer needs re-checking.
  if (_startedCompany != Account.companyId) _startedKnown = false;
  if (_startedKnown && (_startedAt != null || !fresh)) return _startedAt;
  final snap = await _settingsRef.get();
  _startedAt = _asDate(snap.data()?['startedAt']);
  _startedKnown = true;
  _startedCompany = Account.companyId;
  return _startedAt;
}

// =============================================================================
// Stock moves
// =============================================================================

class StockMove {
  final String id;
  final String productId;
  final String productName;
  final String type;
  final num qty; // + in, − out
  final num unitCost;
  final DateTime date;
  final String ref; // invoice or bill number
  final String party; // shop or supplier
  final String note;
  final String by;
  final String warehouseId; // moves from before warehouses existed were all Main

  const StockMove({
    required this.id,
    required this.productId,
    required this.productName,
    required this.type,
    required this.qty,
    required this.unitCost,
    required this.date,
    required this.ref,
    required this.party,
    required this.note,
    required this.by,
    this.warehouseId = mainWarehouseId,
  });

  factory StockMove.fromDoc(DocumentSnapshot<Map<String, dynamic>> doc) {
    final m = doc.data() ?? const {};
    return StockMove(
      id: doc.id,
      productId: (m['productId'] ?? '').toString(),
      productName: (m['productName'] ?? '').toString(),
      type: (m['type'] ?? '').toString(),
      qty: _asNum(m['qty']),
      unitCost: _asNum(m['unitCost']),
      date: _asDate(m['date']) ?? _asDate(m['createdAt']) ?? DateTime(2000),
      ref: (m['ref'] ?? '').toString(),
      party: (m['party'] ?? '').toString(),
      note: (m['note'] ?? '').toString(),
      by: (m['by'] ?? '').toString(),
      warehouseId: (m['warehouseId'] ?? '').toString().isEmpty ? mainWarehouseId : m['warehouseId'].toString(),
    );
  }

  String get label => switch (type) {
        'opening' => 'Opening stock',
        'purchase' => 'Purchase',
        'purchase_return' => 'Returned to supplier',
        'sale' => 'Sale',
        'sale_change' => 'Invoice changed',
        'sale_cancel' => 'Invoice deleted',
        'adjust' => 'Adjustment',
        'transfer_out' => 'Transferred out',
        'transfer_in' => 'Transferred in',
        _ => type,
      };
}

/// Adds one product's stock change in one warehouse, and its history row, to [batch]. The total
/// and the warehouse's own count always change together.
void _move(
  WriteBatch batch, {
  required StockProduct product,
  required String type,
  required num qty,
  String warehouseId = mainWarehouseId,
  bool changesTotal = true, // false for transfers: the company total stays the same
  num? unitCost,
  DateTime? date,
  String ref = '',
  String party = '',
  String note = '',
  String sourceId = '',
}) {
  if (qty == 0) return;
  batch.update(companyCol('products').doc(product.id), {
    if (changesTotal) 'stock': FieldValue.increment(qty),
    'stockBy.$warehouseId': FieldValue.increment(qty),
  });
  batch.set(companyCol('stock_moves').doc(), {
    'productId': product.id,
    'productName': product.name,
    'warehouseId': warehouseId,
    'type': type,
    'qty': qty,
    'unitCost': unitCost ?? product.costPrice,
    'date': Timestamp.fromDate(date ?? DateTime.now()),
    'ref': ref,
    'party': party,
    'note': note,
    'sourceId': sourceId,
    'by': _who(),
    'createdAt': FieldValue.serverTimestamp(),
  });
}

/// One product's history, newest first.
Future<List<StockMove>> loadStockMoves(String productId) async {
  final snap = await companyCol('stock_moves').where('productId', isEqualTo: productId).get();
  return snap.docs.map(StockMove.fromDoc).toList()..sort((a, b) => b.date.compareTo(a.date));
}

// =============================================================================
// Sales (booker invoices)
// =============================================================================

/// Units an invoice takes out of stock per product id: QTY − returned in good condition +
/// FOC/bonus. Damaged or expired returns (`damagedQty`) don't come back into stock.
Map<String, num> invoiceUnits(List? items, ProductIndex products) {
  final out = <String, num>{};
  for (final it in items ?? const []) {
    if (it is! Map) continue;
    final p = products.byName((it['Product Name'] ?? '').toString());
    if (p == null) continue;
    final goodBack = _asNum(it['returnQty']) - _asNum(it['damagedQty']);
    final units = _asNum(it['QTY']) - goodBack + _asNum(it['BNS'] ?? it['FOC']);
    if (units != 0) out[p.id] = (out[p.id] ?? 0) + units;
  }
  return out;
}

/// What an invoice as stored has already taken out of stock.
Map<String, num> _appliedUnits(Map<String, dynamic>? invoice, DateTime startedAt, ProductIndex products) {
  if (invoice == null) return {};
  final applied = invoice['stockApplied'];
  if (applied is Map) return {for (final e in applied.entries) e.key.toString(): _asNum(e.value)};
  // Invoices from before tracking started are already counted in the opening stock.
  final created = _asDate(invoice['createdAt']);
  if (created == null || created.isBefore(startedAt)) return invoiceUnits(invoice['items'] as List?, products);
  return {}; // made after tracking started by an older app version: not applied yet
}

/// What an invoice took out of stock, and from which warehouse. Saved on the invoice as
/// `stockApplied` and `stockWarehouse` (see [InvoiceStock.fields]).
class InvoiceStock {
  final Map<String, num> applied;
  final String warehouseId;
  const InvoiceStock(this.applied, this.warehouseId);

  Map<String, dynamic> get fields => {'stockApplied': applied, 'stockWarehouse': warehouseId};
}

/// The warehouse an invoice already took its stock from (older invoices: Main).
String _invoiceWarehouse(Map<String, dynamic>? invoice) {
  final w = (invoice?['stockWarehouse'] ?? invoice?['warehouseId'] ?? '').toString();
  return w.isEmpty ? mainWarehouseId : w;
}

/// Adds the stock changes for creating, changing or deleting one invoice to [batch].
/// [before] is the invoice as stored now (null when new); [afterItems] its new items (null when
/// deleted); [warehouseId] where the stock comes from (default: where it came from before, or
/// Main). Returns what to save on the invoice, or null if stock tracking is off.
Future<InvoiceStock?> addInvoiceStockMoves(
  WriteBatch batch, {
  Map<String, dynamic>? before,
  List? afterItems,
  required bool deleting,
  required String invoiceId,
  required String invoiceNo,
  required String shop,
  String? warehouseId,
}) async {
  final started = await ensureStockTracking();
  if (started == null) return null;
  // The list already on the phone (only ids and pack sizes are used here), unless a line names a
  // product it doesn't have yet.
  var products = cachedProductIndex ?? await loadProductIndex();
  bool known(dynamic it) => it is! Map || '${it['Product Name'] ?? ''}'.trim().isEmpty || products.byName('${it['Product Name']}') != null;
  if (!(afterItems ?? const []).every(known)) products = await loadProductIndex(fresh: true);
  final byId = {for (final p in products.all) p.id: p};
  final had = _appliedUnits(before, started, products);
  final want = deleting ? <String, num>{} : invoiceUnits(afterItems, products);
  final hadIn = _invoiceWarehouse(before);
  final wantIn = warehouseId ?? hadIn;
  final type = before == null ? 'sale' : (deleting ? 'sale_cancel' : 'sale_change');
  void move(StockProduct p, num qty, String w) =>
      _move(batch, product: p, type: type, qty: qty, warehouseId: w, ref: 'Invoice #$invoiceNo', party: shop, sourceId: invoiceId);
  for (final id in {...had.keys, ...want.keys}) {
    final p = byId[id];
    if (p == null) continue;
    if (hadIn == wantIn) {
      move(p, -((want[id] ?? 0) - (had[id] ?? 0)), wantIn);
    } else {
      // The invoice moved to another warehouse: give it all back to the old one, take from the new.
      move(p, had[id] ?? 0, hadIn);
      move(p, -(want[id] ?? 0), wantIn);
    }
  }
  if (want.isNotEmpty || had.isNotEmpty) _forgetProducts();
  return InvoiceStock(want, wantIn);
}

/// Saves a change to an existing invoice (edit or shop return) and moves stock by the difference.
Future<void> updateInvoiceWithStock(String invoiceId, Map<String, dynamic> changes) async {
  final ref = companyCol('invoices').doc(invoiceId);
  final before = (await ref.get()).data();
  final batch = _db.batch();
  final items = changes.containsKey('items') ? changes['items'] as List? : before?['items'] as List?;
  final stock = await addInvoiceStockMoves(
    batch,
    before: before,
    afterItems: items,
    deleting: false,
    invoiceId: invoiceId,
    invoiceNo: (before?['invoiceNumber'] ?? '').toString(),
    shop: (changes['customer'] ?? before?['customer'] ?? '').toString(),
  );
  batch.update(ref, {...changes, ...?stock?.fields});
  await batch.commit();
  khataChanged();
}

/// Deletes an invoice and puts what it took back into stock.
Future<void> deleteInvoiceWithStock(String invoiceId) async {
  final ref = companyCol('invoices').doc(invoiceId);
  final before = (await ref.get()).data();
  final batch = _db.batch();
  await addInvoiceStockMoves(
    batch,
    before: before,
    deleting: true,
    invoiceId: invoiceId,
    invoiceNo: (before?['invoiceNumber'] ?? '').toString(),
    shop: (before?['customer'] ?? '').toString(),
  );
  batch.delete(ref);
  await batch.commit();
  khataChanged();
}

/// Takes stock for invoices made after tracking started that didn't (e.g. booked on an older
/// app version, or the booker's save couldn't update stock). Returns how many it fixed.
Future<int> applyUntrackedInvoices() async {
  final started = await stockStartedAt(fresh: true);
  if (started == null) return 0;
  final snap = await companyCol('invoices').where('createdAt', isGreaterThanOrEqualTo: Timestamp.fromDate(started)).get();
  final todo = snap.docs.where((d) => d.data()['stockApplied'] is! Map).toList();
  if (todo.isEmpty) return 0;
  // Older app versions don't say which warehouse: use the booker's assigned one.
  final assigned = {
    for (final u in await _db.collection('users').where('companyId', isEqualTo: Account.companyId).get().then((s) => s.docs))
      u.id: (u.data()['warehouseId'] ?? '').toString(),
  };
  var done = 0;
  for (final doc in todo) {
    final data = doc.data();
    final batch = _db.batch();
    final stock = await addInvoiceStockMoves(
      batch,
      before: null,
      afterItems: data['items'] as List?,
      deleting: false,
      invoiceId: doc.id,
      invoiceNo: (data['invoiceNumber'] ?? '').toString(),
      shop: (data['customer'] ?? '').toString(),
      warehouseId: (data['warehouseId'] ?? '').toString().isNotEmpty
          ? data['warehouseId'].toString()
          : await warehouseForBooker(assigned[(data['userId'] ?? '').toString()]),
    );
    batch.update(doc.reference, stock?.fields ?? {'stockApplied': {}});
    await batch.commit();
    done++;
  }
  if (done > 0) debugPrint('Stock: applied $done untracked invoice(s)');
  return done;
}

// =============================================================================
// Opening stock
// =============================================================================

class OpeningRow {
  final StockProduct product;
  final num soldBefore; // QTY + FOC on invoices so far, minus returns
  final num boughtBefore; // purchase bills saved before tracking started, minus returns
  const OpeningRow(this.product, this.soldBefore, [this.boughtBefore = 0]);

  /// Base Size plus what was bought, minus what was sold. Never below 0.
  num get suggested {
    final n = product.baseSize + boughtBefore - soldBefore;
    return n < 0 ? 0 : n;
  }
}

/// Works out a suggested opening count for every product, and the moment it was worked out
/// (invoices after that moment are taken out of stock once tracking starts).
Future<(List<OpeningRow>, DateTime)> computeOpeningStock() async {
  final at = DateTime.now();
  final products = await loadProductIndex(fresh: true);
  final invoices = await companyCol('invoices').get();
  final sold = <String, num>{};
  for (final d in invoices.docs) {
    invoiceUnits(d.data()['items'] as List?, products).forEach((id, u) => sold[id] = (sold[id] ?? 0) + u);
  }
  final bought = await _purchasedBeforeTracking();
  return ([for (final p in products.all) OpeningRow(p, sold[p.id] ?? 0, bought[p.id] ?? 0)], at);
}

/// Sets every product's opening count and starts tracking from [startedAt].
Future<void> startStockTracking(Map<StockProduct, num> counts, DateTime startedAt) async {
  final entries = counts.entries.toList();
  // A batch holds 500 writes; each product needs two (count + history row).
  for (var i = 0; i < entries.length; i += 200) {
    final batch = _db.batch();
    for (final e in entries.skip(i).take(200)) {
      batch.update(companyCol('products').doc(e.key.id), {'stock': e.value});
      batch.set(companyCol('stock_moves').doc(), {
        'productId': e.key.id,
        'productName': e.key.name,
        'type': 'opening',
        'qty': e.value,
        'unitCost': e.key.costPrice,
        'date': Timestamp.fromDate(startedAt),
        'ref': '',
        'party': '',
        'note': 'Opening stock',
        'sourceId': '',
        'by': _who(),
        'createdAt': FieldValue.serverTimestamp(),
      });
    }
    await batch.commit();
  }
  await _settingsRef.set({'startedAt': Timestamp.fromDate(startedAt), 'startedBy': _who()});
  _startedAt = startedAt;
  _startedKnown = true;
  _startedCompany = Account.companyId;
  _forgetProducts();
}


/// Units on purchase bills (minus returns) per product id. Used before tracking starts, when
/// bills don't move stock yet, so the opening count can include them.
Future<Map<String, num>> _purchasedBeforeTracking() async {
  final snap = await companyCol('purchases').get();
  final out = <String, num>{};
  for (final d in snap.docs) {
    final m = d.data();
    final sign = m['type'] == 'return' ? -1 : 1;
    for (final l in (m['lines'] as List? ?? const [])) {
      if (l is! Map) continue;
      final id = (l['productId'] ?? '').toString();
      if (id.isEmpty) continue;
      out[id] = (out[id] ?? 0) + sign * _asNum(l['qty']);
    }
  }
  return out;
}

Future<DateTime?>? _ensuring;

/// Starts stock tracking by itself for a company that hasn't sold anything yet: there's nothing
/// to count, so its opening stock is just what its purchase bills brought in. A company with
/// invoices from before (an existing business) still sets up its opening counts by hand.
/// Returns when tracking started, or null if it hasn't.
Future<DateTime?> ensureStockTracking() async {
  final started = await stockStartedAt(fresh: true);
  if (started != null) return started;
  return _ensuring ??= () async {
    try {
      final sold = await companyCol('invoices').limit(1).get();
      if (sold.docs.isNotEmpty) return null;
      final (rows, at) = await computeOpeningStock();
      await startStockTracking({for (final r in rows) r.product: r.suggested}, at);
      return at;
    } finally {
      _ensuring = null;
    }
  }();
}

/// Gives a product added after tracking started its first stock count.
Future<void> setNewProductStock(String productId, String name, num qty, {num unitCost = 0}) async {
  if (await stockStartedAt() == null) return;
  final batch = _db.batch();
  final p = StockProduct(
      id: productId, name: name, supplier: '', category: '', size: '', salePrice: 0, costPrice: 0, stock: 0, baseSize: 0);
  batch.set(companyCol('products').doc(productId), {'stock': 0}, SetOptions(merge: true));
  _move(batch, product: p, type: 'opening', qty: qty, unitCost: unitCost, note: 'Opening stock (new product)');
  await batch.commit();
  _forgetProducts();
}

/// Corrects a product's count in one warehouse (stock take, damage, expiry). [qty] is + to add,
/// − to remove.
Future<void> adjustStock(StockProduct product, num qty, String reason, {String warehouseId = mainWarehouseId}) async {
  final batch = _db.batch();
  _move(batch, product: product, type: 'adjust', qty: qty, warehouseId: warehouseId, note: reason);
  await batch.commit();
  _forgetProducts();
  await logAudit(
    area: AuditArea.stock,
    action: AuditAction.edit,
    refId: product.id,
    title: 'Stock count · ${product.name}',
    changes: [AuditChange('Units', '', '${qty > 0 ? '+' : ''}${auditValue(qty)} in $warehouseId')],
    reason: reason,
  );
}

/// Sets products' counts in one warehouse to what was counted (an uploaded stock sheet): each one
/// moves by the difference, with one audit entry for the lot. Returns how many products changed.
Future<int> setStockCounts(Map<StockProduct, num> counts,
    {String warehouseId = mainWarehouseId, String note = 'Stock sheet uploaded'}) async {
  final changes = [
    for (final e in counts.entries)
      if (e.value != e.key.inWarehouse(warehouseId)) (e.key, e.value - e.key.inWarehouse(warehouseId)),
  ];
  // Two writes per product (count + history row); a batch holds 500.
  for (var i = 0; i < changes.length; i += 200) {
    final batch = _db.batch();
    for (final (p, by) in changes.skip(i).take(200)) {
      _move(batch, product: p, type: 'adjust', qty: by, warehouseId: warehouseId, note: note);
    }
    await batch.commit();
  }
  _forgetProducts();
  if (changes.isNotEmpty) {
    await logAudit(
      area: AuditArea.stock,
      action: AuditAction.edit,
      refId: 'stock-sheet',
      title: 'Stock sheet · ${changes.length} product${changes.length == 1 ? '' : 's'}',
      changes: [
        for (final (p, by) in changes.take(100))
          AuditChange(p.name, auditValue(p.inWarehouse(warehouseId)), auditValue(p.inWarehouse(warehouseId) + by)),
      ],
      reason: note,
    );
  }
  return changes.length;
}

/// Moves [qty] units of a product from one warehouse to another. The company total stays the same.
Future<void> transferStock(StockProduct product, {required String from, required String to, required num qty, String note = ''}) async {
  if (from == to || qty <= 0) return;
  final names = await warehouseNames();
  final batch = _db.batch();
  final ref = 'Transfer ${names[from] ?? from} → ${names[to] ?? to}';
  _move(batch, product: product, type: 'transfer_out', qty: -qty, warehouseId: from, changesTotal: false, ref: ref, note: note);
  _move(batch, product: product, type: 'transfer_in', qty: qty, warehouseId: to, changesTotal: false, ref: ref, note: note);
  await batch.commit();
  _forgetProducts();
}

// =============================================================================
// Suppliers, purchases and payments
// =============================================================================

/// Product categories (the same list the product form uses), for what a supplier supplies.
const supplierCategories = ['Stationery', 'Cosmetics', 'Consumer', 'Electronics', 'Others'];

class Supplier {
  final String id;
  final String name; // the supplier / firm name used everywhere (products link to it by name)
  final String company; // legal or parent company, if different
  final String contact; // main phone
  final String whatsapp;
  final String email;
  final String contactPerson;
  final String contactCnic;
  final String address;
  final String city;
  final String ntn;
  final String strn; // sales tax registration number
  final String category;
  final String brands; // brands / products supplied
  final int paymentTermsDays; // 0 = cash on delivery
  final num creditLimit; // 0 = no limit
  final num openingBalance; // owed to them when they were added (negative: they owe us)
  final DateTime? openingDate;
  final String bankName;
  final String accountTitle;
  final String iban;
  final bool active;
  final String notes;
  final DateTime? createdAt;

  const Supplier({
    required this.id,
    required this.name,
    this.company = '',
    this.contact = '',
    this.whatsapp = '',
    this.email = '',
    this.contactPerson = '',
    this.contactCnic = '',
    this.address = '',
    this.city = '',
    this.ntn = '',
    this.strn = '',
    this.category = '',
    this.brands = '',
    this.paymentTermsDays = 0,
    this.creditLimit = 0,
    this.openingBalance = 0,
    this.openingDate,
    this.bankName = '',
    this.accountTitle = '',
    this.iban = '',
    this.active = true,
    this.notes = '',
    this.createdAt,
  });

  factory Supplier.fromDoc(DocumentSnapshot<Map<String, dynamic>> doc) {
    final m = doc.data() ?? const {};
    String s(String k) => (m[k] ?? '').toString().trim();
    return Supplier(
      id: doc.id,
      name: s('name'),
      company: s('company'),
      contact: s('contact'),
      whatsapp: s('whatsapp'),
      email: s('email'),
      contactPerson: s('contactPerson'),
      contactCnic: s('contactCnic'),
      address: s('address'),
      city: s('city'),
      ntn: s('ntn'),
      strn: s('strn'),
      category: s('category'),
      brands: s('brands'),
      paymentTermsDays: _asNum(m['paymentTermsDays']).toInt(),
      creditLimit: _asNum(m['creditLimit']),
      openingBalance: _asNum(m['openingBalance']),
      openingDate: _asDate(m['openingDate']) ?? _asDate(m['createdAt']),
      bankName: s('bankName'),
      accountTitle: s('accountTitle'),
      iban: s('iban'),
      active: m['active'] != false, // suppliers saved before this field existed are active
      notes: s('notes'),
      createdAt: _asDate(m['createdAt']),
    );
  }

  Map<String, dynamic> toMap() => {
        'name': name,
        'company': company,
        'contact': contact,
        'whatsapp': whatsapp,
        'email': email,
        'contactPerson': contactPerson,
        'contactCnic': contactCnic,
        'address': address,
        'city': city,
        'ntn': ntn,
        'strn': strn,
        'category': category,
        'brands': brands,
        'paymentTermsDays': paymentTermsDays,
        'creditLimit': creditLimit,
        'openingBalance': openingBalance,
        'openingDate': openingDate == null ? null : Timestamp.fromDate(openingDate!),
        'bankName': bankName,
        'accountTitle': accountTitle,
        'iban': iban,
        'active': active,
        'notes': notes,
      };

  String get display => company.isEmpty || company == name ? name : '$name ($company)';
  String get termsLabel => paymentTermsDays <= 0 ? 'Cash' : '$paymentTermsDays days credit';
}

/// Every supplier ([activeOnly]: leave out ones switched to inactive), by name.
Future<List<Supplier>> loadSuppliers({bool activeOnly = false}) async {
  final snap = await companyCol('suppliers').get();
  return snap.docs
      .map(Supplier.fromDoc)
      .where((s) => s.name.isNotEmpty && (!activeOnly || s.active))
      .toList()
    ..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
}

/// Another supplier already using this name or NTN, if any (to warn before saving a duplicate).
Future<Supplier?> findDuplicateSupplier({required String name, required String ntn, String? exceptId}) async {
  final all = await loadSuppliers();
  final n = name.trim().toLowerCase();
  final t = ntn.replaceAll(RegExp(r'[^0-9A-Za-z]'), '').toLowerCase();
  for (final s in all) {
    if (s.id == exceptId) continue;
    if (s.name.toLowerCase() == n) return s;
    if (t.isNotEmpty && s.ntn.replaceAll(RegExp(r'[^0-9A-Za-z]'), '').toLowerCase() == t) return s;
  }
  return null;
}

/// Adds a supplier, or saves changes to one. A renamed supplier's products follow the new name
/// (products link to their supplier by name).
Future<void> saveSupplier(Supplier s, {String? oldName}) async {
  final col = companyCol('suppliers');
  if (s.id.isEmpty) {
    await col.add({...s.toMap(), 'createdAt': FieldValue.serverTimestamp()});
    return;
  }
  final batch = _db.batch();
  batch.update(col.doc(s.id), {...s.toMap(), 'updatedAt': FieldValue.serverTimestamp()});
  if (oldName != null && oldName.isNotEmpty && oldName != s.name) {
    final products = await companyCol('products').where('productSupplier', isEqualTo: oldName).get();
    for (final p in products.docs) {
      batch.update(p.reference, {'productSupplier': s.name});
    }
  }
  await batch.commit();
  _forgetProducts();
}

/// Why a supplier can't be deleted (it has history), or null if it can.
Future<String?> supplierDeleteBlocker(Supplier s) async {
  final results = await Future.wait([
    companyCol('purchases').where('supplierId', isEqualTo: s.id).limit(1).get(),
    companyCol('supplier_payments').where('supplierId', isEqualTo: s.id).limit(1).get(),
    companyCol('products').where('productSupplier', isEqualTo: s.name).limit(1).get(),
  ]);
  if (results[0].docs.isNotEmpty) return 'It has purchase bills.';
  if (results[1].docs.isNotEmpty) return 'It has payments.';
  if (results[2].docs.isNotEmpty) return 'Products are linked to it.';
  if (s.openingBalance != 0) return 'It has an opening balance.';
  return null;
}

Future<void> deleteSupplier(Supplier s) => companyCol('suppliers').doc(s.id).delete();

class PurchaseLine {
  final String productId;
  final String productName;
  final num qty;
  final num unitCost;
  // Set when this bill also sets the selling price (profit % products): saved as the product's TP.
  final num? newTp;
  final num? markupPct;
  const PurchaseLine({
    required this.productId,
    required this.productName,
    required this.qty,
    required this.unitCost,
    this.newTp,
    this.markupPct,
  });

  num get amount => qty * unitCost;

  Map<String, dynamic> toMap() =>
      {
        'productId': productId,
        'productName': productName,
        'qty': qty,
        'unitCost': unitCost,
        'amount': amount,
        if (newTp != null) 'newTp': newTp,
        if (markupPct != null) 'markupPct': markupPct,
      };

  factory PurchaseLine.fromMap(Map m) => PurchaseLine(
        productId: (m['productId'] ?? '').toString(),
        productName: (m['productName'] ?? '').toString(),
        qty: _asNum(m['qty']),
        unitCost: _asNum(m['unitCost']),
      );
}

/// A supplier bill (goods in) or a purchase return (goods sent back).
class Purchase {
  final String id;
  final bool isReturn;
  final String supplierId;
  final String supplierName;
  final String billNo;
  final DateTime date;
  final List<PurchaseLine> lines;
  final num discount;
  final String note;
  final String by;
  final String warehouseId; // where the goods went in (or, for a return, came out)

  const Purchase({
    this.id = '',
    required this.isReturn,
    this.warehouseId = mainWarehouseId,
    required this.supplierId,
    required this.supplierName,
    required this.billNo,
    required this.date,
    required this.lines,
    this.discount = 0,
    this.note = '',
    this.by = '',
  });

  num get subtotal => lines.fold<num>(0, (s, l) => s + l.amount);
  num get total => subtotal - discount;
  num get units => lines.fold<num>(0, (s, l) => s + l.qty);

  /// What this changes the amount owed to the supplier by.
  num get payableEffect => isReturn ? -total : total;

  factory Purchase.fromDoc(DocumentSnapshot<Map<String, dynamic>> doc) {
    final m = doc.data() ?? const {};
    return Purchase(
      id: doc.id,
      isReturn: m['type'] == 'return',
      supplierId: (m['supplierId'] ?? '').toString(),
      supplierName: (m['supplierName'] ?? '').toString(),
      billNo: (m['billNo'] ?? '').toString(),
      date: _asDate(m['date']) ?? DateTime(2000),
      lines: [for (final l in (m['lines'] as List? ?? const [])) if (l is Map) PurchaseLine.fromMap(l)],
      discount: _asNum(m['discount']),
      note: (m['note'] ?? '').toString(),
      by: (m['by'] ?? '').toString(),
      warehouseId: (m['warehouseId'] ?? '').toString().isEmpty ? mainWarehouseId : m['warehouseId'].toString(),
    );
  }
}

/// Which bill a payment pays, and how much of it.
class BillShare {
  final String purchaseId;
  final String billNo;
  final num amount;
  const BillShare(this.purchaseId, this.billNo, this.amount);

  Map<String, dynamic> toMap() => {'purchaseId': purchaseId, 'billNo': billNo, 'amount': amount};
  factory BillShare.fromMap(Map m) =>
      BillShare((m['purchaseId'] ?? '').toString(), (m['billNo'] ?? '').toString(), _asNum(m['amount']));
}

/// Money paid to a supplier, with its proof: a bank or wallet transfer's transaction ID and
/// screenshot, a cheque's number, bank and date with a photo, or a cash receipt and who received
/// it. A cheque is `issued` until it clears; a bounced cheque doesn't count as paid.
class SupplierPayment {
  final String id;
  final String supplierId;
  final String supplierName;
  final num amount;
  final DateTime date;
  final String method;
  final String note;
  final String reference; // transfer: the transaction ID
  final String fromAccount; // transfer: our bank account or wallet it went from
  final String chequeNo;
  final String chequeBank;
  final DateTime? chequeDate;
  final String receivedBy; // the supplier's person who took it
  final String proofId; // payment_proofs/{proofId}
  final String proofName;
  final String proofType; // image/jpeg or application/pdf
  final List<BillShare> bills;
  final String status; // '' = done; cheques: issued, cleared or bounced
  final String by;

  const SupplierPayment(
    this.id,
    this.supplierId,
    this.supplierName,
    this.amount,
    this.date,
    this.method,
    this.note, {
    this.reference = '',
    this.fromAccount = '',
    this.chequeNo = '',
    this.chequeBank = '',
    this.chequeDate,
    this.receivedBy = '',
    this.proofId = '',
    this.proofName = '',
    this.proofType = '',
    this.bills = const [],
    this.status = '',
    this.by = '',
  });

  bool get bounced => status == 'bounced';
  bool get chequePending => status == 'issued';
  bool get hasProof => proofId.isNotEmpty;

  /// What this takes off the balance (a bounced cheque: nothing).
  num get paid => bounced ? 0 : amount;

  /// One line saying how it was paid: "Bank transfer · TID 88213 · from Meezan".
  String get howPaid => [
        method,
        if (reference.isNotEmpty) 'TID $reference',
        if (fromAccount.isNotEmpty) 'from $fromAccount',
        if (chequeNo.isNotEmpty) 'Cheque $chequeNo',
        if (chequeBank.isNotEmpty) chequeBank,
        if (receivedBy.isNotEmpty) 'received by $receivedBy',
      ].where((x) => x.isNotEmpty).join('  ·  ');

  factory SupplierPayment.fromDoc(DocumentSnapshot<Map<String, dynamic>> doc) {
    final m = doc.data() ?? const {};
    String s(String k) => (m[k] ?? '').toString().trim();
    return SupplierPayment(
      doc.id,
      s('supplierId'),
      s('supplierName'),
      _asNum(m['amount']),
      _asDate(m['date']) ?? DateTime(2000),
      s('method'),
      s('note'),
      reference: s('reference'),
      fromAccount: s('fromAccount'),
      chequeNo: s('chequeNo'),
      chequeBank: s('chequeBank'),
      chequeDate: _asDate(m['chequeDate']),
      receivedBy: s('receivedBy'),
      proofId: s('proofId'),
      proofName: s('proofName'),
      proofType: s('proofType'),
      bills: [
        for (final b in (m['bills'] as List? ?? const [])) if (b is Map) BillShare.fromMap(b),
        // Paid with the bill, before payments listed their bills.
        if (m['bills'] == null && s('purchaseId').isNotEmpty) BillShare(s('purchaseId'), '', _asNum(m['amount'])),
      ],
      status: s('status'),
      by: s('by'),
    );
  }
}

/// Saves a bill or return, moves stock, and (for a bill) records the new cost price. Paying it is
/// a separate step, with proof (supplier_payments.dart).
/// Returns the new bill's id.
Future<String> savePurchase(Purchase p) async {
  final products = await loadProductIndex(fresh: true);
  final byId = {for (final x in products.all) x.id: x};
  final tracking = await ensureStockTracking() != null;
  final batch = _db.batch();
  final ref = companyCol('purchases').doc();
  batch.set(ref, {
    'type': p.isReturn ? 'return' : 'purchase',
    'supplierId': p.supplierId,
    'supplierName': p.supplierName,
    'billNo': p.billNo,
    'warehouseId': p.warehouseId,
    'date': Timestamp.fromDate(p.date),
    'lines': p.lines.map((l) => l.toMap()).toList(),
    'subtotal': p.subtotal,
    'discount': p.discount,
    'total': p.total,
    'note': p.note,
    'by': _who(),
    'createdAt': FieldValue.serverTimestamp(),
  });
  final party = p.supplierName;
  final ref0 = p.billNo.isEmpty ? (p.isReturn ? 'Purchase return' : 'Purchase') : 'Bill ${p.billNo}';
  for (final l in p.lines) {
    final product = byId[l.productId];
    if (product == null) continue;
    if (!p.isReturn && (l.unitCost > 0 || l.newTp != null)) {
      batch.update(companyCol('products').doc(product.id), {
        if (l.unitCost > 0) 'costPrice': l.unitCost,
        if (l.newTp != null) 'dbPrice': l.newTp,
        if (l.markupPct != null) 'markupPct': l.markupPct,
        if (l.newTp != null && l.unitCost > 0)
          ...otherTierPricesFromCost({'b2bMarkupPct': product.b2bMarkupPct, 'b2cMarkupPct': product.b2cMarkupPct}, l.unitCost),
      });
    }
    if (tracking) {
      _move(batch,
          product: product,
          type: p.isReturn ? 'purchase_return' : 'purchase',
          qty: p.isReturn ? -l.qty : l.qty,
          warehouseId: p.warehouseId,
          unitCost: l.unitCost,
          date: p.date,
          ref: ref0,
          party: party,
          sourceId: ref.id);
    }
  }
  await batch.commit();
  _forgetProducts();
  return ref.id;
}

/// Deletes a bill or return and undoes its stock change (cost prices are left as they are).
Future<void> deletePurchase(Purchase p) async {
  final products = await loadProductIndex(fresh: true);
  final byId = {for (final x in products.all) x.id: x};
  final batch = _db.batch();
  // Only undo stock this bill actually moved (it may predate tracking).
  final moves = await companyCol('stock_moves').where('sourceId', isEqualTo: p.id).get();
  for (final m in moves.docs) {
    final mv = StockMove.fromDoc(m);
    final product = byId[mv.productId];
    if (product == null) continue;
    _move(batch,
        product: product,
        type: mv.type,
        qty: -mv.qty,
        unitCost: mv.unitCost,
        ref: '${mv.ref} (deleted)',
        party: mv.party,
        note: 'Bill deleted',
        warehouseId: mv.warehouseId);
  }
  batch.delete(companyCol('purchases').doc(p.id));
  await batch.commit();
  _forgetProducts();
  await logAudit(
    area: AuditArea.purchase,
    action: AuditAction.delete,
    refId: p.id,
    title: '${p.isReturn ? 'Return to supplier' : 'Purchase bill'}${p.billNo.isEmpty ? '' : ' #${p.billNo}'} · ${p.supplierName}',
    amount: p.total.toDouble(),
    changes: [
      AuditChange('Date', auditValue(p.date), ''),
      for (final l in p.lines) AuditChange(l.productName, 'qty ${auditValue(l.qty)} at ${auditValue(l.unitCost)}', ''),
    ],
  );
}

/// Deletes a payment and its proof.
Future<void> deleteSupplierPayment(String id) async {
  final before = (await companyCol('supplier_payments').doc(id).get()).data();
  final batch = _db.batch()..delete(companyCol('supplier_payments').doc(id));
  final proofId = '${before?['proofId'] ?? ''}'.trim();
  if (proofId.isNotEmpty) batch.delete(companyCol('payment_proofs').doc(proofId));
  await batch.commit();
  await logAudit(
    area: AuditArea.purchase,
    action: AuditAction.delete,
    refId: id,
    title: 'Payment to ${before?['supplierName'] ?? 'supplier'}',
    amount: (num.tryParse('${before?['amount'] ?? 0}') ?? 0).toDouble(),
    changes: [
      AuditChange('Date', auditValue(before?['date']), ''),
      if (auditValue(before?['method']).isNotEmpty) AuditChange('Method', auditValue(before?['method']), ''),
      if (auditValue(before?['note']).isNotEmpty) AuditChange('Note', auditValue(before?['note']), ''),
    ],
  );
}

/// How much of a bill is paid, and when the rest falls due.
class BillStatus {
  final num total;
  final num paid;
  final DateTime dueDate;
  const BillStatus(this.total, this.paid, this.dueDate);

  num get due => total - paid;
  bool get isPaid => due < 1; // within a rupee
  bool get isPart => !isPaid && paid >= 1;
  bool overdueOn(DateTime day) => !isPaid && day.isAfter(DateTime(dueDate.year, dueDate.month, dueDate.day + 1));
  String get label => isPaid ? 'Paid' : (isPart ? 'Part paid' : 'Unpaid');
}

/// Part of a principal claim the supplier adjusted against what we owe them (see claims_data.dart):
/// it lowers their balance like a payment does.
class ClaimCredit {
  final String supplierId;
  final String claimId;
  final String title;
  final DateTime date;
  final num amount;
  final String reference;
  const ClaimCredit(this.supplierId, this.claimId, this.title, this.date, this.amount, [this.reference = '']);
}

/// All suppliers with their bills, returns and payments.
class PayablesBook {
  final List<Supplier> suppliers;
  final List<Purchase> purchases; // newest first, bills and returns
  final List<SupplierPayment> payments; // newest first
  final List<ClaimCredit> claimCredits;

  PayablesBook(this.suppliers, this.purchases, this.payments, [this.claimCredits = const []]);

  List<Purchase> purchasesOf(String supplierId) => purchases.where((p) => p.supplierId == supplierId).toList();
  List<SupplierPayment> paymentsOf(String supplierId) => payments.where((p) => p.supplierId == supplierId).toList();
  List<ClaimCredit> claimCreditsOf(String supplierId) => claimCredits.where((c) => c.supplierId == supplierId).toList();
  /// Claims the supplier adjusted against our account.
  num claimedFrom(String supplierId) => claimCreditsOf(supplierId).fold<num>(0, (s, c) => s + c.amount);

  Supplier? supplier(String supplierId) => suppliers.where((s) => s.id == supplierId).firstOrNull;
  num openingOf(String supplierId) => supplier(supplierId)?.openingBalance ?? 0;

  num purchasedFrom(String supplierId) =>
      purchasesOf(supplierId).fold<num>(0, (s, p) => s + p.payableEffect);
  /// Paid to the supplier (bounced cheques left out).
  num paidTo(String supplierId) => paymentsOf(supplierId).fold<num>(0, (s, p) => s + p.paid);

  /// What we owe the supplier, opening balance included (negative = they owe us).
  num balanceOf(String supplierId) =>
      openingOf(supplierId) + purchasedFrom(supplierId) - paidTo(supplierId) - claimedFrom(supplierId);

  final _settled = <String, ({num openingDue, Map<String, num> paid})>{};

  /// How much of each bill is paid. A payment that names its bills pays them first; everything
  /// else (other payments, returns, an opening balance in our favour) pays the oldest amounts
  /// first: the opening balance, then bills by date.
  ({num openingDue, Map<String, num> paid}) _settle(String supplierId) => _settled.putIfAbsent(supplierId, () {
        final opening = openingOf(supplierId);
        final bills = purchasesOf(supplierId).where((p) => !p.isReturn).toList()..sort((a, b) => a.date.compareTo(b.date));
        final byId = {for (final b in bills) b.id: b};
        final paid = <String, num>{for (final b in bills) b.id: 0};
        num pool = purchasesOf(supplierId).where((p) => p.isReturn).fold<num>(0, (t, p) => t + p.total) +
            claimedFrom(supplierId) +
            (opening < 0 ? -opening : 0);
        for (final pay in paymentsOf(supplierId)) {
          var left = pay.paid;
          for (final share in pay.bills) {
            final bill = byId[share.purchaseId];
            if (bill == null || left <= 0) continue;
            final room = bill.total - paid[bill.id]!;
            var take = share.amount < left ? share.amount : left;
            if (take > room) take = room;
            if (take <= 0) continue;
            paid[bill.id] = paid[bill.id]! + take;
            left -= take;
          }
          pool += left;
        }
        var openingDue = opening > 0 ? opening : 0;
        final o = pool < openingDue ? pool : openingDue;
        openingDue -= o;
        pool -= o;
        for (final b in bills) {
          if (pool <= 0) break;
          final room = b.total - paid[b.id]!;
          if (room <= 0) continue;
          final take = pool < room ? pool : room;
          paid[b.id] = paid[b.id]! + take;
          pool -= take;
        }
        return (openingDue: openingDue, paid: paid);
      });

  /// Where a bill stands: how much is paid and when the rest is due (the supplier's terms).
  BillStatus billStatus(Purchase p) {
    final terms = supplier(p.supplierId)?.paymentTermsDays ?? 0;
    final paid = p.isReturn ? p.total : (_settle(p.supplierId).paid[p.id] ?? 0);
    return BillStatus(p.total, paid, p.date.add(Duration(days: terms)));
  }

  /// The supplier's bills with something still to pay, oldest first.
  List<(Purchase, BillStatus)> unpaidBills(String supplierId) {
    final out = [
      for (final p in purchasesOf(supplierId).where((p) => !p.isReturn))
        if (!billStatus(p).isPaid) (p, billStatus(p)),
    ]..sort((a, b) => a.$1.date.compareTo(b.$1.date));
    return out;
  }

  /// The opening balance still unpaid.
  num openingDueOf(String supplierId) => _settle(supplierId).openingDue;

  /// The part of the balance that is past the supplier's payment terms. Cash suppliers (no credit
  /// days) are due on the bill date.
  num overdueOf(String supplierId, {DateTime? today}) {
    final s = supplier(supplierId);
    final now = today ?? DateTime.now();
    final terms = s?.paymentTermsDays ?? 0;
    num overdue = 0;
    final openingDue = openingDueOf(supplierId);
    if (openingDue > 0 && now.difference(s?.openingDate ?? DateTime(2000)).inDays > terms) overdue += openingDue;
    for (final p in purchasesOf(supplierId).where((p) => !p.isReturn)) {
      final st = billStatus(p);
      if (!st.isPaid && now.difference(p.date).inDays > terms) overdue += st.due;
    }
    return overdue;
  }

  num get totalPayable => suppliers.fold<num>(0, (s, x) {
        final b = balanceOf(x.id);
        return s + (b > 0 ? b : 0);
      });
}

/// One line of a supplier's ledger. Credit: what you owe goes up (a bill, a bounced cheque).
/// Debit: it goes down (a payment, goods returned). [balance] after this line: above zero you owe
/// them (Cr), below zero they owe you (Dr).
class LedgerRow {
  final DateTime date;
  final String title;
  final String detail;
  final num debit;
  final num credit;
  final num balance;
  final Purchase? purchase;
  final SupplierPayment? payment;
  const LedgerRow(this.date, this.title, this.detail, this.debit, this.credit, this.balance, {this.purchase, this.payment});
}

/// A supplier's ledger, oldest first, with the running balance.
List<LedgerRow> supplierLedger(PayablesBook book, String supplierId) {
  final s = book.supplier(supplierId);
  final lines = <({DateTime date, int order, String title, String detail, num debit, num credit, Purchase? p, SupplierPayment? pay})>[];
  final opening = book.openingOf(supplierId);
  if (opening != 0) {
    lines.add((
      date: s?.openingDate ?? DateTime(2000),
      order: 0,
      title: 'Opening balance',
      detail: opening > 0 ? 'Owed to them when added' : 'They owed us when added',
      debit: opening < 0 ? -opening : 0,
      credit: opening > 0 ? opening : 0,
      p: null,
      pay: null,
    ));
  }
  for (final p in book.purchasesOf(supplierId)) {
    final no = p.billNo.isEmpty ? '' : ' ${p.billNo}';
    lines.add((
      date: p.date,
      order: p.isReturn ? 2 : 1,
      title: p.isReturn ? 'Goods returned$no' : 'Bill$no',
      detail: '${p.lines.length} product${p.lines.length == 1 ? '' : 's'}',
      debit: p.isReturn ? p.total : 0,
      credit: p.isReturn ? 0 : p.total,
      p: p,
      pay: null,
    ));
  }
  for (final c in book.claimCreditsOf(supplierId)) {
    lines.add((
      date: c.date,
      order: 3,
      title: 'Claim adjusted',
      detail: [c.title, if (c.reference.isNotEmpty) c.reference].join(' · '),
      debit: c.amount,
      credit: 0,
      p: null,
      pay: null,
    ));
  }
  for (final pay in book.paymentsOf(supplierId)) {
    lines.add((
      date: pay.date,
      order: 3,
      title: pay.chequePending ? 'Payment (cheque not cleared yet)' : 'Payment',
      detail: pay.howPaid,
      debit: pay.amount,
      credit: 0,
      p: null,
      pay: pay,
    ));
    if (pay.bounced) {
      lines.add((
        date: pay.date,
        order: 4,
        title: 'Cheque ${pay.chequeNo} bounced',
        detail: pay.chequeBank,
        debit: 0,
        credit: pay.amount,
        p: null,
        pay: pay,
      ));
    }
  }
  lines.sort((a, b) {
    final d = a.date.compareTo(b.date);
    return d != 0 ? d : a.order.compareTo(b.order);
  });
  num running = 0;
  return [
    for (final l in lines)
      LedgerRow(l.date, l.title, l.detail, l.debit, l.credit, running += l.credit - l.debit, purchase: l.p, payment: l.pay),
  ];
}

/// How a claim settlement that lowers what we owe the supplier is recorded (see claims_data.dart).
const claimAdjusted = 'Adjusted in our account';

/// The parts of saved claims (`claims` docs) that were adjusted against our account.
List<ClaimCredit> claimCreditsFrom(Iterable<QueryDocumentSnapshot<Map<String, dynamic>>> docs) {
  final out = <ClaimCredit>[];
  for (final d in docs) {
    final m = d.data();
    final kind = '${m['kind'] ?? ''}';
    final title = switch (kind) {
      'scheme' => 'Scheme free goods claim',
      'damage' => 'Damaged / expired claim',
      'discount' => 'Discount claim',
      _ => 'Claim',
    };
    for (final s in (m['settlements'] as List? ?? const [])) {
      if (s is! Map || s['how'] != claimAdjusted) continue;
      final amount = _asNum(s['amount']);
      final date = _asDate(s['date']);
      if (amount <= 0 || date == null) continue;
      out.add(ClaimCredit('${m['supplierId'] ?? ''}', d.id, title, date, amount, '${s['reference'] ?? ''}'));
    }
  }
  return out;
}

Future<PayablesBook> loadPayables() async {
  final results = await Future.wait<Object>([
    loadSuppliers(),
    companyCol('purchases').get(),
    companyCol('supplier_payments').get(),
    // Only admins who handle accounts or stock may read claims; anyone else sees no credits.
    companyCol('claims')
        .get()
        .then<Object>((s) => claimCreditsFrom(s.docs))
        .catchError((Object _) => const <ClaimCredit>[]),
  ]);
  final purchases = (results[1] as QuerySnapshot<Map<String, dynamic>>).docs.map(Purchase.fromDoc).toList()
    ..sort((a, b) => b.date.compareTo(a.date));
  final payments = (results[2] as QuerySnapshot<Map<String, dynamic>>).docs.map(SupplierPayment.fromDoc).toList()
    ..sort((a, b) => b.date.compareTo(a.date));
  return PayablesBook(results[0] as List<Supplier>, purchases, payments, results[3] as List<ClaimCredit>);
}

// =============================================================================
// Profit
// =============================================================================

class ProductProfit {
  final String name;
  num units = 0; // sold + bonus, after returns
  num sales = 0; // net of returns and invoice discounts
  num cost = 0;
  ProductProfit(this.name);
  num get profit => sales - cost;
}

class ProfitReport {
  final List<ProductProfit> products; // highest sales first
  final num purchases;
  final num paidToSuppliers;
  final int invoices;
  final int productsWithoutCost; // sold, but no purchase recorded yet, so cost is unknown (0)
  final num extra; // bought below the fixed DP (below 0: above it); not part of [profit]
  ProfitReport(this.products, this.purchases, this.paidToSuppliers, this.invoices, this.productsWithoutCost, [this.extra = 0]);

  num get sales => products.fold<num>(0, (s, p) => s + p.sales);
  num get cost => products.fold<num>(0, (s, p) => s + p.cost);
  num get profit => sales - cost;
}

/// Sales, cost of goods and gross profit for invoices whose Sales Date is in [from]..[to].
/// Cost is each product's fixed DP on the day of the sale, else its latest purchase cost.
Future<ProfitReport> loadProfitReport(DateTime from, DateTime to) async {
  final start = DateTime(from.year, from.month, from.day);
  final end = DateTime(to.year, to.month, to.day).add(const Duration(days: 1));
  final results = await Future.wait<Object>([
    loadProductIndex(),
    companyInvoicesBetween(start, end),
    loadPayables(),
  ]);
  return profitFromInvoices(
    (results[1] as List<SharedDoc>).map((d) => d.data()).toList(),
    results[0] as ProductIndex,
    results[2] as PayablesBook,
    start,
    end,
  );
}

/// What buying below the fixed DP saved on bills dated in [start]..[end] (the days before [end]): for
/// each unit, its DP that day less what the bill charged, the bill's discount and free goods included.
/// Below 0 when more than the DP was paid. Goods sent back take theirs off again.
num extraMargin(ProductIndex products, PayablesBook payables, DateTime start, DateTime end) {
  final byId = {for (final p in products.all) p.id: p};
  num extra = 0;
  for (final b in payables.purchases) {
    if (b.date.isBefore(start) || !b.date.isBefore(end)) continue;
    final paid = b.subtotal > 0 ? (b.total / b.subtotal) : 1;
    for (final l in b.lines) {
      final dp = byId[l.productId]?.dpOn(b.date);
      if (dp == null) continue;
      extra += (b.isReturn ? -1 : 1) * (l.qty * dp - l.amount * paid);
    }
  }
  return extra;
}

/// The profit report for these invoices (already limited to [start]..[end]); [payables] gives the
/// purchases and supplier payments in the same dates.
ProfitReport profitFromInvoices(
  List<Map<String, dynamic>> invoices,
  ProductIndex products,
  PayablesBook payables,
  DateTime start,
  DateTime end,
) {
  final rows = <String, ProductProfit>{};
  for (final m in invoices) {
    final items = (m['items'] as List? ?? const []).whereType<Map>().toList();
    final gross = items.fold<num>(0, (s, it) => s + _asNum(it['Gross Total']) - _asNum(it['returnAmount']));
    final total = _asNum(m['grandTotal'] ?? m['total']);
    // Share the invoice discount across its lines by value.
    final factor = gross > 0 ? (total / gross).clamp(0, 1) : 1;
    final day = _asDate(m['salesDateTs']) ?? start;
    for (final it in items) {
      final name = (it['Product Name'] ?? '').toString().trim();
      if (name.isEmpty) continue;
      final p = products.byName(name);
      final row = rows.putIfAbsent(p?.name ?? name, () => ProductProfit(p?.name ?? name));
      final units = _asNum(it['QTY']) - _asNum(it['returnQty']) + _asNum(it['BNS'] ?? it['FOC']);
      row.units += units;
      row.sales += (_asNum(it['Gross Total']) - _asNum(it['returnAmount'])) * factor;
      row.cost += units * (p?.costOn(day) ?? 0);
    }
  }
  final noCost = rows.values.where((r) => r.units > 0 && r.cost == 0).length;
  bool inRange(DateTime d) => !d.isBefore(start) && d.isBefore(end);
  return ProfitReport(
    rows.values.toList()..sort((a, b) => b.sales.compareTo(a.sales)),
    payables.purchases.where((p) => inRange(p.date)).fold<num>(0, (s, p) => s + p.payableEffect),
    payables.payments.where((p) => inRange(p.date)).fold<num>(0, (s, p) => s + p.paid),
    invoices.length,
    noCost,
    extraMargin(products, payables, start, end),
  );
}
