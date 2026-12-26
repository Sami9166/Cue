import 'dart:math' as math;
import 'dart:ui' show BoxHeightStyle;

import 'package:flutter/material.dart';

import '../../app/theme.dart';

/// One highlighter pass under a run of text: slight tilt, uneven edges, a blunt start and a ragged end.
class MarkerBand extends StatelessWidget {
  MarkerBand({super.key, required this.child, this.on = true, this.seed = 0, this.color, this.padding = const EdgeInsets.symmetric(horizontal: 6, vertical: 2)});
  final Widget child;
  final bool on;
  final int seed;
  final Color? color;
  final EdgeInsets padding;

  @override
  Widget build(BuildContext context) => CustomPaint(
        painter: on ? _BandPainter(seed, color ?? CueColors.lime) : null,
        child: Padding(padding: padding, child: _onLime(on, child)),
      );
}

/// Text and icons that inherit their color stay dark on the lime mark.
Widget _onLime(bool on, Widget child) => on
    ? DefaultTextStyle.merge(
        style: const TextStyle(color: CueColors.onLime),
        child: IconTheme.merge(data: const IconThemeData(color: CueColors.onLime), child: child),
      )
    : child;

class _BandPainter extends CustomPainter {
  _BandPainter(this.seed, this.color);
  final int seed;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final r = math.Random(seed);
    final w = size.width, h = size.height;
    final ph = [for (var i = 0; i < 4; i++) r.nextDouble() * math.pi * 2];
    double wob(double t, int a, int b) => 0.9 * math.sin(t * 7 + ph[a]) + 0.5 * math.sin(t * 17 + ph[b]);
    const n = 30;
    final top = <Offset>[], bot = <Offset>[];
    for (var i = 0; i <= n; i++) {
      final t = i / n;
      final x = w * t;
      top.add(Offset(x, 1.5 + wob(t, 0, 1)));
      bot.add(Offset(x, h - 1.5 + wob(t, 2, 3)));
    }
    final path = Path()..moveTo(top.first.dx + 2, top.first.dy);
    for (final p in top.skip(1)) {
      path.lineTo(p.dx, p.dy);
    }
    // Ragged end: the top edge runs a little further than the bottom.
    path
      ..lineTo(w + 3 + r.nextDouble() * 2, h * 0.3)
      ..lineTo(w + 1, h * 0.55)
      ..lineTo(w + 2 + r.nextDouble() * 2, h * 0.8);
    for (final p in bot.reversed) {
      path.lineTo(p.dx, p.dy);
    }
    // Blunt, slightly rounded start where the pen pressed down.
    path.quadraticBezierTo(-3, h / 2, top.first.dx + 2, top.first.dy);
    canvas.save();
    canvas.translate(w / 2, h / 2);
    canvas.rotate(-0.012 + r.nextDouble() * 0.01);
    canvas.translate(-w / 2, -h / 2);
    canvas.drawPath(path..close(), Paint()..color = color);
    canvas.restore();
  }

  @override
  bool shouldRepaint(_BandPainter old) => old.seed != seed || old.color != color;
}

/// Paints a highlighter pass behind each line of [text] from [from] to the end, then shows [child] on top.
/// [child] must lay out [text] at the same width with no padding (Text.rich or SelectableText.rich).
class MarkedText extends StatelessWidget {
  const MarkedText({super.key, required this.text, required this.from, required this.child, this.on = true, this.seed = 0});
  final TextSpan text;
  final int from;
  final Widget child;
  final bool on;
  final int seed;

  @override
  Widget build(BuildContext context) {
    if (!on) return child;
    final scaler = MediaQuery.textScalerOf(context);
    final dir = Directionality.of(context);
    return LayoutBuilder(
      builder: (context, c) => CustomPaint(painter: _LinesPainter(text, from, c.maxWidth, scaler, dir, seed), child: child),
    );
  }
}

/// The band of [MarkedText] behind a single line of any content.
class MarkedLine extends StatelessWidget {
  const MarkedLine({super.key, required this.child, this.color});
  final Widget child;
  final Color? color;
  @override
  Widget build(BuildContext context) => CustomPaint(painter: _LinePainter(color ?? CueColors.limeSoft), child: child);
}

class _LinePainter extends CustomPainter {
  const _LinePainter(this.color);
  final Color color;
  @override
  void paint(Canvas canvas, Size size) => canvas.drawRect(
    Rect.fromLTRB(-2, size.height * 0.45, size.width + 2, size.height * 0.9),
    Paint()..color = color,
  );
  @override
  bool shouldRepaint(_LinePainter old) => old.color != color;
}

class _LinesPainter extends CustomPainter {
  _LinesPainter(this.text, this.from, this.width, this.scaler, this.dir, this.seed);
  final TextSpan text;
  final int from;
  final double width;
  final TextScaler scaler;
  final TextDirection dir;
  final int seed;

  @override
  void paint(Canvas canvas, Size size) {
    final tp = TextPainter(text: text, textDirection: dir, textScaler: scaler)..layout(maxWidth: width);
    final end = text.toPlainText().length;
    if (from >= end) return;
    final boxes = tp.getBoxesForSelection(TextSelection(baseOffset: from, extentOffset: end), boxHeightStyle: BoxHeightStyle.max);
    // Merge boxes that sit on the same line.
    final lines = <Rect>[];
    for (final b in boxes) {
      final r = b.toRect();
      if (r.width <= 0) continue;
      if (lines.isNotEmpty && (lines.last.center.dy - r.center.dy).abs() < 2) {
        lines.last = lines.last.expandToInclude(r);
      } else {
        lines.add(r);
      }
    }
    for (var i = 0; i < lines.length; i++) {
      final l = lines[i];
      // Keep the lower half of each wrapped quote line highlighted.
      final band = Rect.fromLTRB(l.left - 2, l.top + l.height * 0.45, l.right + 2, l.bottom - l.height * 0.1);
      canvas.drawRect(band, Paint()..color = CueColors.limeSoft);
    }
    tp.dispose();
  }

  @override
  bool shouldRepaint(_LinesPainter old) => old.text != text || old.from != from || old.width != width || old.scaler != scaler || old.seed != seed;
}
