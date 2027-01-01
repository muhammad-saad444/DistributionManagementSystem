// What the opening balance screens share.
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import 'package:an_agency/features/audit/data/audit.dart';
import 'package:an_agency/core/ui/crm_ui.dart';

final openingMoney = NumberFormat('#,##0');
final openingDay = DateFormat('d MMM yyyy');

/// "Rs 1,200", or "Rs 300 in advance" when the shop's money is with us.
String owesText(double v) =>
    v <= -0.5 ? 'Rs ${openingMoney.format(-v)} in advance' : 'Rs ${openingMoney.format(v.abs() < 0.5 ? 0 : v)}';

/// An amount typed into a form: null when it isn't one.
double? typedAmount(String s, {bool advance = false}) {
  final v = double.tryParse(s.replaceAll(',', '').trim());
  return v == null || !v.isFinite || v < 0 ? null : (advance ? -v : v);
}

/// The day the balances are for, with what that means.
class OpeningDayPicker extends StatelessWidget {
  final DateTime day;
  final ValueChanged<DateTime>? onChanged;
  const OpeningDayPicker(this.day, this.onChanged, {super.key});

  @override
  Widget build(BuildContext context) => Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        OutlinedButton.icon(
          icon: const Icon(Icons.calendar_today_outlined, size: 16),
          label: Text('Start from ${openingDay.format(day)}'),
          onPressed: onChanged == null
              ? null
              : () async {
                  final d = await showDatePicker(context: context, initialDate: day, firstDate: DateTime(2015), lastDate: DateTime.now());
                  if (d != null) onChanged!(d);
                },
        ),
        const SizedBox(height: 4),
        Text(
          'What was owed that morning. Invoices and payments dated ${openingDay.format(day)} or later are counted on top.',
          style: CrmTokens.body(size: 12, color: CrmTokens.muted),
        ),
      ]);
}

/// True if none of the days a save touches is in the closed books; otherwise says so.
Future<bool> openingDaysOpen(BuildContext context, Iterable<DateTime> days) async {
  for (final d in days) {
    if (!context.mounted || !await ensureOpenPeriod(context, d)) return false;
  }
  return true;
}
