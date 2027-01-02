import 'package:flutter/material.dart';
import 'package:an_agency/features/products/data/rates.dart';
import 'package:an_agency/features/products/screens/rates_upload_screen.dart';
import 'package:an_agency/core/ui/app_theme.dart';
import 'package:an_agency/core/account/account.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:an_agency/features/products/screens/add_product_screen.dart';
import 'package:an_agency/features/products/data/price_tiers.dart';
import 'package:an_agency/features/schemes/data/schemes.dart';
import 'package:an_agency/features/inventory/data/inventory_data.dart' show StockProduct;
import 'package:an_agency/core/export/excel_export.dart';
import 'package:an_agency/core/ui/crm_ui.dart';
import 'package:an_agency/core/providers/shared_lists.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

// ---------------------------------------------------------------------------
// Same design tokens used across the rest of the app. Worth pulling into a
// shared lib/design_tokens.dart at some point instead of duplicating this
// class per file.
// ---------------------------------------------------------------------------
class _Tokens {
  static Color get navyDark => AppColors.navy;
  static Color get navySlate => AppColors.navyMid;
  static Color get amber => AppColors.amber;
  static Color get bg => AppColors.bg;
  static Color get textPrimary => AppColors.text;
  static Color get textSecondary => AppColors.muted;
  static Color get border => AppColors.border;
  static Color get error => AppColors.red;
  static Color get navySlateBg => AppColors.blueBg;

  static TextStyle display({double size = 18, Color? color, FontWeight w = FontWeight.w600}) =>
      GoogleFonts.inter(fontSize: size, fontWeight: w, color: color ?? textPrimary, height: 1.2);

  static TextStyle body({double size = 13, Color? color, FontWeight w = FontWeight.w400}) =>
      GoogleFonts.inter(fontSize: size, fontWeight: w, color: color ?? textPrimary);
}

String _str(Object? v) => (v ?? '').toString().trim();

/// The lines under a product's name; empty parts are left out.
List<String> _details(Map<String, dynamic> d) {
  String join(List<String> parts) => parts.where((s) => s.isNotEmpty).join('  ·  ');
  final rate = hasFixedDp(d) ? rateOn(ratesOf(d), DateTime.now()) : null;
  final tp = rate?.tp ?? num.tryParse(_str(d['dbPrice'] ?? d['dbPrie']));
  final cost = num.tryParse(_str(d['costPrice'])) ?? 0;
  final perCarton = num.tryParse(_str(d['unitsPerCarton'])) ?? 0;
  final stock = d['stock'];
  return [
    join([_str(d['productCode']), _str(d['productCategory']), _str(d['brand'])]),
    join([
      tp == null ? '' : 'B2R (TP) Rs. $tp / ${_str(d['productSize']).isEmpty ? 'unit' : _str(d['productSize'])}',
      _ownTier(d, 'b2b'),
      _ownTier(d, 'b2c'),
      rate != null && !rate.was
          ? 'DP Rs. ${rate.dp}'
          : cost > 0
              ? 'Cost Rs. $cost'
              : '',
      d['pricing'] == 'markup' ? '${_str(d['markupPct'])}% profit on cost' : '',
      _str(d['packSize']),
      perCarton > 0 ? '$perCarton per carton' : '',
    ]),
    if (stock is num) 'In stock: $stock',
  ].where((s) => s.isNotEmpty).toList();
}

/// Every product with its prices, cost, stock and stock value, as an Excel file.
Future<void> _exportProducts(BuildContext context) async {
  final products = await sharedDocs(productsList);
  if (!context.mounted) return;
  final rows = <List<Object?>>[];
  double value = 0;
  final docs = products.toList()
    ..sort((a, b) => _str(a.data()['productName']).toLowerCase().compareTo(_str(b.data()['productName']).toLowerCase()));
  for (final d in docs) {
    final m = d.data();
    final p = StockProduct.fromMap(d.id, m);
    final s = TradeScheme.of(m);
    value += p.stockValue.toDouble();
    rows.add([
      p.name,
      _str(m['productCode']),
      p.category,
      p.brand,
      p.size,
      _str(m['packSize']),
      p.stock,
      p.fixedDp ? p.costPrice : null,
      p.lastCost > 0 ? p.lastCost : null,
      p.salePrice,
      p.b2bPrice > 0 ? p.b2bPrice : null,
      p.b2cPrice > 0 ? p.b2cPrice : null,
      p.stockValue,
      p.reorderLevel > 0 ? p.reorderLevel : null,
      s == null || !s.isCurrent(DateTime.now()) ? '' : s.label,
      p.active ? 'Active' : 'Inactive',
    ]);
  }
  if (!context.mounted) return;
  await exportToExcel(
    context,
    fileName: exportFileName('products'),
    title: 'Products and stock',
    subtitle: '${rows.length} products',
    sheets: [
      ExportSheet(
        name: 'Products',
        headers: ['Product', 'Code', 'Category', 'Brand', 'Unit', 'Pack size', 'In stock', 'DP (Rs)', 'Last cost (Rs)', 'B2R / TP (Rs)',
          'B2B (Rs)', 'B2C (Rs)', 'Stock value at cost (Rs)', 'Reorder level', 'Scheme', 'Status'],
        rows: rows,
        totals: ['Total', null, null, null, null, null, null, null, null, null, null, null, value],
      ),
    ],
  );
}

/// The product's trade scheme while it is running or still to come (an ended one isn't shown):
/// a saved scheme it is in, or one still set on the product the old way.
TradeScheme? _scheme(Map<String, dynamic> d) {
  final now = DateTime.now();
  final name = _str(d['productName']);
  for (final s in cachedSchemes) {
    if (s.covers(name) && s.deal.isCurrent(now)) return s.deal;
  }
  final s = TradeScheme.of(d);
  return s != null && s.isCurrent(now) ? s : null;
}

/// "B2B Rs. 90" when the product has its own price for that tier (otherwise it sells at TP).
String _ownTier(Map<String, dynamic> d, String tier) {
  final p = tierPrice(d, tier);
  return p > 0 && p != tierPrice(d, 'b2r') ? '${tierShort(tier)} Rs. $p' : '';
}

bool _isLow(Map<String, dynamic> d) {
  final level = num.tryParse(_str(d['reorderLevel'])) ?? 0;
  final stock = d['stock'];
  return level > 0 && stock is num && stock <= level;
}

/// Whether a product has every word of [search] in its name, code, category, brand or size.
/// "oil 1l" finds "Cooking Oil 1L".
bool productMatches(Map<String, dynamic> d, String search) {
  final text = [
    for (final k in const ['productName', 'productCode', 'productCategory', 'brand', 'productSize', 'packSize']) _str(d[k]),
  ].join(' ').toLowerCase();
  return search.toLowerCase().split(RegExp(r'\s+')).every(text.contains);
}

class ProductListScreen extends StatefulWidget {
  const ProductListScreen({Key? key}) : super(key: key);

  @override
  State<ProductListScreen> createState() => _ProductListScreenState();
}

class _ProductListScreenState extends State<ProductListScreen> {
  final _schemes = loadSchemes(); // to show each product's scheme
  final _search = TextEditingController();

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  Widget _searchBox(int found, int all) => Padding(
        padding: const EdgeInsets.fromLTRB(16, 14, 16, 2),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          TextField(
            controller: _search,
            onChanged: (_) => setState(() {}),
            textInputAction: TextInputAction.search,
            style: CrmTokens.body(),
            decoration: crmInput('Search by name, code, category or brand', icon: Icons.search).copyWith(
              suffixIcon: _search.text.isEmpty
                  ? null
                  : IconButton(tooltip: 'Clear', icon: const Icon(Icons.close, size: 18), onPressed: () => setState(_search.clear)),
            ),
          ),
          const SizedBox(height: 8),
          Text(_search.text.trim().isEmpty ? '$all product${all == 1 ? '' : 's'}' : '$found of $all products',
              style: _Tokens.body(size: 12, color: _Tokens.textSecondary)),
        ]),
      );

  void _deleteProduct(BuildContext context, String docId) async {
    await companyCol('products')
        .doc(docId)
        .delete();

    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        behavior: SnackBarBehavior.floating,
        backgroundColor: AppColors.navyFill,
        content: Text('Product deleted', style: _Tokens.body(color: Colors.white)),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: _Tokens.bg,
      appBar: AppBar(
        title: Text('Products', style: _Tokens.display(size: 18, color: AppColors.text)),
        centerTitle: false,
        elevation: 0,
        actions: [
          TextButton.icon(
            onPressed: () => Navigator.push(context, MaterialPageRoute<void>(builder: (_) => const RatesUploadScreen())),
            icon: const Icon(Icons.upload_file, size: 18),
            label: const Text('DP & TP'),
          ),
          ExcelButton(onPressed: () => _exportProducts(context)),
          const SizedBox(width: 6),
        ],
      ),
      body: Consumer(
        builder: (context, ref, _) => FutureBuilder<List<Scheme>>(
          future: _schemes,
          builder: (context, schemes) {
          final products = ref.watch(productsList);
          if (products.hasError && !products.hasValue) {
            return Center(child: Text("The products couldn't be loaded. Check the internet and open this page again.", style: _Tokens.body(color: _Tokens.textSecondary)));
          }
          if (!products.hasValue || !schemes.hasData) {
            return Center(child: CircularProgressIndicator(color: _Tokens.amber));
          }

          if (products.requireValue.docs.isEmpty) {
            return Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(Icons.inventory_2_outlined, size: 48, color: _Tokens.textSecondary),
                  const SizedBox(height: 12),
                  Text("No products found", style: _Tokens.body(color: _Tokens.textSecondary)),
                ],
              ),
            );
          }

          final all = newestFirst(products.requireValue.docs, 'createdAt');
          final search = _search.text.trim();
          final found = [for (final d in all) if (search.isEmpty || productMatches(d.data(), search)) d];

          return Column(children: [
            _searchBox(found.length, all.length),
            Expanded(child: found.isEmpty ? Center(child: Text('No product matches "$search"', style: _Tokens.body(color: _Tokens.textSecondary))) : ListView.builder(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 90), // room for the + button
            itemCount: found.length,
            itemBuilder: (context, index) {
              final doc = found[index];
              final data = doc.data();

              return Container(
                margin: const EdgeInsets.only(bottom: 12),
                padding: const EdgeInsets.symmetric(horizontal: 6),
                decoration: BoxDecoration(
                  color: AppColors.surface,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: _Tokens.border),
                  boxShadow: [
                    BoxShadow(color: Colors.black.withOpacity(0.04), blurRadius: 6, offset: const Offset(0, 2)),
                  ],
                ),
                child: ListTile(
                  contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                  leading: CircleAvatar(
                    backgroundColor: _Tokens.navySlateBg,
                    child: Icon(Icons.inventory_2_outlined, color: _Tokens.navySlate),
                  ),
                  title: Text(
                    data['productName'] ?? '',
                    style: _Tokens.display(size: 15),
                  ),
                  subtitle: Padding(
                    padding: const EdgeInsets.only(top: 4),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        for (final line in _details(data))
                          Text(line, style: _Tokens.body(color: _Tokens.textSecondary)),
                        if (data['active'] == false || _isLow(data) || _scheme(data) != null)
                          Padding(
                            padding: const EdgeInsets.only(top: 4),
                            child: Wrap(spacing: 6, children: [
                              if (_scheme(data) != null)
                                CrmPill('Scheme ${_scheme(data)!.label}', color: CrmTokens.green, background: CrmTokens.greenBg),
                              if (data['active'] == false)
                                CrmPill('Inactive', color: CrmTokens.muted, background: CrmTokens.bg),
                              if (_isLow(data))
                                CrmPill('Low stock', color: CrmTokens.red, background: CrmTokens.redBg),
                            ]),
                          ),
                      ],
                    ),
                  ),
                  isThreeLine: true,
                  trailing: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      // Edit
                      IconButton(
                        icon: Icon(Icons.edit_outlined, color: _Tokens.navySlate),
                        tooltip: 'Edit',
                        onPressed: () {
                          Navigator.push(
                            context,
                            MaterialPageRoute(
                              builder: (_) => ProductFormScreen(
                                docId: doc.id,
                                productData: data,
                              ),
                            ),
                          );
                        },
                      ),
                      // Delete
                      IconButton(
                        icon: Icon(Icons.delete_outline, color: _Tokens.error),
                        tooltip: 'Delete',
                        onPressed: () {
                          showDialog(
                            context: context,
                            builder: (_) => AlertDialog(
                              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                              title: Text("Delete Product", style: _Tokens.display(size: 18)),
                              content: Text(
                                "Are you sure you want to delete this product?",
                                style: _Tokens.body(color: _Tokens.textSecondary),
                              ),
                              actions: [
                                TextButton(
                                  onPressed: () => Navigator.pop(context),
                                  child: Text("Cancel", style: _Tokens.body(color: _Tokens.textSecondary, w: FontWeight.w600)),
                                ),
                                ElevatedButton(
                                  onPressed: () {
                                    Navigator.pop(context);
                                    _deleteProduct(context, doc.id);
                                  },
                                  style: ElevatedButton.styleFrom(
                                    backgroundColor: AppColors.redFill,
                                    elevation: 0,
                                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                                  ),
                                  child: Text("Delete", style: _Tokens.body(color: Colors.white, w: FontWeight.w600)),
                                ),
                              ],
                            ),
                          );
                        },
                      ),
                    ],
                  ),
                ),
              );
            },
          )),
          ]);
          },
        ),
      ),
      floatingActionButton: FloatingActionButton(
        backgroundColor: AppColors.amberFill,
        child: Icon(Icons.add, color: _Tokens.navyDark),
        onPressed: () {
          Navigator.push(
            context,
            MaterialPageRoute(
              builder: (_) => const ProductFormScreen(),
            ),
          );
        },
      ),
    );
  }
}