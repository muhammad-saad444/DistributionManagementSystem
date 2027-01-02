// Khata (shop udhaar ledger) for each booker.
//
// Udhaar comes from two places:
//   - every invoice the booker made (read live from `invoices`, so returns, edits and deletions
//     are reflected automatically and nothing is copied or double-counted);
//   - entries in `khata_entries`: payments received and manual udhaar (e.g. an old balance).
// Balance per shop = invoices + manual udhaar - payments.
//
// The office can give a shop an opening balance (type 'opening': what it owed at the start of a
// day). The khata starts from there: everything dated before that day is already inside it, so
// those lines are kept but no longer counted ([KhataLine.covered]).
//
// The screens that show it are in screens/khata.dart.
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/foundation.dart';
import 'package:intl/intl.dart';

import 'package:an_agency/core/account/account.dart';
import 'package:an_agency/core/data/fast_firestore.dart';
import 'package:an_agency/core/providers/shared_lists.dart';
import 'package:an_agency/features/khata/data/khata_revision.dart';

final _day = DateFormat('dd-MM-yyyy');

enum KhataKind { invoice, udhaar, payment }

class KhataLine {
  final String id; // invoice id or khata_entries id
  final KhataKind kind;
  final DateTime date; // business date: the invoice's Sales Date, or the entry's date
  final DateTime createdAt; // orders lines that share a date
  final double amount; // always positive; payments reduce the balance
  final String title;
  final String note;
  final bool office; // a recovery the office entered on the Booker Credit Report (not deleted here)
  final bool opening; // the shop's opening balance, set by the office (a payment: it was in advance)
  bool covered = false; // dated before the opening balance, so already inside it: not counted
  double balanceAfter = 0;
  // For an invoice or udhaar: how much of it payments have paid off (oldest first), and the date
  // of the payment that cleared it. Set by [settleOldestFirst].
  double settled = 0;
  DateTime? closedOn;

  KhataLine({
    required this.id,
    required this.kind,
    required this.date,
    required this.createdAt,
    required this.amount,
    required this.title,
    this.note = '',
    this.office = false,
    this.opening = false,
  });

  double get signed => covered ? 0 : (kind == KhataKind.payment ? -amount : amount);
  bool get isManual => kind != KhataKind.invoice;
  bool get isDebt => kind != KhataKind.payment;

  /// Still to be paid on this invoice or udhaar.
  double get due => isDebt ? (amount - settled).clamp(0, double.infinity).toDouble() : 0;

  /// Fully paid (within half a rupee). A zero-value invoice is closed from the start.
  bool get isClosed => isDebt && due < 0.5;
  bool get isPartlyPaid => isDebt && !isClosed && settled >= 0.5;
}

/// The opening balance [amount] (negative: the shop had paid in advance) as a khata line.
KhataLine openingLine({required String id, required double amount, required DateTime date, DateTime? createdAt, String note = ''}) => KhataLine(
      id: id,
      kind: amount < 0 ? KhataKind.payment : KhataKind.udhaar,
      date: date,
      createdAt: createdAt ?? date,
      amount: amount.abs(),
      title: amount < 0 ? 'Opening balance (advance)' : 'Opening balance',
      note: note,
      office: true,
      opening: true,
    );

/// Starts a shop's khata from its opening balance, if it has one: the lines dated before that day
/// are marked [KhataLine.covered]. Lines on the day itself count on top. Call before adding up.
void startFromOpening(List<KhataLine> lines) {
  DateTime day(KhataLine l) => DateTime(l.date.year, l.date.month, l.date.day);
  KhataLine? start;
  for (final l in lines) {
    l.covered = false;
    if (!l.opening) continue;
    // Two for one shop (saved twice at once): the newest counts.
    if (start == null || l.createdAt.isAfter(start.createdAt)) start = l;
  }
  if (start == null) return;
  for (final l in lines) {
    if (!identical(l, start) && (l.opening || day(l).isBefore(day(start)))) l.covered = true;
  }
}

/// Oldest first; an opening balance comes before everything else on its day. 0: same day.
int compareKhataDays(KhataLine a, KhataLine b) {
  final byDate = DateTime(a.date.year, a.date.month, a.date.day).compareTo(DateTime(b.date.year, b.date.month, b.date.day));
  if (byDate != 0 || a.opening == b.opening) return byDate;
  return a.opening ? -1 : 1;
}

/// Pays off invoices and udhaar oldest first with the shop's payments, so each one can show
/// Closed, Partly paid or Open. [lines] must be oldest first. A payment larger than what is owed
/// at the time is kept as advance and pays the next invoices as they come.
void settleOldestFirst(List<KhataLine> lines) {
  final open = <KhataLine>[]; // debts not yet fully paid, oldest first
  var advance = 0.0;
  for (final l in lines) {
    l.settled = 0;
    l.closedOn = null;
  }
  for (final l in lines) {
    if (l.covered) {
      l.settled = l.isDebt ? l.amount : 0; // nothing left to pay on it: it is in the opening balance
      continue;
    }
    if (l.isDebt) {
      if (advance > 0) {
        final take = advance < l.amount ? advance : l.amount;
        l.settled += take;
        advance -= take;
      }
      if (l.isClosed) {
        l.closedOn = l.date;
      } else {
        open.add(l);
      }
      continue;
    }
    var money = l.amount;
    while (money > 0 && open.isNotEmpty) {
      final d = open.first;
      final take = money < d.due ? money : d.due;
      d.settled += take;
      money -= take;
      if (d.isClosed) {
        d.closedOn = l.date;
        open.removeAt(0);
      }
    }
    advance += money;
  }
}

class ShopKhata {
  final String customer;
  final List<KhataLine> lines; // oldest first, with running balances
  ShopKhata(this.customer, this.lines);

  /// The lines that count: all of them, or those from the opening balance on.
  List<KhataLine> get counted => [for (final l in lines) if (!l.covered) l];

  /// Older than the opening balance, so already inside it.
  List<KhataLine> get covered => [for (final l in lines) if (l.covered) l];

  double get balance => lines.isEmpty ? 0 : lines.last.balanceAfter;
  DateTime? get lastActivity => lines.isEmpty ? null : lines.last.date;
  int get openInvoices => lines.where((l) => l.kind == KhataKind.invoice && !l.isClosed).length;
  int get closedInvoices => lines.where((l) => l.kind == KhataKind.invoice && l.isClosed && !l.covered).length;
}

class KhataBook {
  final List<ShopKhata> shops; // highest balance first
  KhataBook(this.shops);

  double get totalDue => shops.fold(0.0, (s, k) => s + (k.balance > 0 ? k.balance : 0));
  int get shopsOwing => shops.where((k) => k.balance > 0.5).length;
  /// An invoice's khata line by invoice id (for its Closed / Open status), or null.
  KhataLine? invoiceLine(String invoiceId) {
    for (final s in shops) {
      for (final l in s.lines) {
        if (l.kind == KhataKind.invoice && l.id == invoiceId) return l;
      }
    }
    return null;
  }

  ShopKhata? shop(String customer) {
    for (final s in shops) {
      if (s.customer == customer) return s;
    }
    return null;
  }
}

DateTime? _asDate(dynamic v) => v is Timestamp ? v.toDate() : (v is DateTime ? v : null);

DateTime? _salesDate(dynamic v) {
  try {
    return _day.parseStrict((v ?? '').toString().trim());
  } catch (_) {
    return null;
  }
}

Future<QuerySnapshot<Map<String, dynamic>>?> _orNull(Future<QuerySnapshot<Map<String, dynamic>>> q) async {
  try {
    return await q;
  } catch (e) {
    debugPrint('Office recoveries not read: $e');
    return null;
  }
}

// The signed-in booker's own khata. It needs every invoice they ever booked (over a thousand for a
// busy booker), so it comes from their shared lists, which stay open and up to date: an invoice or
// payment saved on this phone, or by the office, is added to them without downloading the rest again.
// What was last read is kept too, for when the lists are closed or couldn't be opened.
List<SharedListProvider> _khataLists(String uid) => [
      bookerList('invoices', uid),
      bookerList('khata_entries', uid),
      // See [_readKhata]: only with the Khata module.
      if (Account.has('khata')) bookerList('customer_recoveries', uid),
    ];

({String uid, List<List<SharedDoc>> from, KhataBook book})? _sharedBook;

/// The khata from the shared lists, worked out once for each change; null when they aren't all open.
KhataBook? _sharedKhata(String uid) {
  final from = <List<SharedDoc>>[];
  for (final l in _khataLists(uid)) {
    final docs = docsNow(l);
    if (docs == null) return null;
    from.add(docs);
  }
  final k = _sharedBook;
  if (k != null && k.uid == uid && _sameLists(k.from, from)) return k.book;
  final book = buildKhataBook(from[0], from[1], from.length > 2 ? from[2] : const []);
  _sharedBook = (uid: uid, from: from, book: book);
  return book;
}

const _khataFreshFor = Duration(minutes: 5);
({String uid, KhataBook book, DateTime at, int revision})? _keptKhata;
({String uid, int revision, Future<KhataBook> book})? _khataLoading;

bool _mine(String userId) => userId == FirebaseAuth.instance.currentUser?.uid;

/// The signed-in booker's khata as last read (maybe a little old), to show while it refreshes.
KhataBook? keptKhata(String userId) =>
    !_mine(userId) ? null : _sharedKhata(userId) ?? (_keptKhata?.uid == userId ? _keptKhata!.book : null);

/// Whether [keptKhata] is recent and nothing was saved since.
bool khataIsFresh(String userId) {
  if (!_mine(userId)) return false;
  if (_sharedKhata(userId) != null) return true;
  final k = _keptKhata;
  return k != null &&
      k.uid == userId &&
      k.revision == khataRevision &&
      DateTime.now().difference(k.at) < _khataFreshFor;
}

/// Loads a booker's whole khata: all their invoices plus their khata entries. The signed-in
/// booker's own comes from [keptKhata] while it's fresh, unless [fresh].
Future<KhataBook> loadKhata(String userId, {bool fresh = false}) async {
  if (!_mine(userId)) {
    // The office always sees the latest: the company's lists while they're open and connected, else a read.
    final open = [for (final l in _companyKhataLists) docsNow(l, live: true)];
    if (fresh || open.contains(null)) return _readKhata(userId);
    return _companyKhata([for (final l in open) l!])[userId] ?? KhataBook(const []);
  }
  if (!fresh && khataIsFresh(userId)) return keptKhata(userId)!;
  final revision = khataRevision;
  final running = _khataLoading;
  if (!fresh && running != null && running.uid == userId && running.revision == revision) return running.book;
  final book = fresh ? _readKhata(userId) : _openKhata(userId);
  _khataLoading = (uid: userId, revision: revision, book: book);
  try {
    final b = await book;
    _keptKhata = (uid: userId, book: b, at: DateTime.now(), revision: revision);
    return b;
  } finally {
    if (identical(_khataLoading?.book, book)) _khataLoading = null;
  }
}

/// Opens the booker's shared lists and works the khata out from them.
Future<KhataBook> _openKhata(String uid) async {
  final lists = _khataLists(uid);
  final docs = await Future.wait([
    sharedDocs(lists[0]),
    sharedDocs(lists[1]),
    if (lists.length > 2)
      sharedDocs(lists[2]).catchError((Object e) {
        debugPrint('Office recoveries not read: $e');
        return <SharedDoc>[];
      }),
  ]);
  return _sharedKhata(uid) ?? buildKhataBook(docs[0], docs[1], docs.length > 2 ? docs[2] : const []);
}

/// The signed-in booker's khata from what this phone saved last time, to show while the newest is on
/// its way; null when it was never saved here in full.
Future<KhataBook?> savedKhata(String uid) async {
  if (!_mine(uid)) return null;
  final docs = await savedDocsOfAll(_khataLists(uid));
  return docs == null ? null : buildKhataBook(docs[0], docs[1], docs.length > 2 ? docs[2] : const []);
}

Future<KhataBook> _readKhata(String userId) async {
  final results = await Future.wait([
    companyCol('invoices').where('userId', isEqualTo: userId).get(),
    companyCol('khata_entries').where('userId', isEqualTo: userId).get(),
    // Recoveries the office entered on the Booker Credit Report before those were saved as khata
    // payments. Part of the Khata module: a company with CRM only can't read them, so skip them.
    _orNull(companyCol('customer_recoveries').where('userId', isEqualTo: userId).get()),
  ]);
  return buildKhataBook(results[0]!.docs, results[1]!.docs, results[2]?.docs ?? const []);
}

/// One shop's part of a booker's khata (for the credit check when booking an invoice): only that
/// shop's invoices and entries, from the booker's lists while they're open and connected, else read
/// from the server, or from the phone's copy on a slow signal.
Future<KhataBook> loadShopKhata(String userId, String shop) async {
  final names = shopNameSpellings(shop);
  final open = [for (final l in _khataLists(userId)) docsNow(l, live: true)];
  if (!open.contains(null)) {
    List<SharedDoc> of(int i, String field) =>
        i < open.length ? [for (final d in open[i]!) if (names.contains(d.data()[field])) d] : const [];
    return buildKhataBook(of(0, 'customer'), of(1, 'customer'), of(2, 'customerName'));
  }
  final results = await Future.wait([
    quickQuery(companyCol('invoices').where('userId', isEqualTo: userId).where('customer', whereIn: names)),
    quickQuery(companyCol('khata_entries').where('userId', isEqualTo: userId).where('customer', whereIn: names)),
    _orNull(quickQuery(companyCol('customer_recoveries').where('userId', isEqualTo: userId).where('customerName', whereIn: names))),
  ]);
  return buildKhataBook(results[0]!.docs, results[1]!.docs, results[2]?.docs ?? const []);
}

/// A shop's name as invoices have it: many older ones were saved with a space before or after it.
List<String> shopNameSpellings(String shop) {
  final n = shop.trim();
  return [n, '$n ', ' $n', ' $n '];
}

List<SharedListProvider> get _companyKhataLists => [
      invoicesList,
      khataEntriesList,
      if (Account.has('khata')) officeRecoveriesList, // see [_readKhata]
    ];

/// Every booker's khata at once, by booker uid, from the company's shared lists.
Future<Map<String, KhataBook>> loadCompanyKhata() async {
  final lists = _companyKhataLists;
  final docs = await Future.wait([
    sharedDocs(lists[0]),
    sharedDocs(lists[1]),
    if (lists.length > 2)
      sharedDocs(lists[2]).catchError((Object e) {
        debugPrint('Office recoveries not read: $e');
        return const <SharedDoc>[];
      }),
  ]);
  return _companyKhata(docs);
}

/// [loadCompanyKhata] from what this device saved last time, to show meanwhile; null if it didn't.
Future<Map<String, KhataBook>?> savedCompanyKhata() async {
  final docs = await savedDocsOfAll(_companyKhataLists);
  return docs == null ? null : _companyKhata(docs);
}

({List<List<SharedDoc>> from, Map<String, KhataBook> books})? _companyBooks;

/// Worked out once for each change of the lists: several screens ask for it.
Map<String, KhataBook> _companyKhata(List<List<SharedDoc>> lists) {
  final kept = _companyBooks;
  if (kept != null && _sameLists(kept.from, lists)) return kept.books;
  final byBooker = <String, List<List<SharedDoc>>>{};
  for (var i = 0; i < lists.length; i++) {
    for (final d in lists[i]) {
      final uid = (d.data()['userId'] ?? '').toString();
      if (uid.isNotEmpty) byBooker.putIfAbsent(uid, () => [[], [], []])[i].add(d);
    }
  }
  final books = {for (final e in byBooker.entries) e.key: buildKhataBook(e.value[0], e.value[1], e.value[2])};
  _companyBooks = (from: lists, books: books);
  return books;
}

bool _sameLists(List<List<SharedDoc>> a, List<List<SharedDoc>> b) {
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (!identical(a[i], b[i])) return false;
  }
  return true;
}

/// A booker's khata from their invoices, khata entries and office recoveries.
KhataBook buildKhataBook(
  List<QueryDocumentSnapshot<Map<String, dynamic>>> invoices,
  List<QueryDocumentSnapshot<Map<String, dynamic>>> entries,
  List<QueryDocumentSnapshot<Map<String, dynamic>>> recoveries,
) {
  final byShop = <String, List<KhataLine>>{};
  for (final d in recoveries) {
    final m = d.data();
    final customer = (m['customerName'] ?? '').toString().trim();
    final amount = (num.tryParse('${m['amountPaid'] ?? 0}') ?? 0).toDouble();
    if (customer.isEmpty || amount <= 0) continue;
    final created = _asDate(m['createdAt']) ?? DateTime.now();
    DateTime? day;
    try {
      day = DateFormat('yyyy-MM-dd').parseStrict((m['dateStr'] ?? '').toString());
    } catch (_) {}
    byShop.putIfAbsent(customer, () => []).add(KhataLine(
          id: d.id,
          kind: KhataKind.payment,
          date: day ?? created,
          createdAt: created,
          amount: amount,
          title: 'Recovery (office)',
          note: 'Booker Credit Report',
          office: true,
        ));
  }
  for (final d in invoices) {
    final m = d.data();
    final customer = (m['customer'] ?? '').toString().trim();
    if (customer.isEmpty) continue;
    final created = _asDate(m['createdAt']) ?? DateTime(2000);
    byShop.putIfAbsent(customer, () => []).add(KhataLine(
          id: d.id,
          kind: KhataKind.invoice,
          date: _salesDate(m['salesDate']) ?? created,
          createdAt: created,
          // grandTotal is what the shop owes after discount (and after any returns the admin processed)
          amount: (num.tryParse('${m['grandTotal'] ?? m['total'] ?? 0}') ?? 0).toDouble(),
          title: 'Invoice #${m['invoiceNumber'] ?? '-'}',
          note: (m['area'] ?? '').toString(),
        ));
  }
  for (final d in entries) {
    final m = d.data();
    final customer = (m['customer'] ?? '').toString().trim();
    if (customer.isEmpty) continue;
    if (m['type'] == 'opening') {
      final created = _asDate(m['createdAt']) ?? DateTime.now();
      byShop.putIfAbsent(customer, () => []).add(openingLine(
            id: d.id,
            amount: (num.tryParse('${m['amount'] ?? 0}') ?? 0).toDouble(),
            date: _asDate(m['date']) ?? created,
            createdAt: created,
            note: (m['note'] ?? '').toString(),
          ));
      continue;
    }
    final isPayment = m['type'] == 'payment';
    final method = (m['method'] ?? '').toString();
    final created = _asDate(m['createdAt']) ?? DateTime.now(); // null while the write is still pending
    byShop.putIfAbsent(customer, () => []).add(KhataLine(
          id: d.id,
          kind: isPayment ? KhataKind.payment : KhataKind.udhaar,
          date: _asDate(m['date']) ?? created,
          createdAt: created,
          amount: (num.tryParse('${m['amount'] ?? 0}') ?? 0).toDouble(),
          title: isPayment ? 'Payment received${method.isEmpty ? '' : ' ($method)'}' : 'Udhaar (manual)',
          note: (m['note'] ?? '').toString(),
        ));
  }

  final shops = byShop.entries.map((e) {
    final lines = e.value
      ..sort((a, b) {
        final byDate = compareKhataDays(a, b);
        return byDate != 0 ? byDate : a.createdAt.compareTo(b.createdAt);
      });
    startFromOpening(lines);
    var running = 0.0;
    for (final l in lines) {
      running += l.signed;
      l.balanceAfter = running;
    }
    settleOldestFirst(lines);
    return ShopKhata(e.key, lines);
  }).toList()
    ..sort((a, b) {
      final byBalance = b.balance.compareTo(a.balance);
      return byBalance != 0 ? byBalance : a.customer.toLowerCase().compareTo(b.customer.toLowerCase());
    });
  return KhataBook(shops);
}

/// Saves a payment ('payment') or manual udhaar ('udhaar') for the signed-in booker.
Future<void> addKhataEntry({
  required String customer,
  required String type,
  required double amount,
  required DateTime date,
  String method = '',
  String note = '',
}) async {
  final user = FirebaseAuth.instance.currentUser;
  if (user == null) throw Exception('Not logged in');
  final saving = companyCol('khata_entries').add({
    'userId': user.uid,
    'userEmail': user.email ?? '',
    'customer': customer.trim(),
    'type': type,
    'amount': amount,
    'method': method,
    'note': note.trim(),
    'date': Timestamp.fromDate(DateTime(date.year, date.month, date.day)),
    'createdAt': FieldValue.serverTimestamp(),
  });
  khataChanged();
  // Stored on the phone at once; on a slow signal don't wait for the server.
  await quickWrite(saving.then((_) {}), what: 'The khata entry for ${customer.trim()}');
}

/// Deletes a payment or manual udhaar.
Future<void> deleteKhataEntry(String id) async {
  await companyCol('khata_entries').doc(id).delete();
  khataChanged();
}
