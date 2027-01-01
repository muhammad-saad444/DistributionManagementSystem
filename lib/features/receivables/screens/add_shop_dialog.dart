// Add one shop with its booker and what it already owes, from the Opening balances page.
import 'package:flutter/material.dart';

import 'package:an_agency/core/ui/crm_ui.dart';
import 'package:an_agency/features/receivables/data/opening_data.dart';
import 'package:an_agency/features/receivables/screens/opening_parts.dart';

/// Pops true when the shop was added.
class AddShopDialog extends StatefulWidget {
  final OpeningData data;
  const AddShopDialog({super.key, required this.data});

  @override
  State<AddShopDialog> createState() => _AddShopDialogState();
}

class _AddShopDialogState extends State<AddShopDialog> {
  final _name = TextEditingController();
  final _amount = TextEditingController();
  final _phone = TextEditingController();
  final _address = TextEditingController();
  final _cnic = TextEditingController();
  late OpeningBooker? _booker = widget.data.bookers.length == 1 ? widget.data.bookers.single : null;
  String _area = '';
  String _type = 'Retailer';
  DateTime _date = DateTime.now();
  bool _advance = false;
  bool _saving = false;
  String? _error;
  String? _warned; // the name already warned about: pressing again adds it

  @override
  void dispose() {
    for (final c in [_name, _amount, _phone, _address, _cnic]) {
      c.dispose();
    }
    super.dispose();
  }

  String get _shop => _name.text.trim().replaceAll(RegExp(r'\s+'), ' ');

  Future<void> _save() async {
    final booker = _booker, amount = typedAmount(_amount.text, advance: _advance);
    String? error;
    if (_shop.isEmpty) {
      error = "Enter the shop's name.";
    } else if (booker == null) {
      error = 'Choose the booker who recovers from this shop.';
    } else if (amount == null) {
      error = 'Enter what the shop owes (0 if nothing).';
    } else {
      final same = [for (final s in widget.data.shops) if (nameKey(s.shop) == nameKey(_shop)) s];
      if (same.any((s) => s.uid == booker.uid)) {
        error = '${booker.name} already has a shop called "$_shop". Close this and tap it in the list.';
      } else if (_warned != _shop) {
        final names = SimilarNames();
        for (final s in widget.data.shops) {
          names.add(s.shop);
        }
        final like = same.isNotEmpty ? '${same.first.shop} (${same.first.booker})' : names.find(_shop);
        if (like != null) {
          _warned = _shop;
          error = 'This looks like "$like", which is already in the app. If it is a different shop, press Add shop again.';
        }
      }
    }
    if (error != null) return setState(() => _error = error);

    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      final target = OpeningTarget(
        OpeningShop(
          uid: booker!.uid,
          booker: booker.name,
          shop: _shop,
          area: _area.trim(),
          listed: false,
          adding: ShopDetails(contact: _phone.text.trim(), address: _address.text.trim(), cnic: _cnic.text.trim(), type: _type),
        ),
        amount!,
      );
      if (!await openingDaysOpen(context, [_date])) {
        if (mounted) setState(() => _saving = false);
        return;
      }
      await saveOpenings([target], _date);
      if (!mounted) return;
      crmSnack(context, '$_shop added');
      Navigator.pop(context, true);
    } catch (e) {
      debugPrint('Add shop: $e');
      if (!mounted) return;
      setState(() {
        _saving = false;
        _error = "Couldn't save. Check your connection and try again.";
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    const gap = SizedBox(height: 12);
    final bookers = widget.data.bookers;
    return AlertDialog(
      title: Text('Add shop', style: CrmTokens.display(size: 17)),
      content: SizedBox(
        width: 420,
        child: bookers.isEmpty
            ? Text('First create your bookers\' logins in Settings → Users. Each shop needs a booker, who recovers from it.', style: CrmTokens.body())
            : SingleChildScrollView(
                child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
                  const SizedBox(height: 6),
                  TextField(controller: _name, autofocus: true, decoration: crmInput('Shop name', icon: Icons.storefront_outlined)),
                  gap,
                  DropdownButtonFormField<OpeningBooker>(
                    initialValue: _booker,
                    isExpanded: true,
                    decoration: crmInput('Booker', icon: Icons.person_outline),
                    items: [for (final b in bookers) DropdownMenuItem(value: b, child: Text(b.name, overflow: TextOverflow.ellipsis))],
                    onChanged: _saving ? null : (b) => setState(() => _booker = b),
                  ),
                  gap,
                  Autocomplete<String>(
                    optionsBuilder: (v) => [for (final a in widget.data.areas) if (nameKey(a).contains(nameKey(v.text))) a],
                    onSelected: (a) => _area = a,
                    fieldViewBuilder: (_, controller, focus, _) =>
                        TextField(controller: controller, focusNode: focus, onChanged: (a) => _area = a, decoration: crmInput('Area (optional)', icon: Icons.map_outlined)),
                  ),
                  gap,
                  TextField(
                    controller: _amount,
                    keyboardType: const TextInputType.numberWithOptions(decimal: true),
                    decoration: crmInput('Opening balance (Rs)', icon: Icons.flag_outlined),
                  ),
                  CheckboxListTile(
                    contentPadding: EdgeInsets.zero,
                    controlAffinity: ListTileControlAffinity.leading,
                    value: _advance,
                    onChanged: (x) => setState(() => _advance = x ?? false),
                    title: Text('The shop had paid in advance', style: CrmTokens.body()),
                  ),
                  OpeningDayPicker(_date, _saving ? null : (d) => setState(() => _date = d)),
                  gap,
                  TextField(controller: _phone, keyboardType: TextInputType.phone, decoration: crmInput('Phone (optional)')),
                  gap,
                  TextField(controller: _address, decoration: crmInput('Address (optional)')),
                  gap,
                  TextField(controller: _cnic, decoration: crmInput('CNIC (optional)')),
                  gap,
                  DropdownButtonFormField<String>(
                    initialValue: _type,
                    isExpanded: true,
                    decoration: crmInput('Shop type'),
                    items: [for (final t in const ['Retailer', 'Wholesaler', 'Consumer']) DropdownMenuItem(value: t, child: Text(t))],
                    onChanged: _saving ? null : (t) => setState(() => _type = t ?? 'Retailer'),
                  ),
                ]),
              ),
      ),
      actionsOverflowButtonSpacing: 6,
      actions: [
        if (_error != null) Text(_error!, style: CrmTokens.body(color: CrmTokens.red)),
        TextButton(onPressed: _saving ? null : () => Navigator.pop(context), child: const Text('Cancel')),
        if (bookers.isNotEmpty) FilledButton(onPressed: _saving ? null : _save, child: Text(_saving ? 'Saving…' : 'Add shop')),
      ],
    );
  }
}
