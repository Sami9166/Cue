import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:uuid/uuid.dart';

import '../../domain/annotation.dart';

/// Leaves controls such as a memo button usable while a pen is active.
class InkDrawingExcluded extends StatelessWidget {
  const InkDrawingExcluded({super.key, required this.child});
  final Widget child;

  static const _marker = 'cue.ink.excluded';

  @override
  Widget build(BuildContext context) =>
      MetaData(metaData: _marker, child: child);
}

/// Ink is anchored to one paragraph. Both coordinates use the canvas width as
/// their unit so a uniform scale keeps text and ink aligned.
///
/// The caller supplies a fixed text layout and scales the full document when
/// zooming. Touch remains available to the enclosing scroll view.
class InkCanvas extends StatefulWidget {
  const InkCanvas({
    super.key,
    required this.scriptId,
    required this.paragraphId,
    required this.strokes,
    required this.child,
    required this.onAdd,
    required this.onErase,
    required this.canvasWidth,
    this.enabled = false,
    this.erasing = false,
    this.color = const Color(0xFF20221F),
    this.strokeWidth = 2.1,
    this.fontSize = 16.5,
    this.lineSpacing = 1.85,
  });

  final String scriptId;
  final String paragraphId;
  final List<InkStroke> strokes;
  final Widget child;
  final ValueChanged<InkStroke> onAdd;
  final ValueChanged<InkStroke> onErase;
  final double canvasWidth;
  final bool enabled;
  final bool erasing;
  final Color color;
  final double strokeWidth;
  final double fontSize;
  final double lineSpacing;

  @override
  State<InkCanvas> createState() => _InkCanvasState();
}

class _InkCanvasState extends State<InkCanvas> {
  int? _pointer;
  final _points = <InkPoint>[];
  late int _color;
  late double _width;

  @override
  void didUpdateWidget(InkCanvas oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!widget.enabled ||
        widget.erasing != oldWidget.erasing ||
        widget.paragraphId != oldWidget.paragraphId) {
      _pointer = null;
      _points.clear();
    }
  }

  bool _excluded(Offset position) {
    final box = context.findRenderObject()! as RenderBox;
    final result = BoxHitTestResult();
    box.hitTest(result, position: position);
    return result.path.any(
      (entry) =>
          entry.target is RenderMetaData &&
          (entry.target as RenderMetaData).metaData ==
              InkDrawingExcluded._marker,
    );
  }

  InkPoint _point(Offset local) {
    final width = context.size!.width;
    return InkPoint(local.dx / width, local.dy / width);
  }

  void _down(PointerDownEvent event) {
    if (!widget.enabled || _pointer != null || event.buttons != kPrimaryButton)
      return;
    if (event.kind != PointerDeviceKind.stylus &&
        event.kind != PointerDeviceKind.invertedStylus &&
        event.kind != PointerDeviceKind.mouse)
      return;
    if (_excluded(event.localPosition)) return;
    if (widget.erasing || event.kind == PointerDeviceKind.invertedStylus) {
      final width = context.size!.width;
      final hit = inkStrokeAt(widget.strokes, event.localPosition, width);
      if (hit != null) widget.onErase(hit);
      return;
    }
    setState(() {
      _pointer = event.pointer;
      _color = widget.color.toARGB32();
      _width = widget.strokeWidth;
      _points.add(_point(event.localPosition));
    });
  }

  void _move(PointerMoveEvent event) {
    if (event.pointer != _pointer) return;
    setState(() => _points.add(_point(event.localPosition)));
  }

  void _up(PointerUpEvent event) {
    if (event.pointer != _pointer) return;
    _points.add(_point(event.localPosition));
    final stroke = InkStroke(
      id: const Uuid().v4(),
      scriptId: widget.scriptId,
      paragraphId: widget.paragraphId,
      points: List.unmodifiable(_points),
      colorValue: _color,
      width: _width,
      canvasWidth: widget.canvasWidth,
      fontSize: widget.fontSize,
      lineSpacing: widget.lineSpacing,
      createdAt: DateTime.now(),
    );
    setState(() {
      _pointer = null;
      _points.clear();
    });
    widget.onAdd(stroke);
  }

  @override
  Widget build(BuildContext context) => Listener(
    behavior: HitTestBehavior.translucent,
    onPointerDown: _down,
    onPointerMove: _move,
    onPointerUp: _up,
    onPointerCancel: (event) {
      if (event.pointer == _pointer)
        setState(() {
          _pointer = null;
          _points.clear();
        });
    },
    child: CustomPaint(
      foregroundPainter: _InkPainter(
        widget.strokes,
        List.of(_points),
        _points.isEmpty ? widget.color.toARGB32() : _color,
        _points.isEmpty ? widget.strokeWidth : _width,
        widget.canvasWidth,
      ),
      child: widget.child,
    ),
  );
}

/// Returns only a stroke whose painted path lies near the supplied point.
/// Empty page space never matches another annotation on the same text line.
InkStroke? inkStrokeAt(
  List<InkStroke> strokes,
  Offset point,
  double canvasWidth, {
  double tolerance = 7,
}) {
  for (final stroke in strokes.reversed) {
    final radius =
        tolerance + stroke.width * canvasWidth / stroke.canvasWidth / 2;
    final points = stroke.points
        .map((p) => Offset(p.x * canvasWidth, p.y * canvasWidth))
        .toList();
    for (var i = 0; i < points.length; i++) {
      final a = points[i];
      final b = points[math.min(i + 1, points.length - 1)];
      final delta = b - a;
      final t = delta.distanceSquared == 0
          ? 0.0
          : (((point - a).dx * delta.dx + (point - a).dy * delta.dy) /
                    delta.distanceSquared)
                .clamp(0.0, 1.0);
      if ((point - (a + delta * t)).distance <= radius) return stroke;
    }
  }
  return null;
}

class _InkPainter extends CustomPainter {
  const _InkPainter(
    this.strokes,
    this.pending,
    this.pendingColor,
    this.pendingWidth,
    this.canonicalWidth,
  );
  final List<InkStroke> strokes;
  final List<InkPoint> pending;
  final int pendingColor;
  final double pendingWidth;
  final double canonicalWidth;

  void _draw(
    Canvas canvas,
    Size size,
    List<InkPoint> points,
    int color,
    double width,
    double sourceWidth,
  ) {
    if (points.isEmpty) return;
    final paint = Paint()
      ..color = Color(color)
      ..strokeWidth = width * size.width / sourceWidth
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round
      ..style = PaintingStyle.stroke;
    final path = Path()
      ..moveTo(points.first.x * size.width, points.first.y * size.width);
    for (final point in points.skip(1)) {
      path.lineTo(point.x * size.width, point.y * size.width);
    }
    if (points.length == 1 ||
        points.every((p) => p.x == points.first.x && p.y == points.first.y)) {
      canvas.drawCircle(
        Offset(points.first.x * size.width, points.first.y * size.width),
        paint.strokeWidth / 2,
        paint..style = PaintingStyle.fill,
      );
    } else {
      canvas.drawPath(path, paint);
    }
  }

  @override
  void paint(Canvas canvas, Size size) {
    for (final stroke in strokes) {
      _draw(
        canvas,
        size,
        stroke.points,
        stroke.colorValue,
        stroke.width,
        stroke.canvasWidth,
      );
    }
    _draw(canvas, size, pending, pendingColor, pendingWidth, canonicalWidth);
  }

  @override
  bool shouldRepaint(_InkPainter oldDelegate) => true;
}
