// "Ask depotOS AI": type a question, get the figures. It only reads; nothing can be changed from here.
import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';

import 'package:an_agency/core/ui/app_theme.dart';
import 'package:an_agency/features/ask_ai/data/ask_data.dart';
import 'package:an_agency/features/ask_ai/data/ask_words.dart';

class AskScreen extends StatefulWidget {
  final AskBusiness Function() business; // read when a question is asked, so answers use the latest records
  final Understand understand;
  final Advise? advise; // null: no suggestions for this company
  final String? notice; // shown under the title, e.g. that the data is made up
  final String title;
  final bool titleBar; // false where the page already has a title
  final Set<AskTopic> topics; // what this company may ask about
  const AskScreen({
    super.key,
    required this.business,
    required this.understand,
    this.advise,
    this.notice,
    this.title = 'Ask depotOS AI',
    this.titleBar = true,
    this.topics = const {...AskTopic.values},
  });

  @override
  State<AskScreen> createState() => _AskScreenState();
}

class _Turn {
  final String question;
  AskAnswer? answer; // null while waiting
  bool advising = false; // suggestions take longer than a report
  _Turn(this.question);
}

class _AskScreenState extends State<AskScreen> {
  AskAnswer get _notYet => AskAnswer(
    "I can't answer that yet",
    detail: 'I can answer for the whole company, not one shop, area, product or booker: sales, '
        '${widget.topics.contains(AskTopic.dues) ? 'shops that owe money, ' : ''}shops that stopped ordering, products and bookers. '
        'Ask about today, yesterday, this or last week, or this or last month.'
        '${widget.advise == null ? '' : ' I can also suggest how to grow the business.'}',
    next: _examples,
  );
  static const _failed = AskAnswer("Couldn't get an answer", detail: 'Check your internet connection, then ask again.');

  /// [questions] this company has the records for.
  List<String> _allowed(List<String> questions) => [
        for (final q in questions)
          if (widget.topics.contains(AskTopic.dues) || !q.contains('owe')) q,
      ];
  List<String> get _examples => [if (widget.advise != null) askForAdvice, ..._allowed(askExamples)];

  final _text = TextEditingController();
  final _focus = FocusNode();
  final _turns = <_Turn>[];
  final _latest = GlobalKey();
  bool _busy = false;

  @override
  void dispose() {
    _text.dispose();
    _focus.dispose();
    super.dispose();
  }

  /// [ours]: one of the page's own suggestions, whose report is known without asking anyone.
  Future<void> _ask(String question, {bool ours = false}) async {
    final q = question.trim();
    if (q.isEmpty || _busy) return;
    final turn = _Turn(q);
    setState(() {
      _busy = true;
      _turns.add(turn);
      _text.clear();
    });
    _showLatest();
    AskAnswer result;
    try {
      final query = ours ? understandWords(q) : await widget.understand(q);
      if (query?.topic == AskTopic.advice && widget.advise != null && mounted) setState(() => turn.advising = true);
      result = query?.topic == AskTopic.advice
          ? await widget.advise?.call(q) ?? _notYet
          : query == null || !widget.topics.contains(query.topic) ? _notYet : answer(query, widget.business());
    } catch (e) {
      debugPrint('Ask: $e');
      result = _failed;
    }
    if (!mounted) return;
    setState(() {
      turn.answer = result;
      _busy = false;
    });
    _showLatest();
  }

  /// Brings the newest question to the top, so its answer is read from the start.
  void _showLatest() => WidgetsBinding.instance.addPostFrameCallback((_) {
        final c = _latest.currentContext;
        if (c != null) Scrollable.ensureVisible(c, duration: const Duration(milliseconds: 250), curve: Curves.easeOut);
      });

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: widget.titleBar ? AppBar(title: Text(widget.title)) : null,
      body: SafeArea(
        child: Column(children: [
          if (widget.notice != null)
            Container(
              width: double.infinity,
              color: AppColors.amberBg,
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 9),
              child: Text(widget.notice!, textAlign: TextAlign.center, style: const TextStyle(color: AppColors.amberDark, fontSize: 13)),
            ),
          Expanded(
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(16, 20, 16, 20),
              child: _centred(_turns.isEmpty
                  ? _welcome()
                  : Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                      for (final t in _turns) _turn(t, latest: t == _turns.last),
                    ])),
            ),
          ),
          _askBar(),
        ]),
      ),
    );
  }

  Widget _centred(Widget child) => Center(child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 720), child: child));

  Widget _welcome() => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        const SizedBox(height: 12),
        Text('What do you want to know?', style: GoogleFonts.inter(fontSize: 22, fontWeight: FontWeight.w700)),
        const SizedBox(height: 6),
        const Text('Ask in English or Roman Urdu.', style: TextStyle(color: AppColors.muted, fontSize: 14)),
        if (widget.advise != null)
          const Padding(
            padding: EdgeInsets.only(top: 4),
            child: Text('Questions are read by Claude, an AI. For suggestions it also gets your sales figures, with codes in place of names.',
                style: TextStyle(color: AppColors.muted, fontSize: 13, height: 1.4)),
          ),
        const SizedBox(height: 18),
        _questions(_examples),
      ]);

  Widget _questions(List<String> list) => Wrap(spacing: 8, runSpacing: 8, children: [
        for (final q in list) ActionChip(label: Text(q), onPressed: _busy ? null : () => _ask(q, ours: true)),
      ]);

  Widget _turn(_Turn t, {required bool latest}) => Padding(
        key: latest ? _latest : null,
        padding: const EdgeInsets.only(bottom: 24),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Align(
            alignment: Alignment.centerRight,
            child: Container(
              margin: const EdgeInsets.only(left: 48, bottom: 10),
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
              decoration: BoxDecoration(color: AppColors.navy, borderRadius: BorderRadius.circular(AppRadius.sheet)),
              child: Text(t.question, style: const TextStyle(color: Colors.white, fontSize: 14)),
            ),
          ),
          if (t.answer == null)
            Padding(
              padding: const EdgeInsets.all(8),
              child: Row(children: [
                const SizedBox.square(dimension: 20, child: CircularProgressIndicator(strokeWidth: 2)),
                if (t.advising)
                  const Expanded(
                    child: Padding(
                      padding: EdgeInsets.only(left: 12),
                      child: Text('Studying your sales history. This takes a few seconds…', style: TextStyle(color: AppColors.muted, fontSize: 14)),
                    ),
                  ),
              ]),
            )
          else ...[
            _card(t.answer!),
            if (latest && t.answer!.next.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 10), child: _questions(_allowed(t.answer!.next))),
          ],
        ]),
      );

  Widget _card(AskAnswer a) => Container(
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
            color: AppColors.surface, border: Border.all(color: AppColors.border), borderRadius: BorderRadius.circular(AppRadius.card)),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          SelectableText(a.headline, style: GoogleFonts.inter(fontSize: 18, fontWeight: FontWeight.w700, height: 1.3)),
          if (a.detail.isNotEmpty)
            Padding(padding: const EdgeInsets.only(top: 6), child: SelectableText(a.detail, style: const TextStyle(fontSize: 14, height: 1.45))),
          if (a.rows.isNotEmpty) const SizedBox(height: 10),
          for (final (n, p) in a.points.indexed) _point(n + 1, p),
          for (final r in a.rows) _row(r),
          if (a.basis.isNotEmpty)
            Padding(padding: const EdgeInsets.only(top: 12), child: Text(a.basis, style: const TextStyle(fontSize: 12, color: AppColors.muted))),
        ]),
      );

  Widget _point(int n, AskPoint p) => Padding(
        padding: const EdgeInsets.only(top: 16),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          SelectableText('$n. ${p.title}', style: GoogleFonts.inter(fontSize: 15, fontWeight: FontWeight.w600, height: 1.35)),
          Padding(padding: const EdgeInsets.only(top: 4), child: SelectableText(p.why, style: const TextStyle(fontSize: 14, height: 1.45, color: AppColors.muted))),
          Container(
            width: double.infinity,
            margin: const EdgeInsets.only(top: 8),
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
            decoration: BoxDecoration(color: AppColors.brandSoft, borderRadius: BorderRadius.circular(AppRadius.card)),
            child: SelectableText(p.action, style: const TextStyle(fontSize: 14, height: 1.45)),
          ),
        ]),
      );

  Widget _row(AskRow r) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 7),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Expanded(child: Text(r.title, style: GoogleFonts.inter(fontSize: 14, fontWeight: FontWeight.w500))),
            const SizedBox(width: 12),
            Text(r.value, style: GoogleFonts.inter(fontSize: 14, fontWeight: FontWeight.w600)),
          ]),
          if (r.sub.isNotEmpty)
            Padding(padding: const EdgeInsets.only(top: 2), child: Text(r.sub, style: const TextStyle(fontSize: 12.5, color: AppColors.muted))),
          if (r.share > 0)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: LinearProgressIndicator(
                  value: r.share, minHeight: 5, color: AppColors.navyMid, backgroundColor: AppColors.brandSoft, borderRadius: BorderRadius.circular(3)),
            ),
        ]),
      );

  Widget _askBar() => Container(
        decoration: const BoxDecoration(color: AppColors.surface, border: Border(top: BorderSide(color: AppColors.border))),
        padding: const EdgeInsets.fromLTRB(16, 10, 16, 10),
        child: _centred(Row(children: [
          Expanded(
            child: TextField(
              controller: _text,
              focusNode: _focus,
              maxLength: 300,
              textInputAction: TextInputAction.send,
              decoration: const InputDecoration(hintText: 'Ask about sales, shops, products or bookers', counterText: ''),
              onSubmitted: (v) {
                _ask(v);
                _focus.requestFocus();
              },
            ),
          ),
          const SizedBox(width: 8),
          IconButton.filled(tooltip: 'Ask', onPressed: _busy ? null : () => _ask(_text.text), icon: const Icon(Icons.arrow_upward)),
        ])),
      );
}
