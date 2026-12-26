import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:google_mlkit_text_recognition/google_mlkit_text_recognition.dart';
import 'package:pdfrx/pdfrx.dart';

import 'extractor.dart';
import 'layout.dart';
import 'pdf.dart';
import 'paddle_ocr.dart';

/// On-device Korean text recognition (ML Kit) for photos of paper scripts. Nothing leaves the phone. Each text block becomes one
/// paragraph, its wrapped lines joined with a space.
Future<List<String>> readImageText(
  Stream<Uint8List> images, {
  void Function(int done)? onProgress,
}) =>
    _withRecognizer((read) async {
      final out = <String>[];
      var done = 0;
      await for (final image in images) {
        checkSize(image);
        out.addAll(_blocks(await read(image)));
        onProgress?.call(++done);
      }
      return out;
    });

List<String> _blocks(RecognizedText text) => [
  for (final b in text.blocks)
    if (b.lines.map((l) => l.text.trim()).where((t) => t.isNotEmpty).join(' ')
        case final p when p.isNotEmpty)
      p,
];

const _ocrLongSide = 1600;

/// Scan pages are rendered at 1600px on the long side and recognised locally
/// with PP-OCRv5. Pages with a usable text layer keep their original positions.
/// Unreadable pages are reported individually so the rest can be imported.
Future<List<String>> readPdfText(
  Uint8List bytes, {
  void Function(int pageNumber)? onMissed,
  void Function(int done, int total)? onProgress,
}) async {
  await pdfrxFlutterInitialize();
  final doc = await PdfDocument.openData(bytes);
  try {
    final out = <List<Row>>[];
    var missed = 0;
    for (final (done, page) in doc.pages.indexed) {
      onProgress?.call(done, doc.pages.length);
      final raw = await (page.isLoaded ? page : await page.ensureLoaded())
          .loadText();
      if (raw != null && !looksScanned(raw.fullText)) {
        out.add(pdfRows(raw, page.width, page.height));
        continue;
      }
      try {
        final timer = Stopwatch()..start();
        final scale =
            _ocrLongSide /
            (page.width > page.height ? page.width : page.height);
        final image = await page.renderForDisplay(
          fullWidth: page.width * scale,
          fullHeight: page.height * scale,
          backgroundColor: 0xFFFFFFFF,
        );
        if (image == null) throw StateError('page did not render');
        final width = image.width, height = image.height;
        final ByteData? rgba;
        try {
          rgba = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
        } finally {
          image.dispose();
        }
        if (rgba == null) throw StateError('page did not decode');
        final rows = await paddleRows(
          rgba.buffer.asUint8List(rgba.offsetInBytes, rgba.lengthInBytes),
          width,
          height,
        );
        if (kDebugMode) {
          debugPrint(
            'PaddleOCR page ${page.pageNumber}: ${timer.elapsedMilliseconds}ms, ${rows.length} rows',
          );
        }
        if (rows.isEmpty) throw StateError('no text on page');
        out.add(rows);
      } catch (error, stack) {
        assert(() {
          debugPrint('PaddleOCR page ${page.pageNumber}: $error\n$stack');
          return true;
        }());
        missed++;
        onMissed?.call(page.pageNumber);
      }
    }
    onProgress?.call(doc.pages.length, doc.pages.length);
    if (out.isEmpty && missed > 0) {
      throw const ExtractionException(ExtractionFailure.recognitionFailed);
    }
    return laidOutPages(out);
  } finally {
    await doc.dispose();
  }
}

/// Runs [body] with a reader that recognises the text of one image.
Future<T> _withRecognizer<T>(
  Future<T> Function(Future<RecognizedText> Function(Uint8List image) read)
  body,
) async {
  final recognizer = TextRecognizer(script: TextRecognitionScript.korean);
  final dir = await Directory.systemTemp.createTemp('cue_ocr');
  var n = 0;
  try {
    return await body((image) async {
      final file = File('${dir.path}/${n++}.img');
      await file.writeAsBytes(image);
      final text = await recognizer.processImage(
        InputImage.fromFilePath(file.path),
      );
      await file.delete();
      return text;
    });
  } finally {
    await recognizer.close();
    await dir.delete(recursive: true);
  }
}
