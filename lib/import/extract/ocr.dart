import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:google_mlkit_text_recognition/google_mlkit_text_recognition.dart';
import 'package:pdfrx/pdfrx.dart';

import 'extractor.dart';
import 'pdf.dart';

/// On-device Korean text recognition (ML Kit) for scanned PDFs and photos of
/// paper scripts. Nothing leaves the phone. Each text block becomes one
/// paragraph, its wrapped lines joined with a space.
Future<List<String>> readImageText(Stream<Uint8List> images) => _withRecognizer((read) async {
  final out = <String>[];
  await for (final image in images) {
    checkSize(image);
    out.addAll(await read(image));
  }
  return out;
});

/// Long side of a scanned page image. On A4, 10pt text comes out about 24px
/// tall, which ML Kit reads well; large pages stay this size, so memory
/// stays bounded.
const _ocrLongSide = 2000;

/// A PDF with scanned pages, page by page in order: pages with a text layer
/// give their text, near-empty ones are rendered on white with the long side
/// at [_ocrLongSide] pixels and read like a photo. Only one page image is held at a time.
///
/// A scanned page that cannot be rendered or read, or gives no text at all, is
/// skipped and reported to [onMissed] with its page number, so one bad page
/// does not lose the rest.
/// When nothing could be read at all, it fails with recognitionFailed.
Future<List<String>> readPdfText(Uint8List bytes, {void Function(int pageNumber)? onMissed}) async {
  await pdfrxFlutterInitialize();
  final doc = await PdfDocument.openData(bytes);
  try {
    return await _withRecognizer((read) async {
      final out = <String>[];
      var missed = 0;
      for (final page in doc.pages) {
        final text = await page.loadSearchText(ensureLoaded: true) ?? '';
        if (!looksScanned(text)) {
          out.add(text);
          continue;
        }
        try {
          final scale = _ocrLongSide / (page.width > page.height ? page.width : page.height);
          final image = await page.renderForDisplay(fullWidth: page.width * scale, fullHeight: page.height * scale, backgroundColor: 0xFFFFFFFF);
          if (image == null) throw StateError('page did not render');
          final ByteData? png;
          try {
            png = await image.toByteData(format: ui.ImageByteFormat.png);
          } finally {
            image.dispose();
          }
          if (png == null) throw StateError('page did not encode');
          final blocks = await read(png.buffer.asUint8List(png.offsetInBytes, png.lengthInBytes));
          if (blocks.every((b) => b.trim().isEmpty)) throw StateError('no text on page');
          out.addAll(blocks);
        } catch (_) {
          missed++;
          onMissed?.call(page.pageNumber);
        }
      }
      if (out.isEmpty && missed > 0) throw const ExtractionException(ExtractionFailure.recognitionFailed);
      return out;
    });
  } finally {
    await doc.dispose();
  }
}

/// Runs [body] with a reader that turns one image into its text blocks.
Future<List<String>> _withRecognizer(Future<List<String>> Function(Future<List<String>> Function(Uint8List image) read) body) async {
  final recognizer = TextRecognizer(script: TextRecognitionScript.korean);
  final dir = await Directory.systemTemp.createTemp('cue_ocr');
  var n = 0;
  try {
    return await body((image) async {
      final file = File('${dir.path}/${n++}.img');
      await file.writeAsBytes(image);
      final text = await recognizer.processImage(InputImage.fromFilePath(file.path));
      await file.delete();
      return [
        for (final b in text.blocks)
          if (b.lines.map((l) => l.text.trim()).where((t) => t.isNotEmpty).join(' ') case final p when p.isNotEmpty) p,
      ];
    });
  } finally {
    await recognizer.close();
    await dir.delete(recursive: true);
  }
}
