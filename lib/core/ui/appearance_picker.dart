// Choosing light or dark: the three-way choice in Settings, and a one-tap button for pages
// without a Settings page.
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:an_agency/core/ui/app_theme.dart';
import 'package:an_agency/core/ui/theme_choice.dart';

class AppearancePicker extends ConsumerWidget {
  const AppearancePicker({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) => SizedBox(
        width: double.infinity,
        child: SegmentedButton<ThemeMode>(
          showSelectedIcon: false,
          style: SegmentedButton.styleFrom(
            selectedBackgroundColor: AppColors.navyFill,
            selectedForegroundColor: Colors.white,
            foregroundColor: AppColors.text,
            side: BorderSide(color: AppColors.outline),
          ),
          segments: const [
            ButtonSegment(value: ThemeMode.light, label: Text('Light')),
            ButtonSegment(value: ThemeMode.dark, label: Text('Dark')),
            ButtonSegment(value: ThemeMode.system, label: Text('Same as device')),
          ],
          selected: {ref.watch(themeChoice)},
          onSelectionChanged: (s) => ref.read(themeChoice.notifier).pick(s.first),
        ),
      );
}

class AppearanceButton extends ConsumerWidget {
  const AppearanceButton({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) => IconButton(
        tooltip: AppColors.dark ? 'Light mode' : 'Dark mode',
        icon: Icon(AppColors.dark ? Icons.light_mode_outlined : Icons.dark_mode_outlined, color: AppColors.text),
        onPressed: () => ref.read(themeChoice.notifier).pick(AppColors.dark ? ThemeMode.light : ThemeMode.dark),
      );
}
