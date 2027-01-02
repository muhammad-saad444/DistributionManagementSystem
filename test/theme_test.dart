// Light and dark: every colour pair stays readable, and the choice is remembered.
import 'dart:math';

import 'package:an_agency/core/ui/app_theme.dart';
import 'package:an_agency/core/ui/theme_choice.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

double _contrast(Color a, Color b) {
  final x = a.computeLuminance(), y = b.computeLuminance();
  return (max(x, y) + .05) / (min(x, y) + .05);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  tearDown(() => AppColors.dark = false);

  test('dark mode: text reads well on every background it is used on', () {
    AppColors.dark = true;
    final c = <String, (Color, Color)>{
      for (final (name, back) in [('page', AppColors.bg), ('card', AppColors.surface)]) ...{
        'text on $name': (AppColors.text, back),
        'muted on $name': (AppColors.muted, back),
        'navy on $name': (AppColors.navy, back),
        'navyDark on $name': (AppColors.navyDark, back),
        'green on $name': (AppColors.green, back),
        'red on $name': (AppColors.red, back),
        'blue on $name': (AppColors.blue, back),
        'amber on $name': (AppColors.amber, back),
        'amberDark on $name': (AppColors.amberDark, back),
      },
      'green on its wash': (AppColors.green, AppColors.greenBg),
      'red on its wash': (AppColors.red, AppColors.redBg),
      'blue on its wash': (AppColors.blue, AppColors.blueBg),
      'brass on its wash': (AppColors.amberDark, AppColors.amberBg),
      'purple on its wash': (AppColors.purple, AppColors.purpleBg),
      'navy on its wash': (AppColors.navy, AppColors.brandSoft),
      'white on a main button': (Colors.white, AppColors.navyFill),
      'white on a message': (Colors.white, AppColors.navyDarkFill),
      'white on red': (Colors.white, AppColors.redFill),
      'white on green': (Colors.white, AppColors.greenFill),
      'text on the brass button': (AppColors.navyDark, AppColors.amberFill),
    };
    for (final MapEntry(key: what, value: (a, b)) in c.entries) {
      expect(_contrast(a, b), greaterThanOrEqualTo(4.5), reason: what);
    }
  });

  test('the choice: light at first, remembered, and "same as device" follows it', () async {
    SharedPreferences.setMockInitialValues({});
    final app = ProviderContainer();
    expect(app.read(themeChoice), ThemeMode.light);
    await Future<void>.delayed(Duration.zero);
    await app.read(themeChoice.notifier).pick(ThemeMode.dark);

    final again = ProviderContainer()..read(themeChoice);
    await Future<void>.delayed(const Duration(milliseconds: 10));
    expect(again.read(themeChoice), ThemeMode.dark);

    expect(isDark(ThemeMode.system, Brightness.dark), true);
    expect(isDark(ThemeMode.system, Brightness.light), false);
    expect(isDark(ThemeMode.light, Brightness.dark), false);
  });
}
