// Light or dark: what the user chose, kept on this device.
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _key = 'theme_choice';

/// Light until the user picks something else in Settings. "System" follows the device.
final themeChoice = NotifierProvider<ThemeChoice, ThemeMode>(ThemeChoice.new);

class ThemeChoice extends Notifier<ThemeMode> {
  bool _picked = false;

  @override
  ThemeMode build() {
    _load();
    return ThemeMode.light;
  }

  Future<void> _load() async {
    try {
      final saved = (await SharedPreferences.getInstance()).getString(_key);
      if (_picked) return; // chosen while this was being read
      state = ThemeMode.values.asNameMap()[saved] ?? ThemeMode.light;
    } catch (_) {} // stays light
  }

  Future<void> pick(ThemeMode mode) async {
    _picked = true;
    state = mode;
    try {
      await (await SharedPreferences.getInstance()).setString(_key, mode.name);
    } catch (_) {} // still changes now, only isn't remembered
  }
}

/// Whether [mode] means dark on a device set to [device].
bool isDark(ThemeMode mode, Brightness device) =>
    mode == ThemeMode.dark || (mode == ThemeMode.system && device == Brightness.dark);
