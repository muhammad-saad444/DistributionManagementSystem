// Receivables → Opening balances: what each shop owed on the day receivables start here, typed in
// shop by shop or uploaded from Excel.
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../audit/audit.dart';
import '../crm/crm_ui.dart';
import '../inventory/stock_upload_data.dart' show StockSheetError, readSheetCells;
import '../ui/excel_export.dart';
import 'opening_data.dart';

final _money = NumberFormat('#,##0');
final _day = DateFormat('d MMM yyyy');

/// "Rs 1,200", or "Rs 300 in advance" when the shop's money is with us.
String _owes(double v) => v <= -0.5 ? 'Rs ${_money.format(-v)} in advance' : 'Rs ${_money.format(v.abs() < 0.5 ? 0 : v)}';

class OpeningBalancesScreen extends StatefulWidget {
  /// Reads the shops (tests give their own).
  final Future<List<OpeningShop>> Function() load;
  const OpeningBalancesScreen({super.key, this.load = loadOpeningShops});

  @override
  State<OpeningBalancesScreen> createState() => _OpeningBalancesScreenState();
}

class _OpeningBalancesScreenState extends State<OpeningBalancesScreen> {
  List<OpeningShop>? _shops;
  Object? _error;
  String _search = '';
  bool _onlySet = false;
  bool _changed = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => _error = null);
    try {
      final s = await widget.load();
      if (mounted) setState(() => _shops = s);
    } catch (e) {
      debugPrint('Opening balances: $e');
      if (mounted) setState(() => _error = e);
    }
  }

  Future<void> _edit(OpeningShop s) async {
    final saved = await showDialog<bool>(context: context, builder: (_) => OpeningDialog(shop: s));
    if (saved != true) return;
    _changed = true;
    await _load();
  }

  Future<void> _upload() async {
    final saved = await Navigator.of(context).push<bool>(MaterialPageRoute(builder: (_) => OpeningUploadScreen(shops: _shops!)));
    if (saved != true) return;
    _changed = true;
    await _load();
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (done, _) {
        if (!done) Navigator.of(context).pop(_changed); // tells Receivables to read again
      },
      child: Scaffold(
        backgroundColor: CrmTokens.bg,
        appBar: AppBar(title: const Text('Opening balances')),
        body: _shops == null
            ? Center(
                child: _error == null
                    ? const CircularProgressIndicator(color: CrmTokens.navy)
                    : Column(mainAxisSize: MainAxisSize.min, children: [
                        Text("Couldn't load the shops", style: CrmTokens.body(color: CrmTokens.red)),
                        TextButton(onPressed: _load, child: const Text('Try again')),
                      ]),
              )
            : _body(_shops!),
      ),
    );
  }

  Widget _body(List<OpeningShop> all) {
    final set = [for (final s in all) if (s.opening != null) s];
    final q = nameKey(_search);
    final rows = [
      for (final s in _onlySet ? set : all)
        if (q.isEmpty || nameKey('${s.shop} ${s.booker} ${s.area}').contains(q)) s,
    ];
    final total = set.fold<double>(0, (t, s) => t + openingAmount(s.opening!));
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 900),
        child: ListView.builder(
          padding: const EdgeInsets.all(14),
          itemCount: rows.length + 1,
          itemBuilder: (_, i) => i > 0
              ? _row(rows[i - 1])
              : Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                  CrmCard(
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text(set.isEmpty ? 'No opening balances yet' : '${set.length} shop${set.length == 1 ? '' : 's'} · ${_owes(total)}',
                          style: CrmTokens.display(size: 17)),
                      const SizedBox(height: 4),
                      Text(
                        'What a shop owed on the day you start. Its receivable starts from that amount: older invoices and '
                        'payments are kept but not counted again, and new ones are added on top.',
                        style: CrmTokens.body(size: 12.5, color: CrmTokens.muted),
                      ),
                      const SizedBox(height: 12),
                      ElevatedButton.icon(
                        style: ElevatedButton.styleFrom(backgroundColor: CrmTokens.navy, elevation: 0),
                        onPressed: all.isEmpty ? null : _upload,
                        icon: const Icon(Icons.upload_file, color: Colors.white, size: 18),
                        label: Text('Upload Excel', style: CrmTokens.body(color: Colors.white, w: FontWeight.w600)),
                      ),
                      const SizedBox(height: 8),
                      Text('Or tap a shop below to type its balance.', style: CrmTokens.body(size: 12.5, color: CrmTokens.muted)),
                    ]),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    onChanged: (v) => setState(() => _search = v),
                    decoration: crmInput('Search shop, booker or area', icon: Icons.search),
                  ),
                  const SizedBox(height: 10),
                  Wrap(spacing: 8, children: [
                    for (final (only, label) in [(false, 'All shops (${all.length})'), (true, 'With opening balance (${set.length})')])
                      ChoiceChip(label: Text(label), selected: _onlySet == only, showCheckmark: false, onSelected: (_) => setState(() => _onlySet = only)),
                  ]),
                  const SizedBox(height: 10),
                  if (rows.isEmpty)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 30),
                      child: Text(all.isEmpty ? 'Add your shops first.' : 'No shops match.',
                          textAlign: TextAlign.center, style: CrmTokens.body(color: CrmTokens.muted)),
                    ),
                ]),
        ),
      ),
    );
  }

  Widget _row(OpeningShop s) {
    final o = s.opening;
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: CrmCard(
        onTap: () => _edit(s),
        child: Row(children: [
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(s.shop, style: CrmTokens.body(w: FontWeight.w600)),
              Text([s.booker, if (s.area.isNotEmpty) s.area, 'owes ${_owes(s.now)} now'].join(' · '),
                  style: CrmTokens.body(size: 12, color: CrmTokens.muted)),
            ]),
          ),
          const SizedBox(width: 8),
          if (o == null)
            Text('Set', style: CrmTokens.body(color: CrmTokens.navy, w: FontWeight.w700))
          else
            Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
              Text(_owes(openingAmount(o)), style: CrmTokens.body(w: FontWeight.w700)),
              Text('on ${_day.format(o.date)}', style: CrmTokens.body(size: 11.5, color: CrmTokens.muted)),
            ]),
          const Icon(Icons.chevron_right, size: 20, color: CrmTokens.muted),
        ]),
      ),
    );
  }
}

/// The day the balances are for, with what that means.
class _DayPicker extends StatelessWidget {
  final DateTime day;
  final ValueChanged<DateTime>? onChanged;
  const _DayPicker(this.day, this.onChanged);

  @override
  Widget build(BuildContext context) => Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        OutlinedButton.icon(
          icon: const Icon(Icons.calendar_today_outlined, size: 16),
          label: Text('Start from ${_day.format(day)}'),
          onPressed: onChanged == null
              ? null
              : () async {
                  final d = await showDatePicker(context: context, initialDate: day, firstDate: DateTime(2015), lastDate: DateTime.now());
                  if (d != null) onChanged!(d);
                },
        ),
        const SizedBox(height: 4),
        Text(
          'What was owed that morning. Invoices and payments dated ${_day.format(day)} or later are counted on top.',
          style: CrmTokens.body(size: 12, color: CrmTokens.muted),
        ),
      ]);
}

/// True if none of the days a save touches is in the closed books; otherwise says so.
Future<bool> _allOpen(BuildContext context, Iterable<DateTime> days) async {
  for (final d in days) {
    if (!context.mounted || !await ensureOpenPeriod(context, d)) return false;
  }
  return true;
}

/// One shop's opening balance: add, change or remove. Pops true when something was saved.
class OpeningDialog extends StatefulWidget {
  final OpeningShop shop;
  const OpeningDialog({super.key, required this.shop});

  @override
  State<OpeningDialog> createState() => _OpeningDialogState();
}

class _OpeningDialogState extends State<OpeningDialog> {
  late final _amount = TextEditingController();
  late final _note = TextEditingController(text: widget.shop.opening?.note ?? '');
  late DateTime _date = widget.shop.opening?.date ?? DateTime.now();
  bool _advance = false;
  bool _saving = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    final o = widget.shop.opening;
    if (o == null) return;
    final a = openingAmount(o);
    _advance = a < 0;
    _amount.text = auditValue(a.abs());
  }

  @override
  void dispose() {
    _amount.dispose();
    _note.dispose();
    super.dispose();
  }

  double? get _value {
    final v = double.tryParse(_amount.text.replaceAll(',', '').trim());
    return v == null || !v.isFinite || v < 0 ? null : (_advance ? -v : v);
  }

  Future<void> _run(Future<void> Function() save, Iterable<DateTime> days) async {
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      if (!await _allOpen(context, days)) {
        if (mounted) setState(() => _saving = false);
        return;
      }
      await save();
      if (mounted) Navigator.pop(context, true);
    } catch (e) {
      debugPrint('Opening balance: $e');
      if (mounted) {
        setState(() {
          _saving = false;
          _error = "Couldn't save. Check your connection and try again.";
        });
      }
    }
  }

  void _save() {
    final v = _value;
    if (v == null) {
      setState(() => _error = 'Enter the amount (0 if the shop owed nothing).');
      return;
    }
    final t = [OpeningTarget(widget.shop, v)];
    _run(() => saveOpenings(t, _date, note: _note.text), openingDatesTouched(t, _date));
  }

  @override
  Widget build(BuildContext context) {
    final s = widget.shop, v = _value;
    return AlertDialog(
      title: Text(s.shop, style: CrmTokens.display(size: 17)),
      content: SizedBox(
        width: 420,
        child: SingleChildScrollView(
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('${s.booker} · owes ${_owes(s.now)} in the app now', style: CrmTokens.body(color: CrmTokens.muted)),
            const SizedBox(height: 14),
            TextField(
              controller: _amount,
              autofocus: true,
              keyboardType: const TextInputType.numberWithOptions(decimal: true),
              decoration: crmInput('Opening balance (Rs)', icon: Icons.flag_outlined),
              onChanged: (_) => setState(() => _error = null),
            ),
            CheckboxListTile(
              contentPadding: EdgeInsets.zero,
              controlAffinity: ListTileControlAffinity.leading,
              value: _advance,
              onChanged: (x) => setState(() => _advance = x ?? false),
              title: Text('The shop had paid in advance', style: CrmTokens.body()),
            ),
            _DayPicker(_date, _saving ? null : (d) => setState(() => _date = d)),
            const SizedBox(height: 12),
            TextField(controller: _note, decoration: crmInput('Note (optional)')),
            if (v != null) ...[
              const SizedBox(height: 12),
              Text('After saving, the shop owes ${_owes(s.owesWith(v, _date))}', style: CrmTokens.body(w: FontWeight.w700, color: CrmTokens.navy)),
            ],
            if (_error != null) ...[const SizedBox(height: 10), Text(_error!, style: CrmTokens.body(color: CrmTokens.red))],
          ]),
        ),
      ),
      actions: [
        if (s.opening != null)
          TextButton(
            onPressed: _saving ? null : () => _run(() => removeOpening(s), s.openingDates),
            child: Text('Remove', style: CrmTokens.body(color: CrmTokens.red, w: FontWeight.w600)),
          ),
        TextButton(onPressed: _saving ? null : () => Navigator.pop(context), child: const Text('Cancel')),
        FilledButton(onPressed: _saving ? null : _save, child: Text(_saving ? 'Saving…' : 'Save')),
      ],
    );
  }
}

/// Upload opening balances: pick the sheet, see what each shop will owe, then save.
class OpeningUploadScreen extends StatefulWidget {
  final List<OpeningShop> shops;
  final (String, OpeningSheet)? sheet; // already read (tests)
  const OpeningUploadScreen({super.key, required this.shops, this.sheet});

  @override
  State<OpeningUploadScreen> createState() => _OpeningUploadScreenState();
}

class _OpeningUploadScreenState extends State<OpeningUploadScreen> {
  late String _fileName = widget.sheet?.$1 ?? '';
  late OpeningSheet? _sheet = widget.sheet?.$2;
  late OpeningPlan? _plan = _sheet == null ? null : planOpening(_sheet!, widget.shops);
  DateTime _date = DateTime.now();
  bool _zeroMissing = false;
  bool _reading = false;
  bool _saving = false;

  Future<void> _pick() async {
    final f = await FilePicker.pickFile(type: FileType.custom, allowedExtensions: const ['xlsx', 'csv']);
    if (f == null) return;
    setState(() => _reading = true);
    try {
      final sheet = parseOpeningSheet(readSheetCells(await f.readAsBytes(), f.name));
      if (!mounted) return;
      setState(() {
        _fileName = f.name;
        _sheet = sheet;
        _plan = planOpening(sheet, widget.shops);
        _zeroMissing = false;
      });
    } on StockSheetError catch (e) {
      if (mounted) crmSnack(context, e.message, error: true);
    } catch (e) {
      debugPrint('Opening balances: reading failed: $e');
      if (mounted) crmSnack(context, "Couldn't read this file. Save it from Excel as .xlsx and try again.", error: true);
    } finally {
      if (mounted) setState(() => _reading = false);
    }
  }

  List<OpeningTarget> get _targets => [
        ...?_plan?.targets,
        if (_zeroMissing)
          for (final s in _plan?.missing ?? const <OpeningShop>[]) OpeningTarget(s, 0),
      ];

  Future<void> _save() async {
    final targets = _targets;
    final after = targets.fold<double>(0, (t, x) => t + x.shop.owesWith(x.amount, _date));
    final ok = await showDialog<bool>(
      context: context,
      builder: (d) => AlertDialog(
        title: Text('Save ${targets.length} opening balance${targets.length == 1 ? '' : 's'}?', style: CrmTokens.display(size: 17)),
        content: Text(
          'These shops will owe ${_owes(after)} in all, starting from ${_day.format(_date)}.\n\n'
          'Their older invoices and payments are kept, but no longer counted in what they owe.'
          '${_zeroMissing ? '\n\nThe ${_plan!.missing.length} shops not in the sheet start from 0.' : ''}',
          style: CrmTokens.body(color: CrmTokens.muted),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(d, false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(d, true), child: const Text('Save')),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    setState(() => _saving = true);
    try {
      if (!await _allOpen(context, openingDatesTouched(targets, _date))) {
        if (mounted) setState(() => _saving = false);
        return;
      }
      await saveOpenings(targets, _date, note: _fileName.isEmpty ? '' : 'From $_fileName');
      if (!mounted) return;
      crmSnack(context, 'Opening balance saved for ${targets.length} shop${targets.length == 1 ? '' : 's'}');
      Navigator.pop(context, true);
    } catch (e) {
      debugPrint('Opening balances: saving failed: $e');
      if (!mounted) return;
      setState(() => _saving = false);
      crmSnack(context, "Not all shops were saved. Check your connection, go back and upload the same file again: nothing is counted twice.",
          error: true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final plan = _plan, targets = _targets;
    final head = <Widget>[
      CrmCard(
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('Your receivables sheet', style: CrmTokens.display(size: 15)),
          const SizedBox(height: 4),
          Text(
            'An Excel (.xlsx) or CSV file with a Shop column and an Opening balance (or Balance) column. Booker and Area are used '
            'when they are there. Easiest: download the template, which lists your shops, and fill in the last column. '
            'Shops left empty stay as they are; write 0 for a shop that owes nothing.',
            style: CrmTokens.body(size: 12.5, color: CrmTokens.muted),
          ),
          const SizedBox(height: 12),
          Wrap(spacing: 10, runSpacing: 8, crossAxisAlignment: WrapCrossAlignment.center, children: [
            OutlinedButton.icon(
              onPressed: () => exportToExcel(
                context,
                fileName: exportFileName('opening-balances'),
                title: 'Opening balances',
                subtitle: 'Fill in the last column and upload it back',
                sheets: [openingTemplateSheet(widget.shops)],
              ),
              icon: const Icon(Icons.download_outlined, size: 18),
              label: const Text('Download template'),
            ),
            ElevatedButton.icon(
              style: ElevatedButton.styleFrom(backgroundColor: CrmTokens.navy, elevation: 0),
              onPressed: _reading || _saving ? null : _pick,
              icon: const Icon(Icons.upload_file, color: Colors.white, size: 18),
              label: Text(_reading ? 'Reading…' : _sheet == null ? 'Choose file' : 'Choose another file',
                  style: CrmTokens.body(color: Colors.white, w: FontWeight.w600)),
            ),
            if (_fileName.isNotEmpty) Text(_fileName, style: CrmTokens.body(size: 12.5, color: CrmTokens.muted)),
          ]),
          const SizedBox(height: 14),
          _DayPicker(_date, _saving ? null : (d) => setState(() => _date = d)),
        ]),
      ),
      const SizedBox(height: 10),
      if (plan != null) ..._summary(plan),
    ];
    return Scaffold(
      backgroundColor: CrmTokens.bg,
      appBar: AppBar(title: const Text('Upload opening balances')),
      bottomNavigationBar: plan == null
          ? null
          : SafeArea(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(14, 8, 14, 12),
                child: FilledButton(
                  style: FilledButton.styleFrom(padding: const EdgeInsets.symmetric(vertical: 14)),
                  onPressed: _saving || targets.isEmpty ? null : _save,
                  child: Text(_saving ? 'Saving…' : 'Save ${targets.length} opening balance${targets.length == 1 ? '' : 's'}'),
                ),
              ),
            ),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 900),
          child: ListView.builder(
            padding: const EdgeInsets.all(14),
            itemCount: 1 + (plan?.targets.length ?? 0),
            itemBuilder: (_, i) => i == 0 ? Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: head) : _line(plan!, plan.targets[i - 1]),
          ),
        ),
      ),
    );
  }

  List<Widget> _summary(OpeningPlan plan) {
    final before = plan.targets.fold<double>(0, (t, x) => t + x.shop.now);
    final after = plan.targets.fold<double>(0, (t, x) => t + x.shop.owesWith(x.amount, _date));
    final n = plan.missing.length;
    return [
      CrmCard(
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('${plan.targets.length} shop${plan.targets.length == 1 ? '' : 's'} matched', style: CrmTokens.display(size: 15)),
          const SizedBox(height: 4),
          Text('They owe ${_owes(before)} in the app now, and ${_owes(after)} after saving.', style: CrmTokens.body()),
          if ((_sheet?.blank ?? 0) > 0)
            Text('${_sheet!.blank} left empty in the sheet: no change.', style: CrmTokens.body(size: 12, color: CrmTokens.muted)),
          if (n > 0)
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              value: _zeroMissing,
              onChanged: _saving ? null : (v) => setState(() => _zeroMissing = v),
              title: Text('Start the other $n shop${n == 1 ? '' : 's'} from 0', style: CrmTokens.body(w: FontWeight.w600)),
              subtitle: Text(
                'They aren\'t in the sheet and owe ${_owes(plan.missing.fold<double>(0, (t, s) => t + s.now))} now. '
                'Turn on only if the sheet lists everyone who owes you. Off: they stay as they are.',
                style: CrmTokens.body(size: 12, color: CrmTokens.muted),
              ),
            ),
        ]),
      ),
      if (plan.problems.isNotEmpty) ...[
        const SizedBox(height: 10),
        CrmCard(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('${plan.problems.length} row${plan.problems.length == 1 ? '' : 's'} left out',
                style: CrmTokens.body(w: FontWeight.w700, color: CrmTokens.red)),
            const SizedBox(height: 4),
            for (final p in plan.problems.take(50)) Text(p, style: CrmTokens.body(size: 12, color: CrmTokens.muted)),
            if (plan.problems.length > 50) Text('and ${plan.problems.length - 50} more', style: CrmTokens.body(size: 12, color: CrmTokens.muted)),
          ]),
        ),
      ],
      const SizedBox(height: 10),
    ];
  }

  Widget _line(OpeningPlan plan, OpeningTarget t) {
    final s = t.shop, after = s.owesWith(t.amount, _date), also = _zeroMissing ? const <OpeningShop>[] : plan.alsoWith(s);
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: CrmCard(
        child: Row(children: [
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(s.shop, style: CrmTokens.body(w: FontWeight.w600)),
              Text([s.booker, if (s.area.isNotEmpty) s.area, if (t.rows > 1) '${t.rows} rows added together'].join(' · '),
                  style: CrmTokens.body(size: 12, color: CrmTokens.muted)),
              if ((after - t.amount).abs() >= 0.5)
                Text('${_owes(t.amount)} from the sheet, ${after > t.amount ? 'plus' : 'less'} Rs ${_money.format((after - t.amount).abs())} since then',
                    style: CrmTokens.body(size: 12, color: CrmTokens.muted)),
              for (final o in also)
                Text('Also owes ${_owes(o.now)} with ${o.booker}: not changed', style: CrmTokens.body(size: 12, color: CrmTokens.red)),
            ]),
          ),
          const SizedBox(width: 8),
          Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
            Text(_owes(after), style: CrmTokens.body(w: FontWeight.w700)),
            Text('now ${_owes(s.now)}', style: CrmTokens.body(size: 11.5, color: CrmTokens.muted)),
          ]),
        ]),
      ),
    );
  }
}
