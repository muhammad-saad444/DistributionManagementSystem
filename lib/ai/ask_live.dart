// "Ask depotOS" in the office's menu, on the company's own records: the same ones the dashboard
// counts, kept in sync while the page is open. Read-only. The records never leave the app; only the
// question goes to Claude (ask_claude.dart), and not when it names a shop, area, booker or product.
// For now only depotOS's own login uses Claude; companies' questions are matched by their words
// (ask_words.dart) and stay in the app until they have agreed.
import 'dart:async';

import 'package:flutter/material.dart';

import '../Admin/dashboard_data.dart';
import '../account/account.dart';
import '../ui/app_theme.dart';
import 'ask_advice.dart';
import 'ask_claude.dart';
import 'ask_data.dart';
import 'ask_screen.dart';
import 'ask_words.dart';

/// Whether this person's questions go to Claude.
bool get asksClaude => Account.isSuperAdmin;

/// The companies whose figures (without names) may go to Claude for suggestions. A company is added
/// once it has agreed.
const adviceCompanies = {'demo-company'};
bool get getsAdvice => asksClaude && adviceCompanies.contains(Account.companyId);

/// The names of [docs] (products) still on sale.
List<String> productsOnSale(Iterable<Map<String, dynamic>> docs) => [
      for (final m in docs)
        if (m['active'] != false && (m['productName'] ?? '').toString().trim().isNotEmpty) m['productName'].toString().trim(),
    ];

AskBusiness businessFrom(BusinessRecords r, List<String> products, DateTime now) => AskBusiness(
      now: now,
      invoices: r.invoices,
      entries: r.entries,
      shops: [for (final m in r.customers) AskShop((m['name'] ?? '').toString().trim(), area: (m['area'] ?? '').toString().trim())],
      products: products,
      bookers: r.bookerNames,
    );

class AskLiveScreen extends StatefulWidget {
  const AskLiveScreen({super.key});

  @override
  State<AskLiveScreen> createState() => _AskLiveScreenState();
}

class _AskLiveScreenState extends State<AskLiveScreen> {
  final _subs = <StreamSubscription<Object?>>[];
  BusinessRecords? _records;
  List<String>? _products;
  bool _live = false;
  bool _missed = false; // Claude didn't answer the last question

  @override
  void initState() {
    super.initState();
    if (asksClaude) readyClaude();
    _subs.add(watchBusiness().listen((r) {
      if (!mounted) return;
      setState(() {
        _records = r.$1;
        _live = r.$2;
      });
    }));
    _subs.add(companyCol('products').snapshots().listen((s) {
      if (mounted) setState(() => _products = productsOnSale(s.docs.map((d) => d.data())));
    }, onError: (Object e) {
      debugPrint('Ask: products not read: $e'); // only the unsold ones are missed
      if (mounted) setState(() => _products = const []);
    }));
  }

  @override
  void dispose() {
    for (final s in _subs) {
      s.cancel();
    }
    super.dispose();
  }

  Future<AskQuery?> _understand(String q) async {
    if (_missed) setState(() => _missed = false);
    if (namesOne(q, _business())) return null;
    final words = understandWords(q);
    if (!asksClaude || words?.topic == AskTopic.advice) return words;
    return askClaude(q, onMissed: () {
      if (mounted) setState(() => _missed = true);
    });
  }

  Future<AskAnswer?> _advise(String q) async {
    final facts = adviceFacts(_business(), dues: Account.has('khata'));
    if (facts == null) {
      return const AskAnswer('Too little history for suggestions yet', detail: 'Suggestions need at least 10 invoices to go on.');
    }
    return adviseClaude(q, facts);
  }

  AskBusiness _business() => businessFrom(_records!, _products!, DateTime.now());

  @override
  Widget build(BuildContext context) {
    // On a small screen the menu's own bar already shows the title.
    final titleBar = MediaQuery.sizeOf(context).width >= 900;
    if (_records == null || _products == null) {
      return Scaffold(
        appBar: titleBar ? AppBar(title: const Text('Ask depotOS')) : null,
        body: const Center(
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            CircularProgressIndicator(),
            SizedBox(height: 14),
            Text('Getting your records…', style: TextStyle(color: AppColors.muted)),
          ]),
        ),
      );
    }
    return AskScreen(
      title: asksClaude ? 'Ask depotOS AI' : 'Ask depotOS',
      titleBar: titleBar,
      notice: _missed
          ? "Claude couldn't be reached. Your question was matched by its words instead."
          : _live
              ? null
              : 'Checking for newer records. Answers may be missing the latest ones.',
      // Without the khata there are no payments, so every invoice would look unpaid.
      topics: {...AskTopic.values}..removeAll([if (!Account.has('khata')) AskTopic.dues]),
      business: _business,
      understand: _understand,
      advise: getsAdvice ? _advise : null,
    );
  }
}
