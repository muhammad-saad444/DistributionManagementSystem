// Receivables → Opening balances: what each shop owed on the day receivables start here, typed in
// shop by shop or uploaded from Excel.
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';

import 'package:an_agency/features/audit/data/audit.dart';
import 'package:an_agency/core/ui/crm_ui.dart';
import 'package:an_agency/features/inventory/data/stock_upload_data.dart' show StockSheetError, readSheetCells;
import 'package:an_agency/core/export/excel_export.dart';
import 'package:an_agency/features/receivables/screens/add_shop_dialog.dart';
import 'package:an_agency/features/receivables/data/opening_data.dart';
import 'package:an_agency/features/receivables/screens/opening_parts.dart';
import 'package:an_agency/core/ui/app_theme.dart';

class OpeningBalancesScreen extends StatefulWidget {
  /// Reads the shops (tests give their own).
  final Future<OpeningData> Function() load;
  const OpeningBalancesScreen({super.key, this.load = loadOpeningShops});

  @override
  State<OpeningBalancesScreen> createState() => _OpeningBalancesScreenState();
}

class _OpeningBalancesScreenState extends State<OpeningBalancesScreen> {
  OpeningData? _data;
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
      if (mounted) setState(() => _data = s);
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
    final saved = await Navigator.of(context).push<bool>(MaterialPageRoute(builder: (_) => OpeningUploadScreen(data: _data!)));
    if (saved != true) return;
    _changed = true;
    await _load();
  }

  Future<void> _addShop() async {
    final saved = await showDialog<bool>(context: context, builder: (_) => AddShopDialog(data: _data!));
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
        body: _data == null
            ? Center(
                child: _error == null
                    ? CircularProgressIndicator(color: CrmTokens.navy)
                    : Column(mainAxisSize: MainAxisSize.min, children: [
                        Text("Couldn't load the shops", style: CrmTokens.body(color: CrmTokens.red)),
                        TextButton(onPressed: _load, child: const Text('Try again')),
                      ]),
              )
            : _body(_data!.shops),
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
                      Text(set.isEmpty ? 'No opening balances yet' : '${set.length} shop${set.length == 1 ? '' : 's'} · ${owesText(total)}',
                          style: CrmTokens.display(size: 17)),
                      const SizedBox(height: 4),
                      Text(
                        'What a shop owed on the day you start. Its receivable starts from that amount: older invoices and '
                        'payments are kept but not counted again, and new ones are added on top.',
                        style: CrmTokens.body(size: 12.5, color: CrmTokens.muted),
                      ),
                      const SizedBox(height: 12),
                      Wrap(spacing: 10, runSpacing: 8, children: [
                        ElevatedButton.icon(
                          style: ElevatedButton.styleFrom(backgroundColor: AppColors.navyFill, elevation: 0),
                          onPressed: _upload,
                          icon: const Icon(Icons.upload_file, color: Colors.white, size: 18),
                          label: Text('Upload Excel', style: CrmTokens.body(color: Colors.white, w: FontWeight.w600)),
                        ),
                        OutlinedButton.icon(
                          onPressed: _addShop,
                          icon: const Icon(Icons.add_business_outlined, size: 18),
                          label: const Text('Add shop'),
                        ),
                      ]),
                      const SizedBox(height: 8),
                      Text(
                          all.isEmpty
                              ? 'Starting fresh? Upload one Excel with your shops and what each one owes, and the app adds them for you.'
                              : 'Or tap a shop below to type its balance.',
                          style: CrmTokens.body(size: 12.5, color: CrmTokens.muted)),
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
                      child: Text(all.isEmpty ? 'No shops yet.' : 'No shops match.',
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
              Text([s.booker, if (s.area.isNotEmpty) s.area, 'owes ${owesText(s.now)} now'].join(' · '),
                  style: CrmTokens.body(size: 12, color: CrmTokens.muted)),
            ]),
          ),
          const SizedBox(width: 8),
          if (o == null)
            Text('Set', style: CrmTokens.body(color: CrmTokens.navy, w: FontWeight.w700))
          else
            Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
              Text(owesText(openingAmount(o)), style: CrmTokens.body(w: FontWeight.w700)),
              Text('on ${openingDay.format(o.date)}', style: CrmTokens.body(size: 11.5, color: CrmTokens.muted)),
            ]),
          Icon(Icons.chevron_right, size: 20, color: CrmTokens.muted),
        ]),
      ),
    );
  }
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

  double? get _value => typedAmount(_amount.text, advance: _advance);

  Future<void> _run(Future<void> Function() save, Iterable<DateTime> days) async {
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      if (!await openingDaysOpen(context, days)) {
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
            Text('${s.booker} · owes ${owesText(s.now)} in the app now', style: CrmTokens.body(color: CrmTokens.muted)),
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
            OpeningDayPicker(_date, _saving ? null : (d) => setState(() => _date = d)),
            const SizedBox(height: 12),
            TextField(controller: _note, decoration: crmInput('Note (optional)')),
            if (v != null) ...[
              const SizedBox(height: 12),
              Text('After saving, the shop owes ${owesText(s.owesWith(v, _date))}', style: CrmTokens.body(w: FontWeight.w700, color: CrmTokens.navy)),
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
  final OpeningData data;
  final (String, OpeningSheet)? sheet; // already read (tests)
  const OpeningUploadScreen({super.key, required this.data, this.sheet});

  @override
  State<OpeningUploadScreen> createState() => _OpeningUploadScreenState();
}

class _OpeningUploadScreenState extends State<OpeningUploadScreen> {
  late String _fileName = widget.sheet?.$1 ?? '';
  late OpeningSheet? _sheet = widget.sheet?.$2;
  late OpeningPlan? _plan = _read();
  DateTime _date = DateTime.now();
  bool _zeroMissing = false;
  bool _addNew = false; // add the sheet's shops that aren't in the app
  OpeningBooker? _forNoBooker; // who gets the new shops with no booker written
  final _addAnyway = <String>{}; // new shops that look like one in the app, ticked to be added
  bool _reading = false;
  bool _saving = false;

  OpeningPlan? _read() => _sheet == null
      ? null
      : planOpening(_sheet!, widget.data.shops,
          addNew: _addNew, bookers: widget.data.bookers, forNoBooker: _forNoBooker, areas: widget.data.areas);

  String _key(OpeningTarget t) => '${t.shop.uid} ${nameKey(t.shop.shop)}';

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
        _zeroMissing = false;
        _addNew = false;
        _forNoBooker = null;
        _addAnyway.clear();
        _plan = _read();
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

  /// The shops that will be added: one that looks like a shop in the app only when it was ticked.
  List<OpeningTarget> get _adding => [
        for (final t in _plan?.adding ?? const <OpeningTarget>[])
          if (!_plan!.lookLike.containsKey(t) || _addAnyway.contains(_key(t))) t,
      ];

  List<OpeningTarget> get _targets => [
        ...?_plan?.targets,
        ..._adding,
        if (_zeroMissing)
          for (final s in _plan?.missing ?? const <OpeningShop>[]) OpeningTarget(s, 0),
      ];

  Future<void> _save() async {
    final targets = _targets, added = _adding.length;
    final after = targets.fold<double>(0, (t, x) => t + x.shop.owesWith(x.amount, _date));
    final ok = await showDialog<bool>(
      context: context,
      builder: (d) => AlertDialog(
        title: Text(added > 0 ? 'Add $added new shop${added == 1 ? '' : 's'} and save?' : 'Save ${targets.length} opening balance${targets.length == 1 ? '' : 's'}?',
            style: CrmTokens.display(size: 17)),
        content: Text(
          'These shops will owe ${owesText(after)} in all, starting from ${openingDay.format(_date)}.\n\n'
          '${added > 0 ? 'The new shops will show in their bookers\' shop lists.' : ''}'
          '${added > 0 && added < targets.length ? '\n\n' : ''}'
          '${added < targets.length ? 'Older invoices and payments of the shops already in the app are kept, but no longer counted in what they owe.' : ''}'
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
      if (!await openingDaysOpen(context, openingDatesTouched(targets, _date))) {
        if (mounted) setState(() => _saving = false);
        return;
      }
      await saveOpenings(targets, _date, note: _fileName.isEmpty ? '' : 'From $_fileName');
      if (!mounted) return;
      crmSnack(
          context,
          added > 0
              ? '$added shop${added == 1 ? '' : 's'} added, ${targets.length} opening balance${targets.length == 1 ? '' : 's'} saved'
              : 'Opening balance saved for ${targets.length} shop${targets.length == 1 ? '' : 's'}');
      Navigator.pop(context, true);
    } catch (e) {
      debugPrint('Opening balances: saving failed: $e');
      if (!mounted) return;
      crmSnack(context, "Not all shops were saved. Check your connection and upload the same file again: nothing is counted twice.", error: true);
      Navigator.pop(context, true); // the shops are read again, so the ones already added aren't added twice
    }
  }

  @override
  Widget build(BuildContext context) {
    final plan = _plan, targets = _targets, adding = _adding;
    final lines = [...adding, ...?plan?.targets];
    final head = <Widget>[
      CrmCard(
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('Your receivables sheet', style: CrmTokens.display(size: 15)),
          const SizedBox(height: 4),
          Text(
            'An Excel (.xlsx) or CSV file with a Shop, a Booker and an Opening balance column. Not sure how to write it? Download the '
            'demo Excel: it has example shops to show the format. Replace them with your own and upload it here. '
            'Shops that aren\'t in the app yet can be added from the same file.',
            style: CrmTokens.body(size: 12.5, color: CrmTokens.muted),
          ),
          const SizedBox(height: 12),
          Wrap(spacing: 10, runSpacing: 8, crossAxisAlignment: WrapCrossAlignment.center, children: [
            OutlinedButton.icon(
              onPressed: () => exportToExcel(
                context,
                fileName: 'opening-balances-demo',
                title: 'Opening balances (demo)',
                subtitle: 'Example rows show the format. Replace them with your own shops',
                sheets: openingDemoSheets(),
              ),
              icon: const Icon(Icons.download_outlined, size: 18),
              label: const Text('Download demo Excel'),
            ),
            ElevatedButton.icon(
              style: ElevatedButton.styleFrom(backgroundColor: AppColors.navyFill, elevation: 0),
              onPressed: _reading || _saving ? null : _pick,
              icon: const Icon(Icons.upload_file, color: Colors.white, size: 18),
              label: Text(_reading ? 'Reading…' : _sheet == null ? 'Choose file' : 'Choose another file',
                  style: CrmTokens.body(color: Colors.white, w: FontWeight.w600)),
            ),
            if (_fileName.isNotEmpty) Text(_fileName, style: CrmTokens.body(size: 12.5, color: CrmTokens.muted)),
          ]),
          const SizedBox(height: 14),
          OpeningDayPicker(_date, _saving ? null : (d) => setState(() => _date = d)),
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
                  child: Text(_saving
                      ? 'Saving…'
                      : adding.isNotEmpty
                          ? 'Add ${adding.length} new shop${adding.length == 1 ? '' : 's'} and save'
                          : 'Save ${targets.length} opening balance${targets.length == 1 ? '' : 's'}'),
                ),
              ),
            ),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 900),
          child: ListView.builder(
            padding: const EdgeInsets.all(14),
            itemCount: 1 + lines.length,
            itemBuilder: (_, i) => i == 0 ? Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: head) : _line(plan!, lines[i - 1]),
          ),
        ),
      ),
    );
  }

  Widget _newShops(OpeningPlan plan) {
    final n = plan.unknown.length, bookers = widget.data.bookers, adding = _adding;
    return CrmCard(
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text('$n shop${n == 1 ? '' : 's'} not in the app yet', style: CrmTokens.display(size: 15)),
        if (bookers.isEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Text('To add them, first create your bookers\' logins in Settings → Users. Each shop needs a booker, who recovers from it.',
                style: CrmTokens.body(color: CrmTokens.red)),
          )
        else
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            value: _addNew,
            onChanged: _saving
                ? null
                : (v) => setState(() {
                      _addNew = v;
                      _plan = _read();
                    }),
            title: Text('Add them as new shops', style: CrmTokens.body(w: FontWeight.w600)),
            subtitle: Text('Each goes to its booker with its opening balance. Off: they are left out. Check the names first: a spelling mistake would add the same shop twice.',
                style: CrmTokens.body(size: 12, color: CrmTokens.muted)),
          ),
        if (_addNew && plan.noBooker > 0) ...[
          const SizedBox(height: 6),
          DropdownButtonFormField<OpeningBooker>(
            initialValue: _forNoBooker,
            isExpanded: true,
            decoration: crmInput('Booker for the ${plan.noBooker} with no booker written'),
            items: [for (final b in bookers) DropdownMenuItem(value: b, child: Text(b.name, overflow: TextOverflow.ellipsis))],
            onChanged: _saving
                ? null
                : (b) => setState(() {
                      _forNoBooker = b;
                      _plan = _read();
                    }),
          ),
          const SizedBox(height: 6),
        ],
        if (_addNew)
          Text('${adding.length} will be added. They owe ${owesText(adding.fold<double>(0, (t, x) => t + x.amount))} in all.', style: CrmTokens.body())
        else ...[
          for (final u in plan.unknown.take(30)) Text(u, style: CrmTokens.body(size: 12, color: CrmTokens.muted)),
          if (n > 30) Text('and ${n - 30} more', style: CrmTokens.body(size: 12, color: CrmTokens.muted)),
        ],
        for (final e in plan.lookLike.entries)
          CheckboxListTile(
            contentPadding: EdgeInsets.zero,
            controlAffinity: ListTileControlAffinity.leading,
            value: _addAnyway.contains(_key(e.key)),
            onChanged: _saving ? null : (v) => setState(() => v == true ? _addAnyway.add(_key(e.key)) : _addAnyway.remove(_key(e.key))),
            title: Text('${e.key.shop.shop} (${owesText(e.key.amount)})', style: CrmTokens.body(w: FontWeight.w600)),
            subtitle: Text('Looks like "${e.value}", which is already in the app. Tick only if it is a different shop; otherwise correct the name in the sheet.',
                style: CrmTokens.body(size: 12, color: CrmTokens.red)),
          ),
      ]),
    );
  }

  List<Widget> _summary(OpeningPlan plan) {
    final before = plan.targets.fold<double>(0, (t, x) => t + x.shop.now);
    final after = plan.targets.fold<double>(0, (t, x) => t + x.shop.owesWith(x.amount, _date));
    final n = plan.missing.length;
    final examples = _sheet?.examples ?? 0;
    return [
      if (examples > 0) ...[
        CrmCard(
          child: Text('$examples example row${examples == 1 ? '' : 's'} from the demo Excel skipped.'
              '${plan.targets.isEmpty && plan.unknown.isEmpty && plan.problems.isEmpty ? ' Write your own shops in the file, then upload it again.' : ''}', style: CrmTokens.body(color: CrmTokens.muted)),
        ),
        const SizedBox(height: 10),
      ],
      if (plan.unknown.isNotEmpty) ...[_newShops(plan), const SizedBox(height: 10)],
      if (plan.targets.isNotEmpty || plan.blank > 0 || n > 0) CrmCard(
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(plan.targets.isEmpty ? 'Shops already in the app' : '${plan.targets.length} shop${plan.targets.length == 1 ? '' : 's'} already in the app',
              style: CrmTokens.display(size: 15)),
          const SizedBox(height: 4),
          if (plan.targets.isNotEmpty) Text('They owe ${owesText(before)} in the app now, and ${owesText(after)} after saving.', style: CrmTokens.body()),
          if (plan.blank > 0)
            Text('${plan.blank} left empty in the sheet: no change.', style: CrmTokens.body(size: 12, color: CrmTokens.muted)),
          if (n > 0)
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              value: _zeroMissing,
              onChanged: _saving ? null : (v) => setState(() => _zeroMissing = v),
              title: Text('Start the other $n shop${n == 1 ? '' : 's'} from 0', style: CrmTokens.body(w: FontWeight.w600)),
              subtitle: Text(
                'They aren\'t in the sheet and owe ${owesText(plan.missing.fold<double>(0, (t, s) => t + s.now))} now. '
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
              if (s.adding != null) Text('New shop', style: CrmTokens.body(size: 12, color: CrmTokens.green, w: FontWeight.w600)),
              if ((after - t.amount).abs() >= 0.5)
                Text('${owesText(t.amount)} from the sheet, ${after > t.amount ? 'plus' : 'less'} Rs ${openingMoney.format((after - t.amount).abs())} since then',
                    style: CrmTokens.body(size: 12, color: CrmTokens.muted)),
              for (final o in also)
                Text('Also owes ${owesText(o.now)} with ${o.booker}: not changed', style: CrmTokens.body(size: 12, color: CrmTokens.red)),
            ]),
          ),
          const SizedBox(width: 8),
          Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
            Text(owesText(after), style: CrmTokens.body(w: FontWeight.w700)),
            if (s.adding == null) Text('now ${owesText(s.now)}', style: CrmTokens.body(size: 11.5, color: CrmTokens.muted)),
          ]),
        ]),
      ),
    );
  }
}
