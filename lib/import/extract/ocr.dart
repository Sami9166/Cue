import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:google_mlkit_text_recognition/google_mlkit_text_recognition.dart';
import 'package:pdfrx/pdfrx.dart';

import 'extractor.dart';
import 'layout.dart';
import 'pdf.dart';

/// On-device Korean text recognition (ML Kit) for scanned PDFs and photos of
/// paper scripts. Nothing leaves the phone. Each text block becomes one
/// paragraph, its wrapped lines joined with a space.
Future<List<String>> readImageText(Stream<Uint8List> images) => _withRecognizer((read) async {
  final out = <String>[];
  await for (final image in images) {
    checkSize(image);
    out.addAll(_blocks(await read(image)));
  }
  return out;
});

List<String> _blocks(RecognizedText text) => [
  for (final b in text.blocks)
    if (b.lines.map((l) => l.text.trim()).where((t) => t.isNotEmpty).join(' ') case final p when p.isNotEmpty) p,
];

/// Recognised lines as page rows, in widths of the [width]-pixel image.
List<Row> _rows(RecognizedText text, double width) => sortedRows([
  for (final b in text.blocks)
    for (final l in b.lines)
      if (l.elements.isNotEmpty) _row(l, width),
]);

Row _row(TextLine line, double width) {
  // A line box runs taller than its glyphs.
  final h = line.boundingBox.height * .8;
  final runs = <Run>[];
  var words = <TextElement>[line.elements.first];
  void end() => runs.add((
        text: words.map((w) => w.text).join(' '),
        left: words.first.boundingBox.left / width,
        right: words.last.boundingBox.right / width,
      ));
  for (final w in line.elements.skip(1)) {
    if (w.boundingBox.left - words.last.boundingBox.right > h * 1.5) {
      end();
      words = [w];
    } else {
      words.add(w);
    }
  }
  end();
  return Row(sortedRuns(runs), line.boundingBox.top / width, h / width);
}

/// Long side of a scanned page image. On A4, 10pt text comes out about 24px
/// tall, which ML Kit reads well; large pages stay this size, so memory
/// stays bounded.
const _ocrLongSide = 2000;

/// A PDF with scanned pages, page by page in order: pages with a text layer
/// give their text, near-empty ones are rendered on white with the long side
/// at [_ocrLongSide] pixels and read like a photo. Only one page image is held at a time.
/// Rows of both are laid out together (extract/layout.dart).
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
      final out = <List<Row>>[];
      var missed = 0;
      for (final page in doc.pages) {
        final raw = await (page.isLoaded ? page : await page.ensureLoaded()).loadText();
        if (raw != null && !looksScanned(raw.fullText)) {
          out.add(pdfRows(raw, page.width, page.height));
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
          final rows = _rows(await read(png.buffer.asUint8List(png.offsetInBytes, png.lengthInBytes)), page.width * scale);
          if (rows.isEmpty) throw StateError('no text on page');
          out.add(rows);
        } catch (_) {
          missed++;
          onMissed?.call(page.pageNumber);
        }
      }
      if (out.isEmpty && missed > 0) throw const ExtractionException(ExtractionFailure.recognitionFailed);
      return laidOutPages(out);
    });
  } finally {
    await doc.dispose();
  }
}

/// Runs [body] with a reader that recognises the text of one image.
Future<T> _withRecognizer<T>(Future<T> Function(Future<RecognizedText> Function(Uint8List image) read) body) async {
  final recognizer = TextRecognizer(script: TextRecognitionScript.korean);
  final dir = await Directory.systemTemp.createTemp('cue_ocr');
  var n = 0;
  try {
    return await body((image) async {
      final file = File('${dir.path}/${n++}.img');
      await file.writeAsBytes(image);
      final text = await recognizer.processImage(InputImage.fromFilePath(file.path));
      await file.delete();
      return text;
    });
  } finally {
    await recognizer.close();
    await dir.delete(recursive: true);
  }
}
