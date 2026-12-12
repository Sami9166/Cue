import 'dart:ui' show FontVariation;

import 'package:flutter/material.dart';

/// Tokens from prototype/index.html (:root and component styles).
abstract final class CueColors {
  static const ink = Color(0xFF20221F);
  static const muted = Color(0xFF676B65);
  static const lime = Color(0xFFB8EE70);
  static const limeSoft = Color(0xFFD4F5A9); // picked-line underline in scripts
  static const blue = Color(0xFFCFE2EE);
  static const green = Color(0xFFEDF5D8);
  static const cream = Color(0xFFF1E9DA);
  static const line = Color(0xFFECEEE8);
  static const dark = Color(0xFF171917);
  static const highlight = Color(0xFFFBEF9B);
  static const deepGreen = Color(0xFF3F6C22);
  static const leaf = Color(0xFF7FB23B);
  static const error = Color(0xFFA23B2B);
  static const notice = Color(0xFFF6F2DF);
  static const noticeText = Color(0xFF4F4A37);
  static const mask = Color(0xFFE4E7DF);
  static const revealed = Color(0xFFF4F9EA);
  static const border = Color(0xFFD9DED1);
  static const field = Color(0xFFF4F5F1);
  static const badge = Color(0xFFEEF0EA);
  static const seg = Color(0xFFF0F1EC);
  static const toolsBg = Color(0xFFFBFBF9);
  static const switchOff = Color(0xFFD5D9CF);
  static const panel = Color(0xFFF9FAF6);
  static const preview = Color(0xFF1C1F1B);
  static const thumb = Color(0xFF22251F);
  static const rail = Color(0xFF141613);
  static const darkChip = Color(0xFF2A2E28);
  static const darkPanel = Color(0xFF262A24);
  static const onDark = Color(0xFFBAC5B0);
  static const onDarkSoft = Color(0xFFD7E4CA);
  static const cardSource = Color(0xFF4E5A5C);
  /// Page background: off-white paper instead of pure white.
  static const paper = Color(0xFFFBFBF9);
  /// Record button and recording state.
  static const rec = Color(0xFFE4624E);
  /// Back sheet behind a script cover.
  static const sheet = Color(0xFFE9ECE4);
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
final scriptTextStyle = cue(16.5, height: 1.85, spacing: -0.3, color: CueColors.ink);

ThemeData cueTheme() {
  final base = ThemeData(
    useMaterial3: true,
    fontFamily: cueFont,
    colorScheme: ColorScheme.fromSeed(seedColor: CueColors.lime, primary: CueColors.ink, surface: CueColors.paper),
    scaffoldBackgroundColor: CueColors.paper,
    splashFactory: InkSparkle.splashFactory,
  );
  return base.copyWith(
    textTheme: base.textTheme.apply(fontFamily: cueFont, bodyColor: CueColors.ink, displayColor: CueColors.ink),
    appBarTheme: const AppBarTheme(backgroundColor: CueColors.paper, foregroundColor: CueColors.ink, elevation: 0, scrolledUnderElevation: 0),
    dividerTheme: const DividerThemeData(color: CueColors.line, thickness: 1, space: 1),
    textSelectionTheme: const TextSelectionThemeData(cursorColor: CueColors.ink, selectionColor: Color(0x553F6C22), selectionHandleColor: CueColors.deepGreen),
    snackBarTheme: SnackBarThemeData(
      behavior: SnackBarBehavior.floating,
      backgroundColor: CueColors.ink,
      contentTextStyle: cue(13.5, color: Colors.white, height: 1.5),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(CueRadius.md)),
    ),
  );
}
