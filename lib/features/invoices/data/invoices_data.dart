// Reading and saving invoices (`invoices`), for the booker's form and list and the office's list.
//
// Changing or deleting one that exists moves stock too: see updateInvoiceWithStock and
// deleteInvoiceWithStock in inventory_data.dart.
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/foundation.dart';
import 'package:intl/intl.dart';

import 'package:an_agency/core/account/account.dart';
import 'package:an_agency/core/data/fast_firestore.dart';
import 'package:an_agency/features/inventory/data/inventory_data.dart';
import 'package:an_agency/features/khata/data/khata_revision.dart';

/// An invoice as saved.
class SavedInvoice {
  final DocumentSnapshot<Map<String, dynamic>> _doc; // also marks the place in the list for the next page
  const SavedInvoice(this._doc);

  String get id => _doc.id;
  Map<String, dynamic> get data => _doc.data() ?? <String, dynamic>{};
}

/// Which invoices the office's list shows: everyone's, or one booker's; all dates, or one sales date.
class InvoiceFilter {
  final String? userId;
  final DateTime? salesDate;
  const InvoiceFilter({this.userId, this.salesDate});

  /// Newest first.
  Query<Map<String, dynamic>> get _query {
    Query<Map<String, dynamic>> q = companyCol('invoices');
    if ((userId ?? '').isNotEmpty) q = q.where('userId', isEqualTo: userId);
    if (salesDate case final d?) q = q.where('salesDate', isEqualTo: DateFormat('dd-MM-yyyy').format(d));
    return q.orderBy('createdAt', descending: true);
  }
}

/// One page of the office's list, after [after] when given: from the server, or [saved]: only what
/// this device already has.
Future<List<SavedInvoice>> readInvoicePage(InvoiceFilter filter, {required int size, SavedInvoice? after, bool saved = false}) async {
  var q = filter._query.limit(size);
  if (after != null) q = q.startAfterDocument(after._doc);
  final snap = await q.get(GetOptions(source: saved ? Source.cache : Source.server));
  return [for (final d in snap.docs) SavedInvoice(d)];
}

/// Every invoice matching [filter] (for Excel and printing).
Future<List<SavedInvoice>> readAllInvoices(InvoiceFilter filter) async =>
    [for (final d in (await filter._query.get()).docs) SavedInvoice(d)];

/// One invoice as it is now, or null when it was deleted. [fromServer]: fail rather than use this
/// device's own copy.
Future<SavedInvoice?> readInvoice(String id, {bool fromServer = false}) async {
  final doc = await companyCol('invoices')
      .doc(id)
      .get(GetOptions(source: fromServer ? Source.server : Source.serverAndCache));
  return doc.exists ? SavedInvoice(doc) : null;
}

/// The newest [limit] invoices made by the login [email], kept up to date.
Stream<List<SavedInvoice>> watchInvoicesOf(String? email, {required int limit}) => companyCol('invoices')
    .where('userEmail', isEqualTo: email)
    .orderBy('createdAt', descending: true)
    .limit(limit)
    .snapshots()
    .map((s) => [for (final d in s.docs) SavedInvoice(d)]);

/// The number on the booker's last invoice; 0 when they have none.
Future<int> lastInvoiceNumber(String userId) async {
  final snap = await companyCol('invoices')
      .where('userId', isEqualTo: userId)
      .orderBy('createdAt', descending: true)
      .limit(1)
      .get();
  return snap.docs.isEmpty ? 0 : int.tryParse('${snap.docs.first.data()['invoiceNumber'] ?? 0}') ?? 0;
}

/// A sales date the way `salesDateTs` keeps it.
Timestamp salesDayStamp(DateTime day) => Timestamp.fromDate(day);

/// The sales date in an invoice's `salesDateTs`, or null (older invoices only have the text).
DateTime? stampedSalesDay(Map<String, dynamic> invoice) {
  final ts = invoice['salesDateTs'];
  return ts is Timestamp ? ts.toDate() : null;
}

/// Saves a new invoice and takes its [lines] (QTY + FOC) out of its warehouse's stock together.
/// If stock can't be updated (e.g. an offline product list) the invoice is saved alone; the
/// office's Stock screen takes its stock out later.
///
/// True once the server has it, false when it's on this phone and still on its way (quickWrite).
/// Throws when it couldn't be saved at all.
Future<bool> saveNewInvoice(Map<String, dynamic> invoice, {required List<Map<String, String>> lines}) async {
  final ref = companyCol('invoices').doc();
  final what = 'Invoice #${invoice['invoiceNumber']}';
  bool reached;
  try {
    final batch = FirebaseFirestore.instance.batch();
    final stock = await addInvoiceStockMoves(
      batch,
      afterItems: lines,
      deleting: false,
      invoiceId: ref.id,
      invoiceNo: '${invoice['invoiceNumber']}',
      shop: '${invoice['customer'] ?? ''}',
      warehouseId: invoice['warehouseId'] as String,
    );
    batch.set(ref, {...invoice, ...?stock?.fields});
    reached = await quickWrite(
      batch.commit(),
      what: what,
      retry: () => ref.set(invoice), // the server refused the stock part: save the invoice alone
    );
  } catch (e) {
    debugPrint('Saving invoice with stock failed, saving it alone: $e');
    reached = await quickWrite(ref.set(invoice), what: what);
  }
  khataChanged(); // the Khata and Customers tabs read their figures again
  return reached;
}
