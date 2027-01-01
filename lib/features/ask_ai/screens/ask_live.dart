// "Ask depotOS" in the office's menu, on the company's own records: the same ones the dashboard
// counts, kept in sync while the page is open. Read-only. For every company: the question goes
// to Claude (ask_claude.dart), but not when it names a shop, area, booker or product. The records stay
// in the app, except that suggestions are asked for with figures under codes (ask_advice.dart).
import 'dart:async';

import 'package:flutter/material.dart';

import 'package:an_agency/features/dashboard/data/dashboard_data.dart';
import 'package:an_agency/core/account/account.dart';
import 'package:an_agency/core/ui/app_theme.dart';
import 'package:an_agency/features/ask_ai/data/ask_advice.dart';
import 'package:an_agency/features/ask_ai/data/ask_claude.dart';
import 'package:an_agency/features/ask_ai/data/ask_data.dart';
import 'package:an_agency/features/ask_ai/screens/ask_screen.dart';
import 'package:an_agency/features/ask_ai/data/ask_words.dart';
import 'package:an_agency/core/providers/shared_lists.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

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
  ProviderSubscription<AsyncValue<SharedList>>? _productsSub;
  BusinessRecords? _records;
  List<String>? _products;
  bool _live = false;
  bool _missed = false; // Claude didn't answer the last question

  @override
  void initState() {
    super.initState();
    readyClaude();
    _subs.add(watchBusiness().listen((r) {
      if (!mounted) return;
      setState(() {
        _records = r.$1;
        _live = r.$2;
      });
    }));
    _productsSub = appState.listen<AsyncValue<SharedList>>(productsList, fireImmediately: true, (_, v) {
      if (!mounted) return;
      final docs = v.valueOrNull?.docs;
      if (docs != null) {
        setState(() => _products = productsOnSale(docs.map((d) => d.data())));
      } else if (v.hasError) {
        setState(() => _products = const []); // only the unsold ones are missed
      }
    });
  }

  @override
  void dispose() {
    for (final s in _subs) {
      s.cancel();
    }
    _productsSub?.close();
    super.dispose();
  }

  Future<AskQuery?> _understand(String q) async {
    if (_missed) setState(() => _missed = false);
    if (namesOne(q, _business())) return null;
    final words = understandWords(q);
    if (words?.topic == AskTopic.advice) return words;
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
        appBar: titleBar ? AppBar(title: const Text('Ask depotOS AI')) : null,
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
      advise: _advise,
    );
  }
}
