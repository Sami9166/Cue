import 'dart:ui' as ui;

import 'package:cue/import/extract/paddle_ocr.dart';
import 'package:flutter/painting.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('PP-OCRv5 reads Korean text and returns page positions', (
    tester,
  ) async {
    const width = 800, height = 320;
    final recorder = ui.PictureRecorder();
    final canvas = ui.Canvas(recorder);
    canvas.drawColor(const ui.Color(0xffffffff), ui.BlendMode.src);
    final text = TextPainter(
      text: const TextSpan(
        text: '민호 안녕하세요',
        style: TextStyle(
          color: ui.Color(0xff000000),
          fontFamily: 'CueSans',
          fontSize: 44,
        ),
      ),
      textDirection: ui.TextDirection.ltr,
    )..layout();
    text.paint(canvas, const ui.Offset(40, 80));
    final picture = recorder.endRecording();
    final image = await picture.toImage(width, height);
    final data = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
    image.dispose();
    picture.dispose();
    final rows = await paddleRows(
      data!.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes),
      width,
      height,
    );
    final result = rows.map((r) => r.text).join(' ');
    expect(result, contains('안녕하세요'));
    expect(rows.first.left, inInclusiveRange(0.0, 1.0));
    expect(rows.first.top, inInclusiveRange(0.0, height / width));
  }, timeout: const Timeout(Duration(minutes: 3)));
}
