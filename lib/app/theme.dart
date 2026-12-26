import 'dart:ui' show FontVariation;

import 'package:flutter/material.dart';

/// Tokens from prototype/index.html (:root and component styles).
abstract final class CueColors {
  /// Dark theme on. Set by CueApp before it builds; colors are read at build time.
  static bool night = false;
  static Color _pick(int day, int dark) => Color(night ? dark : day);

  /// Text and icons on lime, which stays dark in both themes.
  static const onLime = Color(0xFF20221F);

  /// Cards, fields and light buttons: white by day, a step above the page at night.
  static Color get surface => _pick(0xFFFFFFFF, 0xFF22251F);

  /// Text on ink-filled buttons and toasts.
  static Color get onInk => _pick(0xFFFFFFFF, 0xFF171917);

  /// A light-theme color with its lightness turned over at night (hue kept).
  static Color flip(Color c) {
    if (!night) return c;
    final hsl = HSLColor.fromColor(c);
    return hsl.withLightness(0.09 + (1 - hsl.lightness) * 0.75).toColor();
  }
  static Color get ink => _pick(0xFF20221F, 0xFFD3D7CE);
  static Color get muted => _pick(0xFF676B65, 0xFF8E9389);
  static Color get lime => _pick(0xFFB8EE70, 0xFF9CCB5C);
  static Color get limeSoft => _pick(0xFFD4F5A9, 0xFF4A6B2C);

  /// Underline of the picked lines in a script.
  static Color get pickLine => _pick(0xFFD4F5A9, 0xFF6E9A45);
  static Color get blue => _pick(0xFFCFE2EE, 0xFF223038);
  static Color get green => _pick(0xFFEDF5D8, 0xFF263020);
  static Color get cream => _pick(0xFFF1E9DA, 0xFF2F2A22);
  static Color get line => _pick(0xFFECEEE8, 0xFF2A2D29);
  static const dark = Color(0xFF171917);
  static Color get highlight => _pick(0xFFFBEF9B, 0xFF5A5326);
  static Color get deepGreen => _pick(0xFF3F6C22, 0xFFA9D772);
  static const leaf = Color(0xFF7FB23B);

  /// An action on an [ink] surface, such as a toast's.
  static Color get inkAction => _pick(0xFFB8EE70, 0xFF3F6C22);
  static Color get error => _pick(0xFFA23B2B, 0xFFE87B68);
  static Color get notice => _pick(0xFFF6F2DF, 0xFF2B2A20);
  static Color get noticeText => _pick(0xFF4F4A37, 0xFFD8D1B5);
  static Color get mask => _pick(0xFFE4E7DF, 0xFF33372F);
  static Color get revealed => _pick(0xFFF4F9EA, 0xFF222A1B);
  static Color get border => _pick(0xFFD9DED1, 0xFF3B4038);
  static Color get field => _pick(0xFFF4F5F1, 0xFF23261F);
  static Color get badge => _pick(0xFFEEF0EA, 0xFF2A2E28);
  static Color get seg => _pick(0xFFF0F1EC, 0xFF262924);
  static Color get toolsBg => _pick(0xFFFBFBF9, 0xFF1C1F1B);
  static Color switchThumb(bool on) => on ? lime : _pick(0xFF676B65, 0xFFB1B6AD);
  static Color get switchOff => _pick(0xFFD5D9CF, 0xFF4A4F46);
  static Color get panel => _pick(0xFFF9FAF6, 0xFF1D201C);
  static const preview = Color(0xFF1C1F1B);
  static const thumb = Color(0xFF22251F);
  static const rail = Color(0xFF141613);
  static const darkChip = Color(0xFF2A2E28);
  static const darkPanel = Color(0xFF262A24);
  static const onDark = Color(0xFFBAC5B0);
  static const onDarkSoft = Color(0xFFD7E4CA);
  static const cardSource = Color(0xFF4E5A5C);
  /// Page background: off-white paper instead of pure white.
  static Color get paper => _pick(0xFFFBFBF9, 0xFF171917);
  /// Record button and recording state.
  static const rec = Color(0xFFE4624E);
  /// Back sheet behind a script cover.
  static Color get sheet => _pick(0xFFE9ECE4, 0xFF2C3029);
}

abstract final class CueRadius {
  /// Script covers and memo paper.
  static const paper = 4.0;
  static const sm = 6.0;
  static const md = 9.0;
  static const lg = 12.0;
}

const cueFont = 'CueSans';

/// CueSans is a variable font: the weight goes through the wght axis.
TextStyle cue(double size, {FontWeight weight = FontWeight.w400, Color? color, double? height, double? spacing, FontStyle? style, TextDecoration? decoration}) =>
    TextStyle(
      fontFamily: cueFont,
      fontSize: size,
      fontWeight: weight,
      fontVariations: [FontVariation('wght', weight.value.toDouble())],
      color: color,
      height: height,
      letterSpacing: spacing,
      fontStyle: style,
      decoration: decoration,
    );

/// Script body (.script-text: 16.5px / 1.85, -0.3).
ThemeData cueTheme() {
  final base = ThemeData(
    useMaterial3: true,
    fontFamily: cueFont,
    colorScheme: ColorScheme.fromSeed(seedColor: CueColors.lime, brightness: CueColors.night ? Brightness.dark : Brightness.light, primary: CueColors.ink, surface: CueColors.paper),
    scaffoldBackgroundColor: CueColors.paper,
    splashFactory: InkSparkle.splashFactory,
  );
  return base.copyWith(
    textTheme: base.textTheme.apply(fontFamily: cueFont, bodyColor: CueColors.ink, displayColor: CueColors.ink),
    appBarTheme: AppBarTheme(backgroundColor: CueColors.paper, foregroundColor: CueColors.ink, elevation: 0, scrolledUnderElevation: 0),
    dividerTheme: DividerThemeData(color: CueColors.line, thickness: 1, space: 1),
    textSelectionTheme: TextSelectionThemeData(cursorColor: CueColors.ink, selectionColor: Color(0x553F6C22), selectionHandleColor: CueColors.deepGreen),
    snackBarTheme: SnackBarThemeData(
      behavior: SnackBarBehavior.floating,
      backgroundColor: CueColors.ink,
      contentTextStyle: cue(13.5, color: CueColors.paper, height: 1.5),
      actionTextColor: CueColors.inkAction,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(CueRadius.md)),
    ),
  );
}
