// The khata screens: the booker's Khata tab, a shop's ledger, and adding an entry.
//
// The booker uses them with editing on (Khata tab); the admin panel uses the same views read-only.
// What a khata is and how it's worked out: data/khata_data.dart.
import 'dart:typed_data';
import 'package:an_agency/core/ui/app_theme.dart';
import 'package:an_agency/core/account/account.dart';
import 'package:an_agency/features/audit/data/audit.dart';
import 'package:an_agency/features/cheques/data/cheques_data.dart';

import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:intl/intl.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

import 'package:an_agency/core/export/print_preview.dart';
import 'package:an_agency/core/account/signed_in.dart';
import 'package:an_agency/features/khata/data/khata_data.dart';
import 'package:an_agency/features/users/data/logins.dart';
import 'package:an_agency/core/ui/saved_note.dart';

class _Tokens {
  static Color get navy => AppColors.navy;
  static Color get navyDark => AppColors.navyDark;
  static Color get amber => AppColors.amber;
  static Color get amberBg => AppColors.amberBg;
  static Color get bg => AppColors.bg;
  static Color get border => AppColors.border;
  static Color get textDark => AppColors.text;
  static Color get muted => AppColors.muted;
  static Color get red => AppColors.red;
  static Color get redBg => AppColors.redBg;
  static Color get green => AppColors.green;
  static Color get greenBg => AppColors.greenBg;

  static TextStyle display({double size = 18, Color? color, FontWeight w = FontWeight.w700}) =>
      GoogleFonts.inter(fontSize: size, fontWeight: w, color: color ?? textDark);
  static TextStyle body({double size = 13, Color? color, FontWeight w = FontWeight.w400}) =>
      GoogleFonts.inter(fontSize: size, fontWeight: w, color: color ?? textDark);
}

final _money = NumberFormat('#,##0');
final _day = DateFormat('dd-MM-yyyy');
String _rs(num v) => 'Rs. ${_money.format(v.round())}';

// =============================================================================
// Booker tab
// =============================================================================

/// The booker's own khata (bottom-nav tab).
class KhataPage extends StatefulWidget {
  const KhataPage({super.key});
  @override
  State<KhataPage> createState() => _KhataPageState();
}

class _KhataPageState extends State<KhataPage> {
  String _bookerName = '';

  @override
  void initState() {
    super.initState();
    _loadName();
  }

  Future<void> _loadName() async {
    final user = signedIn;
    if (user == null) return;
    try {
      final login = await readLogin(user.uid);
      if (!mounted) return;
      setState(() => _bookerName = (login?['username'] ?? user.email).toString());
    } catch (_) {}
  }

  @override
  Widget build(BuildContext context) {
    final uid = signedIn?.uid;
    return Scaffold(
      backgroundColor: _Tokens.bg,
      appBar: AppBar(
        elevation: 0,
        title: Text('Khata', style: _Tokens.display(size: 18, color: AppColors.text, w: FontWeight.w600)),
      ),
      body: uid == null
          ? Center(child: Text('Please log in', style: _Tokens.body(color: _Tokens.muted)))
          : KhataView(userId: uid, bookerName: _bookerName),
    );
  }
}

// =============================================================================
// Shop list (booker + admin)
// =============================================================================

/// A booker's khata: total due and the list of shops. [readOnly] hides adding/deleting (admin).
class KhataView extends StatefulWidget {
  final String userId;
  final String bookerName;
  final bool readOnly;
  const KhataView({super.key, required this.userId, required this.bookerName, this.readOnly = false});

  @override
  State<KhataView> createState() => _KhataViewState();
}

class _KhataViewState extends State<KhataView> {
  late KhataBook? _book = keptKhata(widget.userId); // shows at once; _load refreshes it when it's old
  Object? _error;
  late bool _loading = _book == null;
  bool _saved = false; // showing what the phone saved last time, until the newest arrives
  String _search = '';

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(KhataView old) {
    super.didUpdateWidget(old);
    if (old.userId != widget.userId) _load();
  }

  Future<void> _load({bool fresh = false}) async {
    setState(() {
      _loading = _book == null;
      _error = null;
    });
    if (_book == null) {
      savedKhata(widget.userId).then((b) {
        if (!mounted || b == null || _book != null) return;
        setState(() {
          _book = b;
          _saved = true;
          _loading = false;
        });
      }, onError: (Object e) => debugPrint('Saved khata: $e'));
    }
    try {
      final book = await loadKhata(widget.userId, fresh: fresh);
      if (!mounted) return;
      setState(() {
        _book = book;
        _saved = false;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e;
        _loading = false;
      });
    }
  }

  Future<void> _openShop(String customer) async {
    await Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => KhataShopScreen(
          userId: widget.userId,
          bookerName: widget.bookerName,
          customer: customer,
          readOnly: widget.readOnly,
        ),
      ),
    );
    _load(); // balances may have changed
  }

  Future<void> _newEntryForAnyShop() async {
    final names = _book?.shops.map((s) => s.customer).toList() ?? <String>[];
    final saved = await showKhataEntrySheet(context, shopNames: names);
    if (saved == true) _load();
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) return Center(child: CircularProgressIndicator(color: _Tokens.navy));
    if (_error != null && _book == null) {
      return Center(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Text("Couldn't load the khata", style: _Tokens.body(color: _Tokens.red, w: FontWeight.w600)),
          TextButton(onPressed: _load, child: Text('Retry', style: _Tokens.body(color: _Tokens.navy))),
        ]),
      );
    }
    final book = _book!;
    final q = _search.trim().toLowerCase();
    final shops = q.isEmpty ? book.shops : book.shops.where((s) => s.customer.toLowerCase().contains(q)).toList();

    return Stack(
      children: [
        RefreshIndicator(
          color: _Tokens.navy,
          onRefresh: () => _load(fresh: true),
          child: ListView(
            physics: const AlwaysScrollableScrollPhysics(),
            padding: const EdgeInsets.fromLTRB(14, 14, 14, 96),
            children: [
              if (_saved) SavedNote(failed: _error != null),
              _totalCard(book),
              const SizedBox(height: 12),
              TextField(
                onChanged: (v) => setState(() => _search = v),
                style: _Tokens.body(),
                decoration: InputDecoration(
                  hintText: 'Search shop',
                  prefixIcon: Icon(Icons.search, color: _Tokens.muted),
                  filled: true,
                  fillColor: AppColors.surface,
                  isDense: true,
                  border: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: BorderSide(color: _Tokens.border)),
                  enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: BorderSide(color: _Tokens.border)),
                ),
              ),
              const SizedBox(height: 12),
              if (book.shops.isEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: 40),
                  child: Text(
                    widget.readOnly
                        ? 'No invoices or khata entries for this booker yet.'
                        : 'Your khata fills in automatically from your invoices.\nPayments you record will show here too.',
                    textAlign: TextAlign.center,
                    style: _Tokens.body(color: _Tokens.muted),
                  ),
                )
              else if (shops.isEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: 24),
                  child: Text('No shop matches "$_search"', textAlign: TextAlign.center, style: _Tokens.body(color: _Tokens.muted)),
                )
              else
                ...shops.map(_shopTile),
            ],
          ),
        ),
        if (!widget.readOnly)
          Positioned(
            right: 16,
            bottom: 16,
            child: FloatingActionButton.extended(
              heroTag: 'khata-new-entry',
              backgroundColor: AppColors.amberFill,
              foregroundColor: _Tokens.navyDark,
              elevation: 2,
              icon: const Icon(Icons.add),
              label: Text('New entry', style: _Tokens.body(w: FontWeight.w700, color: _Tokens.navyDark)),
              onPressed: _newEntryForAnyShop,
            ),
          ),
      ],
    );
  }

  Widget _totalCard(KhataBook book) {
    return Container(
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        gradient: const LinearGradient(colors: [Brand.navy, Brand.navyMid]),
        borderRadius: BorderRadius.circular(16),
      ),
      child: Row(
        children: [
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(widget.bookerName.isEmpty ? 'Total due' : 'Total due · ${widget.bookerName}',
                  style: _Tokens.body(size: 12, color: Colors.white70), overflow: TextOverflow.ellipsis),
              const SizedBox(height: 6),
              Text(_rs(book.totalDue), style: _Tokens.display(size: 26, color: Colors.white)),
              const SizedBox(height: 4),
              Text('${book.shopsOwing} of ${book.shops.length} shops owe money',
                  style: _Tokens.body(size: 12, color: Colors.white70)),
            ]),
          ),
          Icon(Icons.menu_book_outlined, color: _Tokens.amber, size: 34),
        ],
      ),
    );
  }

  Widget _shopTile(ShopKhata s) {
    final bal = s.balance;
    final owes = bal > 0.5, advance = bal < -0.5;
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: _Tokens.border),
      ),
      child: ListTile(
        onTap: () => _openShop(s.customer),
        leading: CircleAvatar(
          backgroundColor: owes ? _Tokens.redBg : _Tokens.greenBg,
          child: Text(s.customer.isEmpty ? '?' : s.customer[0].toUpperCase(),
              style: _Tokens.body(w: FontWeight.w700, color: owes ? _Tokens.red : _Tokens.green)),
        ),
        title: Text(s.customer, style: _Tokens.body(size: 14, w: FontWeight.w600), overflow: TextOverflow.ellipsis),
        subtitle: Text(
            [
              if (s.openInvoices > 0) '${s.openInvoices} open',
              if (s.closedInvoices > 0) '${s.closedInvoices} closed',
              if (s.lastActivity != null) 'last ${_day.format(s.lastActivity!)}',
            ].join(' · '),
            style: _Tokens.body(size: 11.5, color: _Tokens.muted)),
        trailing: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            Text(owes ? _rs(bal) : advance ? _rs(-bal) : 'Clear',
                style: _Tokens.body(size: 14, w: FontWeight.w700, color: owes ? _Tokens.red : _Tokens.green)),
            Text(owes ? 'due' : advance ? 'advance' : '', style: _Tokens.body(size: 11, color: _Tokens.muted)),
          ],
        ),
      ),
    );
  }
}

// =============================================================================
// One shop's ledger
// =============================================================================

class KhataShopScreen extends StatefulWidget {
  final String userId;
  final String bookerName;
  final String customer;
  final bool readOnly;
  const KhataShopScreen({
    super.key,
    required this.userId,
    required this.bookerName,
    required this.customer,
    this.readOnly = false,
  });

  @override
  State<KhataShopScreen> createState() => _KhataShopScreenState();
}

class _KhataShopScreenState extends State<KhataShopScreen> {
  ShopKhata? _shop;
  List<Cheque> _cheques = []; // this shop's cheques that haven't cleared yet
  String _show = 'all'; // all, open, closed

  List<KhataLine> _shown(ShopKhata s) => switch (_show) {
        'open' => s.counted.where((l) => l.isDebt && !l.isClosed).toList(),
        'closed' => s.counted.where((l) => l.isDebt && l.isClosed).toList(),
        _ => s.counted,
      };
  bool _loading = true;
  Object? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load({bool fresh = false}) async {
    try {
      final book = await loadKhata(widget.userId, fresh: fresh);
      final cheques = await loadOpenChequesFor(widget.customer, widget.userId).catchError((Object e) {
        debugPrint('Cheques for the shop: $e');
        return <Cheque>[];
      });
      if (!mounted) return;
      setState(() {
        _shop = book.shop(widget.customer) ?? ShopKhata(widget.customer, []);
        _cheques = cheques;
        _loading = false;
        _error = null;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e;
        _loading = false;
      });
    }
  }

  /// Cheques given by the shop that aren't money yet: the balance above doesn't count them.
  Widget _chequesCard() {
    final total = _cheques.fold<double>(0, (s, c) => s + c.amount);
    return Container(
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 10),
      decoration: BoxDecoration(color: AppColors.blueBg, borderRadius: BorderRadius.circular(12)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Icon(Icons.money_outlined, size: 18, color: AppColors.blue),
          const SizedBox(width: 8),
          Expanded(
            child: Text('Cheques not cleared yet: ${_rs(total)}',
                style: _Tokens.body(w: FontWeight.w700, color: AppColors.blue)),
          ),
        ]),
        const SizedBox(height: 4),
        Text('Not taken off the balance until they clear.', style: _Tokens.body(size: 12, color: _Tokens.muted)),
        const SizedBox(height: 6),
        for (final c in _cheques)
          Padding(
            padding: const EdgeInsets.only(top: 3),
            child: Row(children: [
              Expanded(
                child: Text('${c.title} · dated ${_day.format(c.chequeDate)} · ${c.status.label.toLowerCase()}',
                    style: _Tokens.body(size: 12.5)),
              ),
              Text(_rs(c.amount), style: _Tokens.body(size: 12.5, w: FontWeight.w600)),
            ]),
          ),
      ]),
    );
  }

  Future<void> _addEntry(String type) async {
    final saved = await showKhataEntrySheet(
      context,
      customer: widget.customer,
      type: type,
      suggestedAmount: type == 'payment' && (_shop?.balance ?? 0) > 0 ? _shop!.balance : null,
    );
    if (saved == true) _load();
  }

  Future<void> _delete(KhataLine l) async {
    if (!await ensureOpenPeriod(context, l.date) || !mounted) return;
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text('Delete entry?', style: _Tokens.display(size: 17)),
        content: Text('${l.title} · ${_rs(l.amount)} on ${_day.format(l.date)}', style: _Tokens.body(color: _Tokens.muted)),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: Text('Cancel', style: _Tokens.body(color: _Tokens.muted))),
          TextButton(onPressed: () => Navigator.pop(c, true), child: Text('Delete', style: _Tokens.body(color: _Tokens.red, w: FontWeight.w700))),
        ],
      ),
    );
    if (ok != true) return;
    try {
      await deleteKhataEntry(l.id);
      logAudit(
        area: AuditArea.payment,
        action: AuditAction.delete,
        refId: l.id,
        title: '${l.title} · ${widget.customer}',
        amount: l.amount,
        changes: [AuditChange('Date', _day.format(l.date), ''), if (l.note.isNotEmpty) AuditChange('Note', l.note, '')],
      );
      _load();
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text("Couldn't delete the entry. Try again.")));
    }
  }

  @override
  Widget build(BuildContext context) {
    final shop = _shop;
    return Scaffold(
      backgroundColor: _Tokens.bg,
      appBar: AppBar(
        elevation: 0,
        title: Text(widget.customer, style: _Tokens.display(size: 17, color: AppColors.text, w: FontWeight.w600), overflow: TextOverflow.ellipsis),
        actions: [
          IconButton(
            tooltip: 'Print / share statement',
            icon: Icon(Icons.print_outlined, color: AppColors.text),
            onPressed: shop == null || shop.lines.isEmpty
                ? null
                : () => showPrintPreview(
                      context,
                      title: 'Khata · ${widget.customer}',
                      buildPdf: () => _statementPdf(shop, widget.bookerName),
                      fileName: 'Khata_${widget.customer.replaceAll(RegExp(r'[^A-Za-z0-9]+'), '_')}.pdf',
                    ),
          ),
        ],
      ),
      body: _loading
          ? Center(child: CircularProgressIndicator(color: _Tokens.navy))
          : _error != null
              ? Center(child: TextButton(onPressed: _load, child: Text("Couldn't load. Retry", style: _Tokens.body(color: _Tokens.red))))
              : RefreshIndicator(
                  color: _Tokens.navy,
                  onRefresh: () => _load(fresh: true),
                  child: ListView(
                    physics: const AlwaysScrollableScrollPhysics(),
                    padding: const EdgeInsets.all(14),
                    children: [
                      _balanceCard(shop!),
                      if (_cheques.isNotEmpty) ...[const SizedBox(height: 12), _chequesCard()],
                      if (!widget.readOnly) ...[
                        const SizedBox(height: 12),
                        Row(children: [
                          Expanded(
                            child: ElevatedButton.icon(
                              style: ElevatedButton.styleFrom(
                                backgroundColor: AppColors.greenFill,
                                foregroundColor: Colors.white,
                                elevation: 0,
                                padding: const EdgeInsets.symmetric(vertical: 13),
                                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                              ),
                              icon: const Icon(Icons.call_received, size: 18),
                              label: Text('Payment received', style: _Tokens.body(w: FontWeight.w700, color: Colors.white)),
                              onPressed: () => _addEntry('payment'),
                            ),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: OutlinedButton.icon(
                              style: OutlinedButton.styleFrom(
                                foregroundColor: _Tokens.red,
                                side: BorderSide(color: _Tokens.red),
                                padding: const EdgeInsets.symmetric(vertical: 13),
                                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                              ),
                              icon: const Icon(Icons.call_made, size: 18),
                              label: Text('Add udhaar', style: _Tokens.body(w: FontWeight.w700, color: _Tokens.red)),
                              onPressed: () => _addEntry('udhaar'),
                            ),
                          ),
                        ]),
                      ],
                      const SizedBox(height: 16),
                      Text('Entries', style: _Tokens.display(size: 15, color: _Tokens.navy)),
                      const SizedBox(height: 8),
                      if (shop.lines.isNotEmpty)
                        Padding(
                          padding: const EdgeInsets.only(bottom: 10),
                          child: Wrap(spacing: 8, children: [
                            for (final (key, label) in [
                              ('all', 'All'),
                              ('open', 'Open (${shop.counted.where((l) => l.isDebt && !l.isClosed).length})'),
                              ('closed', 'Closed (${shop.counted.where((l) => l.isDebt && l.isClosed).length})'),
                            ])
                              ChoiceChip(
                                label: Text(label, style: _Tokens.body(size: 12, w: FontWeight.w600,
                                    color: _show == key ? _Tokens.navyDark : _Tokens.muted)),
                                selected: _show == key,
                                selectedColor: _Tokens.amberBg,
                                backgroundColor: AppColors.surface,
                                side: BorderSide(color: _Tokens.border),
                                showCheckmark: false,
                                onSelected: (_) => setState(() => _show = key),
                              ),
                          ]),
                        ),
                      if (_shown(shop).isEmpty)
                        Padding(
                          padding: const EdgeInsets.only(top: 20),
                          child: Text(
                              shop.lines.isEmpty
                                  ? 'No entries yet.'
                                  : _show == 'open'
                                      ? 'Nothing open. Every invoice is paid.'
                                      : 'No closed invoices yet.',
                              textAlign: TextAlign.center,
                              style: _Tokens.body(color: _Tokens.muted)),
                        ),
                      ..._shown(shop).reversed.map(_lineTile), // newest first
                      if (_show == 'all' && shop.covered.isNotEmpty)
                        Theme(
                          data: Theme.of(context).copyWith(dividerColor: Colors.transparent),
                          child: ExpansionTile(
                            tilePadding: const EdgeInsets.symmetric(horizontal: 4),
                            title: Text('Before the opening balance (${shop.covered.length})',
                                style: _Tokens.body(w: FontWeight.w700, color: _Tokens.navy)),
                            subtitle: Text('Already inside the opening balance, so not counted again.',
                                style: _Tokens.body(size: 12, color: _Tokens.muted)),
                            children: [for (final l in shop.covered.reversed) Opacity(opacity: .65, child: _lineTile(l))],
                          ),
                        ),
                    ],
                  ),
                ),
    );
  }

  Widget _balanceCard(ShopKhata s) {
    final bal = s.balance;
    final owes = bal > 0.5, advance = bal < -0.5;
    final udhaar = s.counted.where((l) => l.kind != KhataKind.payment).fold(0.0, (a, l) => a + l.amount);
    final paid = s.counted.where((l) => l.kind == KhataKind.payment).fold(0.0, (a, l) => a + l.amount);
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: owes ? _Tokens.redBg : _Tokens.greenBg,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: owes ? _Tokens.red.withValues(alpha: .25) : _Tokens.green.withValues(alpha: .25)),
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(owes ? 'Shop owes' : advance ? 'Advance with you' : 'All clear', style: _Tokens.body(size: 12.5, color: _Tokens.muted)),
        const SizedBox(height: 4),
        Text(_rs(bal.abs()), style: _Tokens.display(size: 26, color: owes ? _Tokens.red : _Tokens.green)),
        const SizedBox(height: 10),
        Row(children: [
          Expanded(child: _mini('Total udhaar', _rs(udhaar))),
          Expanded(child: _mini('Total received', _rs(paid))),
        ]),
      ]),
    );
  }

  Widget _mini(String label, String value) => Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(label, style: _Tokens.body(size: 11, color: _Tokens.muted)),
        Text(value, style: _Tokens.body(size: 13.5, w: FontWeight.w700)),
      ]);

  Widget _lineTile(KhataLine l) {
    final isPay = l.kind == KhataKind.payment;
    final icon = l.kind == KhataKind.invoice
        ? Icons.receipt_long_outlined
        : l.opening
            ? Icons.flag_outlined
            : isPay
            ? Icons.call_received
            : Icons.edit_note;
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.fromLTRB(12, 10, 6, 10),
      decoration: BoxDecoration(color: AppColors.surface, borderRadius: BorderRadius.circular(12), border: Border.all(color: _Tokens.border)),
      child: Row(children: [
        CircleAvatar(
          radius: 18,
          backgroundColor: isPay ? _Tokens.greenBg : (l.kind == KhataKind.invoice ? _Tokens.amberBg : _Tokens.redBg),
          child: Icon(icon, size: 18, color: isPay ? _Tokens.green : (l.kind == KhataKind.invoice ? AppColors.amberDark : _Tokens.red)),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(l.title, style: _Tokens.body(w: FontWeight.w600)),
            Text([_day.format(l.date), if (l.note.isNotEmpty) l.note].join(' · '),
                style: _Tokens.body(size: 11.5, color: _Tokens.muted), maxLines: 2, overflow: TextOverflow.ellipsis),
            if (l.isDebt) Padding(padding: const EdgeInsets.only(top: 4), child: KhataStatusPill(l)),
          ]),
        ),
        Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
          Text('${isPay ? '−' : '+'} ${_rs(l.amount)}', style: _Tokens.body(w: FontWeight.w700, color: isPay ? _Tokens.green : _Tokens.red)),
          if (!l.covered) Text('Bal ${_rs(l.balanceAfter)}', style: _Tokens.body(size: 11, color: _Tokens.muted)),
        ]),
        if (!widget.readOnly && l.isManual && !l.office)
          IconButton(
            tooltip: 'Delete entry',
            icon: Icon(Icons.delete_outline, size: 20, color: _Tokens.muted),
            onPressed: () => _delete(l),
          )
        else
          const SizedBox(width: 8),
      ]),
    );
  }
}

/// Closed (paid in full), Partly paid (with what is left) or Open, for an invoice or udhaar.
class KhataStatusPill extends StatelessWidget {
  final KhataLine line;
  const KhataStatusPill(this.line, {super.key});

  @override
  Widget build(BuildContext context) {
    final l = line;
    final (String text, Color color, Color bg, IconData icon) = l.covered
        ? ('In the opening balance', _Tokens.muted, _Tokens.bg, Icons.flag_outlined)
        : l.isClosed
        ? ('Closed${l.closedOn == null ? '' : ' · ${_day.format(l.closedOn!)}'}', _Tokens.green, _Tokens.greenBg, Icons.check_circle)
        : l.isPartlyPaid
            ? ('Partly paid · ${_rs(l.due)} left', AppColors.amberDark, _Tokens.amberBg, Icons.timelapse)
            : ('Open · ${_rs(l.due)} due', _Tokens.red, _Tokens.redBg, Icons.radio_button_unchecked);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(20)),
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        Icon(icon, size: 12, color: color),
        const SizedBox(width: 4),
        Text(text, style: _Tokens.body(size: 11, color: color, w: FontWeight.w700)),
      ]),
    );
  }
}

// =============================================================================
// Entry form
// =============================================================================

/// Bottom sheet to record a payment or manual udhaar. Returns true when saved.
/// Without [customer], the booker types or picks the shop (from [shopNames]).
Future<bool?> showKhataEntrySheet(
  BuildContext context, {
  String? customer,
  String type = 'payment',
  double? suggestedAmount,
  List<String> shopNames = const [],
}) {
  return showModalBottomSheet<bool>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    backgroundColor: AppColors.surface,
    shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(18))),
    builder: (_) => _KhataEntrySheet(customer: customer, type: type, suggestedAmount: suggestedAmount, shopNames: shopNames),
  );
}

class _KhataEntrySheet extends StatefulWidget {
  final String? customer;
  final String type;
  final double? suggestedAmount;
  final List<String> shopNames;
  const _KhataEntrySheet({this.customer, required this.type, this.suggestedAmount, required this.shopNames});

  @override
  State<_KhataEntrySheet> createState() => _KhataEntrySheetState();
}

class _KhataEntrySheetState extends State<_KhataEntrySheet> {
  late String _type = widget.type;
  TextEditingController? _shopField; // the autocomplete's own field, when the shop isn't fixed
  late final _amount = TextEditingController(
      text: widget.suggestedAmount == null ? '' : widget.suggestedAmount!.round().toString());
  final _note = TextEditingController();
  String _method = 'Cash';
  DateTime _date = DateTime.now();
  // a cheque: kept as "in hand" until it clears, then it becomes the payment
  final _chqBank = TextEditingController();
  final _chqNo = TextEditingController();
  DateTime _chqDate = DateTime.now();
  bool get _isCheque => _type == 'payment' && _method == 'Cheque';
  bool _saving = false;
  String? _error;

  Future<void> _save() async {
    final shop = (widget.customer ?? _shopField?.text ?? '').trim();
    final amount = double.tryParse(_amount.text.replaceAll(',', '').trim()) ?? 0;
    if (shop.isEmpty) return setState(() => _error = 'Enter the shop name');
    if (amount <= 0) return setState(() => _error = 'Enter an amount greater than 0');
    if (_isCheque && _chqNo.text.trim().isEmpty) return setState(() => _error = 'Enter the cheque number');
    if (_isCheque) return _saveCheque(shop, amount);
    if (!await ensureOpenPeriod(context, _date)) return;
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await addKhataEntry(
        customer: shop,
        type: _type,
        amount: amount,
        date: _date,
        method: _type == 'payment' ? _method : '',
        note: _note.text,
      );
      if (mounted) Navigator.pop(context, true);
    } catch (_) {
      if (mounted) {
        setState(() {
          _saving = false;
          _error = "Couldn't save. Check your internet connection and try again.";
        });
      }
    }
  }

  /// Not money yet: recorded as a cheque in hand; the office deposits it and, once it clears,
  /// the payment goes into the khata.
  Future<void> _saveCheque(String shop, double amount) async {
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await addCheque(
        customer: shop,
        bank: _chqBank.text,
        number: _chqNo.text,
        amount: amount,
        chequeDate: _chqDate,
        receivedOn: _date,
        note: _note.text,
      );
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Cheque saved. It counts in the khata once it clears.')));
      Navigator.pop(context, true);
    } catch (_) {
      if (mounted) {
        setState(() {
          _saving = false;
          _error = "Couldn't save. Check your internet connection and try again.";
        });
      }
    }
  }

  InputDecoration _dec(String label) => InputDecoration(
        labelText: label,
        labelStyle: _Tokens.body(color: _Tokens.muted),
        filled: true,
        fillColor: _Tokens.bg,
        isDense: true,
        border: OutlineInputBorder(borderRadius: BorderRadius.circular(10), borderSide: BorderSide.none),
        enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(10), borderSide: BorderSide(color: _Tokens.border)),
        focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(10), borderSide: BorderSide(color: _Tokens.amber, width: 1.5)),
      );

  @override
  Widget build(BuildContext context) {
    final isPay = _type == 'payment';
    return Padding(
      padding: EdgeInsets.fromLTRB(18, 12, 18, 18 + MediaQuery.of(context).viewInsets.bottom),
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Center(
              child: Container(width: 40, height: 5, decoration: BoxDecoration(color: _Tokens.border, borderRadius: BorderRadius.circular(10))),
            ),
            const SizedBox(height: 14),
            SegmentedButton<String>(
              segments: const [
                ButtonSegment(value: 'payment', label: Text('Payment received'), icon: Icon(Icons.call_received)),
                ButtonSegment(value: 'udhaar', label: Text('Add udhaar'), icon: Icon(Icons.call_made)),
              ],
              selected: {_type},
              onSelectionChanged: (s) => setState(() => _type = s.first),
            ),
            const SizedBox(height: 14),
            if (widget.customer == null)
              Autocomplete<String>(
                optionsBuilder: (v) => widget.shopNames.where((n) => n.toLowerCase().contains(v.text.toLowerCase())),
                fieldViewBuilder: (context, ctrl, focus, onSubmit) {
                  _shopField = ctrl;
                  return TextField(controller: ctrl, focusNode: focus, style: _Tokens.body(), decoration: _dec('Shop name'));
                },
              )
            else
              Text(widget.customer!, style: _Tokens.display(size: 16)),
            const SizedBox(height: 12),
            TextField(
              controller: _amount,
              keyboardType: const TextInputType.numberWithOptions(decimal: true),
              style: _Tokens.body(size: 16, w: FontWeight.w600),
              decoration: _dec('Amount (Rs.)'),
            ),
            if (isPay) ...[
              const SizedBox(height: 12),
              Wrap(
                spacing: 8,
                children: ['Cash', 'Online', 'Cheque']
                    .map((m) => ChoiceChip(
                          label: Text(m, style: _Tokens.body(size: 12.5)),
                          selected: _method == m,
                          selectedColor: _Tokens.amberBg,
                          onSelected: (_) => setState(() => _method = m),
                        ))
                    .toList(),
              ),
            ],
            if (_isCheque) ...[
              const SizedBox(height: 12),
              Row(children: [
                Expanded(child: TextField(controller: _chqBank, style: _Tokens.body(), decoration: _dec('Bank'))),
                const SizedBox(width: 10),
                Expanded(child: TextField(controller: _chqNo, style: _Tokens.body(), decoration: _dec('Cheque #'))),
              ]),
              const SizedBox(height: 10),
              OutlinedButton.icon(
                icon: Icon(Icons.event_outlined, size: 16, color: _Tokens.navy),
                label: Text('Date on the cheque: ${_day.format(_chqDate)}', style: _Tokens.body(color: _Tokens.navy, w: FontWeight.w600)),
                style: OutlinedButton.styleFrom(
                  padding: const EdgeInsets.symmetric(vertical: 12),
                  side: BorderSide(color: _Tokens.border),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                ),
                onPressed: () async {
                  final picked = await showDatePicker(
                    context: context,
                    initialDate: _chqDate,
                    firstDate: DateTime(2020),
                    lastDate: DateTime.now().add(const Duration(days: 365)),
                  );
                  if (picked != null) setState(() => _chqDate = picked);
                },
              ),
              const SizedBox(height: 6),
              Text('Counts as paid once the cheque clears; until then the office sees it under Cheques.',
                  style: _Tokens.body(size: 12, color: _Tokens.muted)),
            ],
            const SizedBox(height: 12),
            Row(children: [
              Expanded(
                child: OutlinedButton.icon(
                  icon: Icon(Icons.calendar_today_outlined, size: 16, color: _Tokens.navy),
                  label: Text(_day.format(_date), style: _Tokens.body(color: _Tokens.navy, w: FontWeight.w600)),
                  style: OutlinedButton.styleFrom(
                    padding: const EdgeInsets.symmetric(vertical: 12),
                    side: BorderSide(color: _Tokens.border),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                  ),
                  onPressed: () async {
                    final picked = await showDatePicker(
                      context: context,
                      initialDate: _date,
                      firstDate: DateTime(2020),
                      lastDate: DateTime.now().add(const Duration(days: 365)),
                    );
                    if (picked != null) setState(() => _date = picked);
                  },
                ),
              ),
            ]),
            const SizedBox(height: 12),
            TextField(controller: _note, style: _Tokens.body(), decoration: _dec('Note (optional)')),
            if (_error != null) ...[
              const SizedBox(height: 10),
              Text(_error!, style: _Tokens.body(color: _Tokens.red, size: 12.5)),
            ],
            const SizedBox(height: 16),
            ElevatedButton(
              style: ElevatedButton.styleFrom(
                backgroundColor: isPay ? AppColors.greenFill : AppColors.redFill,
                foregroundColor: Colors.white,
                elevation: 0,
                padding: const EdgeInsets.symmetric(vertical: 14),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
              ),
              onPressed: _saving ? null : _save,
              child: _saving
                  ? const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                  : Text(_isCheque ? 'Save cheque' : isPay ? 'Save payment' : 'Save udhaar', style: _Tokens.body(w: FontWeight.w700, color: Colors.white)),
            ),
          ],
        ),
      ),
    );
  }
}

// =============================================================================
// PDF statement (one shop)
// =============================================================================

Future<Uint8List> _statementPdf(ShopKhata shop, String bookerName) async {
  final doc = pw.Document();
  final udhaar = shop.counted.where((l) => l.kind != KhataKind.payment).fold(0.0, (a, l) => a + l.amount);
  final paid = shop.counted.where((l) => l.kind == KhataKind.payment).fold(0.0, (a, l) => a + l.amount);
  pw.Widget cell(String t, {bool bold = false, pw.TextAlign align = pw.TextAlign.right, PdfColor? color}) => pw.Padding(
        padding: const pw.EdgeInsets.symmetric(horizontal: 5, vertical: 4),
        child: pw.Text(t, textAlign: align, style: pw.TextStyle(fontSize: 9, fontWeight: bold ? pw.FontWeight.bold : null, color: color)),
      );
  String m(double v) => _money.format(v.round());

  doc.addPage(pw.MultiPage(
    pageFormat: PdfPageFormat.a4.copyWith(marginLeft: 36, marginRight: 36, marginTop: 36, marginBottom: 36),
    build: (_) => [
      pw.Row(mainAxisAlignment: pw.MainAxisAlignment.spaceBetween, crossAxisAlignment: pw.CrossAxisAlignment.end, children: [
        pw.Text(Account.companyName, style: pw.TextStyle(fontSize: 18, fontWeight: pw.FontWeight.bold)),
        pw.Text('Khata Statement', style: pw.TextStyle(fontSize: 16, fontWeight: pw.FontWeight.bold)),
        pw.Text(_day.format(DateTime.now()), style: const pw.TextStyle(fontSize: 10)),
      ]),
      pw.SizedBox(height: 6),
      pw.Text('Shop: ${shop.customer}', style: pw.TextStyle(fontSize: 12, fontWeight: pw.FontWeight.bold)),
      if (bookerName.isNotEmpty) pw.Text('Booker: $bookerName', style: const pw.TextStyle(fontSize: 10, color: PdfColors.grey700)),
      pw.SizedBox(height: 12),
      pw.Table(
        border: pw.TableBorder.all(color: PdfColors.grey500, width: 0.5),
        columnWidths: const {
          0: pw.FixedColumnWidth(62),
          1: pw.FlexColumnWidth(1),
          2: pw.FixedColumnWidth(70),
          3: pw.FixedColumnWidth(70),
          4: pw.FixedColumnWidth(76),
          5: pw.FixedColumnWidth(64),
        },
        children: [
          pw.TableRow(repeat: true, decoration: const pw.BoxDecoration(color: PdfColors.grey300), children: [
            cell('Date', bold: true, align: pw.TextAlign.left),
            cell('Details', bold: true, align: pw.TextAlign.left),
            cell('Udhaar', bold: true),
            cell('Received', bold: true),
            cell('Balance', bold: true),
            cell('Status', bold: true, align: pw.TextAlign.left),
          ]),
          ...shop.counted.map((l) => pw.TableRow(children: [
                cell(_day.format(l.date), align: pw.TextAlign.left),
                cell(l.note.isEmpty ? l.title : '${l.title} · ${l.note}', align: pw.TextAlign.left),
                cell(l.kind == KhataKind.payment ? '' : m(l.amount)),
                cell(l.kind == KhataKind.payment ? m(l.amount) : ''),
                cell(m(l.balanceAfter)),
                cell(
                  !l.isDebt ? '' : l.isClosed ? 'Closed' : l.isPartlyPaid ? '${m(l.due)} left' : 'Open',
                  align: pw.TextAlign.left,
                  color: !l.isDebt ? null : l.isClosed ? PdfColors.green800 : PdfColors.red800,
                ),
              ])),
          pw.TableRow(decoration: const pw.BoxDecoration(color: PdfColors.grey100), children: [
            cell(''),
            cell('TOTAL', bold: true, align: pw.TextAlign.left),
            cell(m(udhaar), bold: true),
            cell(m(paid), bold: true),
            cell(m(shop.balance), bold: true, color: shop.balance > 0.5 ? PdfColors.red800 : PdfColors.green800),
            cell(''),
          ]),
        ],
      ),
      pw.SizedBox(height: 10),
      pw.Align(
        alignment: pw.Alignment.centerRight,
        child: pw.Text(
          shop.balance > 0.5
              ? 'Amount due: PKR ${m(shop.balance)}'
              : shop.balance < -0.5
                  ? 'Advance: PKR ${m(-shop.balance)}'
                  : 'All clear',
          style: pw.TextStyle(fontSize: 13, fontWeight: pw.FontWeight.bold),
        ),
      ),
    ],
  ));
  return doc.save();
}
