// Pay a supplier (with proof), see a payment and its proof, and clear or bounce a cheque.
import 'package:flutter/material.dart';
import 'package:printing/printing.dart';

import 'package:an_agency/core/ui/crm_ui.dart';
import 'package:an_agency/core/ui/app_theme.dart';
import 'package:an_agency/features/inventory/data/inventory_data.dart';
import 'package:an_agency/features/purchasing/data/supplier_payments.dart';

/// Opens the payment form for [supplier]; [billId]: pay just that bill. True when a payment was saved.
Future<bool> paySupplier(BuildContext context, Supplier supplier, {String? billId}) async =>
    await Navigator.push<bool>(
      context,
      MaterialPageRoute(builder: (_) => SupplierPayScreen(supplier: supplier, billId: billId)),
    ) ==
    true;

class SupplierPayScreen extends StatefulWidget {
  final Supplier supplier;
  final String? billId;
  const SupplierPayScreen({super.key, required this.supplier, this.billId});

  @override
  State<SupplierPayScreen> createState() => _SupplierPayScreenState();
}

class _SupplierPayScreenState extends State<SupplierPayScreen> {
  PayablesBook? _book;
  Object? _error;
  final _amount = TextEditingController();
  final _reference = TextEditingController();
  final _fromAccount = TextEditingController();
  final _chequeNo = TextEditingController();
  final _chequeBank = TextEditingController();
  final _receivedBy = TextEditingController();
  final _note = TextEditingController();
  String _method = 'Bank transfer';
  DateTime _date = DateTime.now();
  DateTime? _chequeDate;
  ProofFile? _proof;
  bool _picking = false;
  bool _saving = false;
  final _picked = <String>{}; // bills this payment pays
  bool _payOpening = false; // and the opening balance still due

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    for (final c in [_amount, _reference, _fromAccount, _chequeNo, _chequeBank, _receivedBy, _note]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _load() async {
    setState(() => _error = null);
    try {
      final b = await loadPayables();
      if (!mounted) return;
      final open = b.unpaidBills(widget.supplier.id);
      _picked
        ..clear()
        ..addAll([
          for (final (p, _) in open)
            if (widget.billId == null || p.id == widget.billId) p.id,
        ]);
      _payOpening = widget.billId == null && b.openingDueOf(widget.supplier.id) > 0;
      setState(() => _book = b);
      _fillAmount();
    } catch (e) {
      if (mounted) setState(() => _error = e);
    }
  }

  num get _openingDue => _book?.openingDueOf(widget.supplier.id) ?? 0;

  /// The amount follows what's ticked (it can still be typed over, e.g. to pay part).
  void _fillAmount() {
    final due = _chosen.fold<num>(0, (s, e) => s + e.$2) + (_payOpening ? _openingDue : 0);
    _amount.text = due > 0 ? due.round().toString() : '';
  }

  /// How the amount is split: the opening balance first (if ticked), then the ticked bills in
  /// order. Returns the part for the opening balance and each bill's share.
  (num, List<BillShare>) get _split {
    final opening = _payOpening ? (_value < _openingDue ? _value : _openingDue) : 0;
    return (opening, splitOverBills(_value - opening, _chosen));
  }

  num get _value => num.tryParse(_amount.text.trim().replaceAll(',', '')) ?? 0;

  List<(Purchase, num)> get _chosen => [
        for (final (p, st) in _book?.unpaidBills(widget.supplier.id) ?? const <(Purchase, BillStatus)>[])
          if (_picked.contains(p.id)) (p, st.due),
      ];

  Future<void> _attach() async {
    final pdf = await showModalBottomSheet<bool>(
      context: context,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(16))),
      builder: (ctx) => SafeArea(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          ListTile(
            leading: const Icon(Icons.photo_camera_outlined, color: CrmTokens.navy),
            title: Text('Photo or screenshot', style: CrmTokens.body(w: FontWeight.w600)),
            subtitle: Text('Take a photo, or choose one from the gallery', style: CrmTokens.body(size: 12, color: CrmTokens.muted)),
            onTap: () => Navigator.pop(ctx, false),
          ),
          ListTile(
            leading: const Icon(Icons.picture_as_pdf_outlined, color: CrmTokens.navy),
            title: Text('PDF file', style: CrmTokens.body(w: FontWeight.w600)),
            subtitle: Text('A bank receipt saved as PDF (up to 900 KB)', style: CrmTokens.body(size: 12, color: CrmTokens.muted)),
            onTap: () => Navigator.pop(ctx, true),
          ),
        ]),
      ),
    );
    if (pdf == null || !mounted) return;
    setState(() => _picking = true);
    try {
      final f = await pickProof(pdf: pdf);
      if (f != null && mounted) setState(() => _proof = f);
    } on ProofProblem catch (e) {
      if (mounted) crmSnack(context, e.message, error: true);
    } catch (e) {
      debugPrint('Picking proof: $e');
      if (mounted) crmSnack(context, "Couldn't open that file. Try another. ($e)", error: true);
    } finally {
      if (mounted) setState(() => _picking = false);
    }
  }

  Future<void> _save() async {
    final problem = paymentProblem(
      method: _method,
      amount: _value,
      reference: _reference.text,
      chequeNo: _chequeNo.text,
      chequeBank: _chequeBank.text,
      chequeDate: _chequeDate,
      receivedBy: _receivedBy.text,
      proof: _proof,
    );
    if (problem != null) return crmSnack(context, problem, error: true);
    setState(() => _saving = true);
    try {
      await saveSupplierPayment(
        supplier: widget.supplier,
        amount: _value,
        date: _date,
        method: _method,
        proof: _proof!,
        bills: _split.$2,
        reference: _reference.text,
        fromAccount: _fromAccount.text,
        chequeNo: _chequeNo.text,
        chequeBank: _chequeBank.text,
        chequeDate: _chequeDate,
        receivedBy: _receivedBy.text,
        note: _note.text,
      );
      if (!mounted) return;
      crmSnack(context, 'Payment of ${crmRs(_value)} saved with its proof');
      Navigator.pop(context, true);
    } catch (e) {
      debugPrint('Saving supplier payment: $e');
      if (!mounted) return;
      setState(() => _saving = false);
      crmSnack(context, "Couldn't save the payment. Check your connection and try again.", error: true);
    }
  }

  Future<DateTime?> _pickDate(DateTime initial, {DateTime? last}) => showDatePicker(
        context: context,
        initialDate: initial,
        firstDate: DateTime(2023),
        lastDate: last ?? DateTime.now().add(const Duration(days: 365)),
      );

  Widget _dateBox(String label, DateTime? value, ValueChanged<DateTime> onPicked, {DateTime? last}) => InkWell(
        onTap: () async {
          final d = await _pickDate(value ?? DateTime.now(), last: last);
          if (d != null) setState(() => onPicked(d));
        },
        child: InputDecorator(
          decoration: crmInput(label, icon: Icons.calendar_today_outlined),
          child: Text(value == null ? 'Choose' : crmDay.format(value),
              style: CrmTokens.body(color: value == null ? CrmTokens.muted : null)),
        ),
      );

  @override
  Widget build(BuildContext context) {
    final book = _book;
    return Scaffold(
      backgroundColor: CrmTokens.bg,
      appBar: AppBar(
        title: Text('Pay ${widget.supplier.name}', style: CrmTokens.display(size: 18, color: AppColors.text, w: FontWeight.w600)),
      ),
      body: book == null
          ? Center(
              child: _error != null
                  ? OutlinedButton(onPressed: _load, child: Text('Try again', style: CrmTokens.body(color: CrmTokens.navy)))
                  : const CircularProgressIndicator(color: CrmTokens.navy),
            )
          : _form(book),
    );
  }

  Widget _form(PayablesBook book) {
    final s = book.supplier(widget.supplier.id) ?? widget.supplier;
    final balance = book.balanceOf(s.id);
    final open = book.unpaidBills(s.id);
    final (toOpening, billShares) = _split;
    final shares = {for (final b in billShares) b.purchaseId: b.amount};
    final covered = toOpening + shares.values.fold<num>(0, (a, b) => a + b);
    final extra = _value - covered;
    final openingDue = book.openingDueOf(s.id);
    Widget pays(num v) => Text('pays ${crmRs(v)}', style: CrmTokens.body(size: 12, color: CrmTokens.green, w: FontWeight.w700));
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 40),
      children: [
        Row(children: [
          Expanded(child: CrmStat(label: 'You owe them', value: crmRs(balance), color: balance > 0 ? CrmTokens.red : CrmTokens.green)),
          const SizedBox(width: 8),
          Expanded(child: CrmStat(label: 'Unpaid bills', value: '${open.length}')),
        ]),
        const CrmSectionTitle('What are you paying?'),
        if (open.isEmpty && openingDue <= 0)
          Text('Nothing is due. This payment is kept as an advance for the next bill.', style: CrmTokens.body(color: CrmTokens.muted))
        else ...[
          if (openingDue > 0)
            CheckboxListTile(
              dense: true,
              contentPadding: EdgeInsets.zero,
              controlAffinity: ListTileControlAffinity.leading,
              activeColor: CrmTokens.navy,
              value: _payOpening,
              onChanged: (v) => setState(() {
                _payOpening = v == true;
                _fillAmount();
              }),
              title: Text('Opening balance', style: CrmTokens.body(w: FontWeight.w600)),
              subtitle: Text('Due ${crmRs(openingDue)}  ·  owed before they were added',
                  style: CrmTokens.body(size: 12, color: CrmTokens.muted)),
              secondary: toOpening >= 1 ? pays(toOpening) : null,
            ),
          for (final (p, st) in open)
            CheckboxListTile(
              dense: true,
              contentPadding: EdgeInsets.zero,
              controlAffinity: ListTileControlAffinity.leading,
              activeColor: CrmTokens.navy,
              value: _picked.contains(p.id),
              onChanged: (v) => setState(() {
                v == true ? _picked.add(p.id) : _picked.remove(p.id);
                _fillAmount();
              }),
              title: Text(
                '${p.billNo.isEmpty ? 'Bill' : 'Bill ${p.billNo}'}  ·  ${crmDay.format(p.date)}',
                style: CrmTokens.body(w: FontWeight.w600),
              ),
              subtitle: Text(
                'Due ${crmRs(st.due)}${st.isPart ? ' of ${crmRs(st.total)}' : ''}'
                '${st.overdueOn(DateTime.now()) ? '  ·  overdue' : '  ·  by ${crmDay.format(st.dueDate)}'}',
                style: CrmTokens.body(size: 12, color: st.overdueOn(DateTime.now()) ? CrmTokens.red : CrmTokens.muted),
              ),
              secondary: shares[p.id] == null ? null : pays(shares[p.id]!),
            ),
        ],
        const SizedBox(height: 10),
        TextField(
          controller: _amount,
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          style: CrmTokens.body(size: 15, w: FontWeight.w600),
          decoration: crmInput('Amount paid (Rs.)', icon: Icons.payments_outlined, hint: 'Filled from what you tick; change it to pay part'),
          onChanged: (_) => setState(() {}),
        ),
        if (extra >= 1)
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Text(
              '${crmRs(extra)} is more than what you ticked: it pays ${openingDue > toOpening ? 'the opening balance and ' : ''}'
              'the oldest bills first, and anything left stays as an advance.',
              style: CrmTokens.body(size: 12, color: CrmTokens.amber, w: FontWeight.w600),
            ),
          ),
        const SizedBox(height: 12),
        _dateBox('Date paid', _date, (d) => _date = d, last: DateTime.now()),
        const CrmSectionTitle('How was it paid?'),
        Wrap(spacing: 8, runSpacing: 8, children: [
          for (final m in supplierPayMethods)
            ChoiceChip(
              label: Text(m, style: CrmTokens.body(w: FontWeight.w600, color: _method == m ? Colors.white : CrmTokens.navy)),
              selected: _method == m,
              selectedColor: CrmTokens.navy,
              backgroundColor: Colors.white,
              showCheckmark: false,
              side: const BorderSide(color: CrmTokens.border),
              onSelected: (_) => setState(() => _method = m),
            ),
        ]),
        const SizedBox(height: 12),
        ..._methodFields(s),
        const CrmSectionTitle('Proof'),
        _proofBox(),
        const SizedBox(height: 12),
        TextField(controller: _note, style: CrmTokens.body(), decoration: crmInput('Note (optional)')),
        const SizedBox(height: 20),
        SizedBox(
          height: 48,
          child: ElevatedButton.icon(
            style: ElevatedButton.styleFrom(
              backgroundColor: CrmTokens.amber,
              elevation: 0,
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
            ),
            onPressed: _saving ? null : _save,
            icon: _saving
                ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2, color: CrmTokens.navyDark))
                : const Icon(Icons.verified_outlined, color: CrmTokens.navyDark),
            label: Text('Save payment', style: CrmTokens.body(size: 14, color: CrmTokens.navyDark, w: FontWeight.w700)),
          ),
        ),
      ],
    );
  }

  List<Widget> _methodFields(Supplier s) {
    if (isTransfer(_method)) {
      return [
        TextField(controller: _reference, style: CrmTokens.body(), decoration: crmInput('Transaction ID / reference *', icon: Icons.tag)),
        const SizedBox(height: 10),
        TextField(
          controller: _fromAccount,
          style: CrmTokens.body(),
          decoration: crmInput('Paid from (our bank or wallet)', icon: Icons.account_balance_outlined),
        ),
        if (s.bankName.isNotEmpty || s.iban.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Text('Their account: ${[s.bankName, s.accountTitle, s.iban].where((x) => x.isNotEmpty).join(' · ')}',
                style: CrmTokens.body(size: 12, color: CrmTokens.muted)),
          ),
      ];
    }
    if (_method == 'Cheque') {
      return [
        Row(children: [
          Expanded(child: TextField(controller: _chequeNo, style: CrmTokens.body(), decoration: crmInput('Cheque no. *'))),
          const SizedBox(width: 10),
          Expanded(child: TextField(controller: _chequeBank, style: CrmTokens.body(), decoration: crmInput('Bank *'))),
        ]),
        const SizedBox(height: 10),
        _dateBox('Cheque date *', _chequeDate, (d) => _chequeDate = d),
        const SizedBox(height: 6),
        Text('The cheque shows as issued until you mark it cleared. If it bounces, it stops counting as paid.',
            style: CrmTokens.body(size: 12, color: CrmTokens.muted)),
      ];
    }
    return [
      TextField(
        controller: _receivedBy,
        style: CrmTokens.body(),
        decoration: crmInput('Received by (their person) *', icon: Icons.person_outline),
      ),
    ];
  }

  Widget _proofBox() {
    final p = _proof;
    final hint = switch (_method) {
      'Cheque' => 'Photo of the cheque',
      'Cash' => 'Photo of the signed receipt',
      _ => 'Screenshot or receipt of the transfer',
    };
    return CrmCard(
      padding: const EdgeInsets.all(12),
      child: Row(children: [
        if (p != null && !p.isPdf)
          ClipRRect(
            borderRadius: BorderRadius.circular(6),
            child: Image.memory(p.bytes, width: 56, height: 56, fit: BoxFit.cover),
          )
        else
          CircleAvatar(
            radius: 24,
            backgroundColor: p == null ? CrmTokens.amberBg : CrmTokens.greenBg,
            child: Icon(p == null ? Icons.upload_file_outlined : Icons.picture_as_pdf_outlined,
                color: p == null ? CrmTokens.navy : CrmTokens.green),
          ),
        const SizedBox(width: 12),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(p == null ? '$hint *' : p.name, style: CrmTokens.body(w: FontWeight.w600), maxLines: 1, overflow: TextOverflow.ellipsis),
            Text(
              p == null ? 'Required. A photo, screenshot or PDF.' : '${(p.bytes.length / 1024).round()} KB  ·  attached',
              style: CrmTokens.body(size: 12, color: p == null ? CrmTokens.muted : CrmTokens.green),
            ),
          ]),
        ),
        OutlinedButton(
          onPressed: _picking ? null : _attach,
          child: _picking
              ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
              : Text(p == null ? 'Attach' : 'Change', style: CrmTokens.body(color: CrmTokens.navy, w: FontWeight.w600)),
        ),
      ]),
    );
  }
}

/// Opens the proof saved with a payment.
Future<void> viewProof(BuildContext context, SupplierPayment p) async {
  if (!p.hasProof) return crmSnack(context, 'This payment was saved before proof was needed.');
  showDialog(context: context, barrierDismissible: false, builder: (_) => const Center(child: CircularProgressIndicator()));
  final f = await loadProof(p.proofId);
  if (!context.mounted) return;
  Navigator.pop(context);
  if (f == null) return crmSnack(context, "Couldn't open the proof. Try again.", error: true);
  await showDialog(
    context: context,
    builder: (ctx) => Dialog(
      insetPadding: const EdgeInsets.all(16),
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        ListTile(
          title: Text(f.name, style: CrmTokens.body(w: FontWeight.w600), maxLines: 1, overflow: TextOverflow.ellipsis),
          subtitle: Text('${crmRs(p.amount)}  ·  ${crmDay.format(p.date)}', style: CrmTokens.body(size: 12, color: CrmTokens.muted)),
          trailing: IconButton(icon: const Icon(Icons.close), onPressed: () => Navigator.pop(ctx)),
        ),
        Flexible(
          child: f.isPdf
              ? SizedBox(
                  width: 600,
                  height: MediaQuery.of(ctx).size.height * 0.75,
                  child: PdfPreview(
                    build: (_) async => f.bytes,
                    canChangeOrientation: false,
                    canChangePageFormat: false,
                    canDebug: false,
                    pdfFileName: f.name,
                  ),
                )
              : InteractiveViewer(maxScale: 5, child: Image.memory(f.bytes, fit: BoxFit.contain)),
        ),
        const SizedBox(height: 8),
      ]),
    ),
  );
}

/// A payment's details: how it was paid, the bills it paid, its proof, and (for a cheque) cleared
/// or bounced.
Future<void> showSupplierPayment(BuildContext context, SupplierPayment p, {required Future<void> Function() onDelete, required VoidCallback onChanged}) async {
  Widget row(String a, String b, {Color? color}) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          SizedBox(width: 120, child: Text(a, style: CrmTokens.body(color: CrmTokens.muted))),
          Expanded(child: Text(b, style: CrmTokens.body(w: FontWeight.w600, color: color))),
        ]),
      );
  await showModalBottomSheet(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.white,
    shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(16))),
    builder: (ctx) => SafeArea(
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: MediaQuery.of(ctx).size.height * 0.85),
        child: ListView(
          shrinkWrap: true,
          padding: const EdgeInsets.all(18),
          children: [
            Text('Payment to ${p.supplierName}', style: CrmTokens.display(size: 17)),
            const SizedBox(height: 4),
            Text(crmRs(p.amount), style: CrmTokens.display(size: 22, color: p.bounced ? CrmTokens.red : CrmTokens.navy)),
            const SizedBox(height: 10),
            row('Date', crmDay.format(p.date)),
            row('Method', p.method.isEmpty ? '—' : p.method),
            if (p.reference.isNotEmpty) row('Transaction ID', p.reference),
            if (p.fromAccount.isNotEmpty) row('Paid from', p.fromAccount),
            if (p.chequeNo.isNotEmpty) row('Cheque', '${p.chequeNo}  ·  ${p.chequeBank}'),
            if (p.chequeDate != null) row('Cheque date', crmDay.format(p.chequeDate!)),
            if (p.status.isNotEmpty)
              row('Cheque status', switch (p.status) { 'issued' => 'Issued, not cleared yet', 'cleared' => 'Cleared', _ => 'Bounced: not counted as paid' },
                  color: p.bounced ? CrmTokens.red : (p.chequePending ? CrmTokens.amber : CrmTokens.green)),
            if (p.receivedBy.isNotEmpty) row('Received by', p.receivedBy),
            if (p.bills.isNotEmpty)
              row('Paid bills', p.bills.map((b) => '${b.billNo.isEmpty ? 'Bill' : 'Bill ${b.billNo}'}: ${crmRs(b.amount)}').join('\n')),
            if (p.note.isNotEmpty) row('Note', p.note),
            if (p.by.isNotEmpty) row('Entered by', p.by),
            const SizedBox(height: 12),
            OutlinedButton.icon(
              onPressed: p.hasProof ? () => viewProof(ctx, p) : null,
              icon: Icon(p.hasProof ? Icons.receipt_long_outlined : Icons.report_gmailerrorred_outlined,
                  color: p.hasProof ? CrmTokens.navy : CrmTokens.red),
              label: Text(p.hasProof ? 'View proof' : 'No proof (saved before proof was needed)',
                  style: CrmTokens.body(color: p.hasProof ? CrmTokens.navy : CrmTokens.red, w: FontWeight.w600)),
            ),
            if (p.chequePending) ...[
              const SizedBox(height: 8),
              Row(children: [
                Expanded(
                  child: ElevatedButton(
                    style: ElevatedButton.styleFrom(backgroundColor: CrmTokens.green, elevation: 0),
                    onPressed: () async {
                      try {
                        await setSupplierChequeStatus(p, cleared: true);
                        if (ctx.mounted) Navigator.pop(ctx);
                        onChanged();
                      } catch (_) {
                        if (ctx.mounted) crmSnack(ctx, "Couldn't save. Try again.", error: true);
                      }
                    },
                    child: Text('Cleared', style: CrmTokens.body(color: Colors.white, w: FontWeight.w700)),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: OutlinedButton(
                    onPressed: () async {
                      final ok = await showDialog<bool>(
                        context: ctx,
                        builder: (d) => AlertDialog(
                          title: Text('Cheque ${p.chequeNo} bounced?', style: CrmTokens.display(size: 17)),
                          content: Text('${crmRs(p.amount)} goes back onto what you owe ${p.supplierName}, and its bills show as unpaid again.',
                              style: CrmTokens.body()),
                          actions: [
                            TextButton(onPressed: () => Navigator.pop(d, false), child: Text('Cancel', style: CrmTokens.body())),
                            ElevatedButton(
                              style: ElevatedButton.styleFrom(backgroundColor: CrmTokens.red, elevation: 0),
                              onPressed: () => Navigator.pop(d, true),
                              child: Text('Bounced', style: CrmTokens.body(color: Colors.white, w: FontWeight.w700)),
                            ),
                          ],
                        ),
                      );
                      if (ok != true) return;
                      try {
                        await setSupplierChequeStatus(p, cleared: false);
                        if (ctx.mounted) Navigator.pop(ctx);
                        onChanged();
                      } catch (_) {
                        if (ctx.mounted) crmSnack(ctx, "Couldn't save. Try again.", error: true);
                      }
                    },
                    child: Text('Bounced', style: CrmTokens.body(color: CrmTokens.red, w: FontWeight.w700)),
                  ),
                ),
              ]),
            ],
            const SizedBox(height: 8),
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton.icon(
                onPressed: () async {
                  Navigator.pop(ctx);
                  await onDelete();
                },
                icon: const Icon(Icons.delete_outline, color: CrmTokens.red),
                label: Text('Delete payment', style: CrmTokens.body(color: CrmTokens.red, w: FontWeight.w600)),
              ),
            ),
          ],
        ),
      ),
    ),
  );
}
