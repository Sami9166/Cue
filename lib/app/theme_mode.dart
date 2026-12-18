import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _key = 'appearance.theme';

/// Saved choice, read in main() so the first frame already has the right colors.
Future<ThemeMode> readThemeMode() async =>
    ThemeMode.values.asNameMap()[(await SharedPreferences.getInstance()).getString(_key)] ?? ThemeMode.system;

/// Lets the Android launch splash match the app instead of the system.
void syncLaunchTheme(ThemeMode mode) {
  if (defaultTargetPlatform != TargetPlatform.android) return;
  const MethodChannel('cue/launch').invokeMethod<void>('nightMode', mode.name).catchError((_) {});
}

final themeModeProvider = NotifierProvider<CueThemeMode, ThemeMode>(CueThemeMode.new);

class CueThemeMode extends Notifier<ThemeMode> {
  CueThemeMode([this._initial = ThemeMode.system]);
  final ThemeMode _initial;

  @override
  ThemeMode build() => _initial;

  /// False when the choice could not be saved; it still applies until restart.
  Future<bool> set(ThemeMode mode) async {
    state = mode;
    syncLaunchTheme(mode);
    try {
      return await (await SharedPreferences.getInstance()).setString(_key, mode.name);
    } catch (_) {
      return false;
    }
  }
}
