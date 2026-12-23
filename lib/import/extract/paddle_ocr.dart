import 'dart:convert';
import 'dart:isolate';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/services.dart';

import 'layout.dart';

/// PP-OCRv5 detection and Korean CTC recognition. The image and inference stay
/// on the device. Run image processing off the UI isolate.
Future<List<Row>> paddleRows(Uint8List rgba, int width, int height) async {
  final token = ui.RootIsolateToken.instance;
  if (token == null) throw StateError('PaddleOCR requires the root isolate');
  final keys = await _keys;
  final pixels = TransferableTypedData.fromList([rgba]);
  return Isolate.run(() async {
    BackgroundIsolateBinaryMessenger.ensureInitialized(token);
    return _read(pixels.materialize().asUint8List(), width, height, keys);
  });
}

Future<List<String>>? _keyCache;
// Includes the CTC blank and space, in the order in the model metadata.
Future<List<String>> get _keys => _keyCache ??= rootBundle
    .loadString('assets/ocr/korean_keys.json')
    .then((s) => (jsonDecode(s) as List).cast<String>());

const _channel = MethodChannel('cue/paddleOcr');

Future<Map<String, Object?>> _infer(
  String model,
  Float32List input,
  List<int> shape,
) async {
  final result = await _channel.invokeMapMethod<String, Object?>('run', {
    'model': model,
    'input': input,
    'shape': shape,
  });
  if (result == null) throw StateError('PaddleOCR returned no result');
  return result;
}

double _pixel(
  Uint8List rgba,
  int width,
  int height,
  double x,
  double y,
  int channel,
) {
  x = x.clamp(0.0, width - 1.0);
  y = y.clamp(0.0, height - 1.0);
  final x0 = x.floor(), y0 = y.floor();
  final x1 = math.min(x0 + 1, width - 1), y1 = math.min(y0 + 1, height - 1);
  final dx = x - x0, dy = y - y0;
  final a =
      rgba[(y0 * width + x0) * 4 + channel] * (1 - dx) +
      rgba[(y0 * width + x1) * 4 + channel] * dx;
  final b =
      rgba[(y1 * width + x0) * 4 + channel] * (1 - dx) +
      rgba[(y1 * width + x1) * 4 + channel] * dx;
  return (a * (1 - dy) + b * dy) / 127.5 - 1;
}

Future<List<Row>> _read(
  Uint8List rgba,
  int width,
  int height,
  List<String> keys,
) async {
  if (rgba.length != width * height * 4 || width <= 0 || height <= 0) {
    throw StateError('Invalid image');
  }
  // PP-OCR's detector requires dimensions divisible by 32.
  final dw = math.max(32, (width / 32).round() * 32);
  final dh = math.max(32, (height / 32).round() * 32);
  final input = Float32List(3 * dw * dh);
  for (var y = 0; y < dh; y++) {
    for (var x = 0; x < dw; x++) {
      for (var c = 0; c < 3; c++) {
        // Paddle's OpenCV preprocessing uses BGR.
        input[c * dw * dh + y * dw + x] = _pixel(
          rgba,
          width,
          height,
          (x + .5) * width / dw - .5,
          (y + .5) * height / dh - .5,
          2 - c,
        );
      }
    }
  }
  final detection = await _infer('det', input, [1, 3, dh, dw]);
  final shape = (detection['shape'] as List).cast<int>();
  final map = detection['values'] as Float32List;
  if (shape.length != 4 ||
      shape[2] != dh ||
      shape[3] != dw ||
      map.length != dh * dw) {
    throw StateError('Unexpected detector output');
  }
  final boxes = _boxes(map, dw, dh);
  final rows = <Row>[];
  for (final box in boxes) {
    final contentWidth = math.min(
      2048,
      math.max(1, (48 * box.width / box.height).ceil()),
    );
    final recWidth = math.max(320, ((contentWidth + 7) ~/ 8) * 8);
    final crop = Float32List(3 * 48 * recWidth);
    for (var y = 0; y < 48; y++) {
      for (var x = 0; x < contentWidth; x++) {
        final u = ((x + .5) / contentWidth - .5) * box.width;
        final v = ((y + .5) / 48 - .5) * box.height;
        final px = (box.x + u * box.cos - v * box.sin + .5) * width / dw - .5;
        final py = (box.y + u * box.sin + v * box.cos + .5) * height / dh - .5;
        for (var c = 0; c < 3; c++) {
          crop[c * 48 * recWidth + y * recWidth + x] = _pixel(
            rgba,
            width,
            height,
            px,
            py,
            2 - c,
          );
        }
      }
    }
    final recognition = await _infer('rec', crop, [1, 3, 48, recWidth]);
    final tokens = recognition['tokens'] as Int32List;
    final scores = recognition['scores'] as Float32List;
    final text = StringBuffer();
    var previous = -1, count = 0;
    var confidence = 0.0;
    for (var i = 0; i < tokens.length; i++) {
      final k = tokens[i];
      if (k != 0 && k != previous && k < keys.length && k > 0) {
        text.write(keys[k]);
        confidence += scores[i];
        count++;
      }
      previous = k;
    }
    final line = text.toString().trim();
    if (line.isEmpty || count == 0 || confidence / count < .5) continue;
    final halfX = (box.width * box.cos.abs() + box.height * box.sin.abs()) / 2;
    final halfY = (box.width * box.sin.abs() + box.height * box.cos.abs()) / 2;
    rows.add(
      Row(
        [
          (
            text: line,
            left: ((box.x - halfX) / dw).clamp(0.0, 1.0),
            right: ((box.x + halfX) / dw).clamp(0.0, 1.0),
          ),
        ],
        math.max(0, box.y - halfY) / dw,
        2 * halfY / dw,
      ),
    );
  }
  return sortedRows(rows);
}

class _Box {
  const _Box(this.x, this.y, this.width, this.height, this.cos, this.sin);
  final double x, y, width, height, cos, sin;
}

/// Find connected DB probability regions, estimate their oriented rectangles,
/// score them and expand by the DB unclip distance before recognition.
List<_Box> _boxes(Float32List map, int w, int h) {
  final mask = Uint8List(w * h);
  for (var y = 0; y < h; y++) {
    for (var x = 0; x < w; x++) {
      final i = y * w + x;
      if (map[i] > .3 ||
          (x > 0 && map[i - 1] > .3) ||
          (y > 0 && map[i - w] > .3) ||
          (x > 0 && y > 0 && map[i - w - 1] > .3)) {
        mask[i] = 1;
      }
    }
  }
  final queue = Int32List(w * h);
  final boxes = <_Box>[];
  for (var start = 0; start < mask.length; start++) {
    if (mask[start] == 0) continue;
    var head = 0, tail = 1;
    queue[0] = start;
    mask[start] = 0;
    var sx = 0.0, sy = 0.0, sxx = 0.0, syy = 0.0, sxy = 0.0;
    while (head < tail) {
      final i = queue[head++], x = i % w, y = i ~/ w;
      sx += x;
      sy += y;
      sxx += x * x;
      syy += y * y;
      sxy += x * y;
      for (var yy = math.max(0, y - 1); yy <= math.min(h - 1, y + 1); yy++) {
        for (var xx = math.max(0, x - 1); xx <= math.min(w - 1, x + 1); xx++) {
          final n = yy * w + xx;
          if (mask[n] != 0) {
            mask[n] = 0;
            queue[tail++] = n;
          }
        }
      }
    }
    if (tail < 9) continue;
    final mx = sx / tail, my = sy / tail;
    final angle =
        .5 *
        math.atan2(
          2 * (sxy / tail - mx * my),
          sxx / tail - mx * mx - syy / tail + my * my,
        );
    final c = math.cos(angle), s = math.sin(angle);
    var u0 = double.infinity,
        u1 = double.negativeInfinity,
        v0 = double.infinity,
        v1 = double.negativeInfinity;
    for (var n = 0; n < tail; n++) {
      final x = (queue[n] % w).toDouble(), y = (queue[n] ~/ w).toDouble();
      final u = x * c + y * s, v = -x * s + y * c;
      u0 = math.min(u0, u);
      u1 = math.max(u1, u);
      v0 = math.min(v0, v);
      v1 = math.max(v1, v);
    }
    final bw = u1 - u0, bh = v1 - v0;
    if (bw < 3 || bh < 3) continue;
    final cu = (u0 + u1) / 2, cv = (v0 + v1) / 2;
    final cx = cu * c - cv * s, cy = cu * s + cv * c;
    final rx = (bw * c.abs() + bh * s.abs()) / 2,
        ry = (bw * s.abs() + bh * c.abs()) / 2;
    var score = 0.0, count = 0;
    for (
      var y = math.max(0, (cy - ry).floor());
      y <= math.min(h - 1, (cy + ry).ceil());
      y++
    ) {
      for (
        var x = math.max(0, (cx - rx).floor());
        x <= math.min(w - 1, (cx + rx).ceil());
        x++
      ) {
        final u = x * c + y * s, v = -x * s + y * c;
        if (u >= u0 && u <= u1 && v >= v0 && v <= v1) {
          score += map[y * w + x];
          count++;
        }
      }
    }
    if (count == 0 || score / count < .5) continue;
    final expand = bw * bh * 1.6 / (2 * (bw + bh));
    boxes.add(_Box(cx, cy, bw + 2 * expand, bh + 2 * expand, c, s));
    if (boxes.length >= 1000) break;
  }
  return boxes;
}
