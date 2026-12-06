import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:google_mlkit_text_recognition/google_mlkit_text_recognition.dart';
import 'package:pdfrx/pdfrx.dart';

import 'pdf.dart';

/// On-device Korean text recognition (ML Kit) for scanned PDFs and photos of
/// paper scripts. Nothing leaves the phone. Each text block becomes one
/// paragraph, its wrapped lines joined with a space.
Future<List<String>> readImageText(List<Uint8List> images) => _withRecognizer((read) async {
  final out = <String>[];
  for (final image in images) {
    out.addAll(await read(image));
  }
  return out;
});

/// A PDF with scanned pages, page by page in order: pages with a text layer
/// give their text, near-empty ones are rendered at twice their size on white
/// and read like a photo. Only one page image is held at a time.
Future<List<String>> readPdfText(Uint8List bytes) async {
  await pdfrxFlutterInitialize();
  final doc = await PdfDocument.openData(bytes);
  try {
    return await _withRecognizer((read) async {
      final out = <String>[];
      for (final page in doc.pages) {
        final text = await page.loadSearchText(ensureLoaded: true) ?? '';
        if (!looksScanned(text)) {
          out.add(text);
          continue;
        }
        final image = await page.renderForDisplay(fullWidth: page.width * 2, fullHeight: page.height * 2, backgroundColor: 0xFFFFFFFF);
        if (image == null) continue;
        final ByteData? png;
        try {
          png = await image.toByteData(format: ui.ImageByteFormat.png);
        } finally {
          image.dispose();
        }
        if (png != null) out.addAll(await read(png.buffer.asUint8List()));
      }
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
