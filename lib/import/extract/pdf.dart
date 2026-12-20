import 'dart:math' as math;
import 'dart:typed_data';

import 'package:pdfrx/pdfrx.dart';

import 'extractor.dart';
import 'layout.dart';
import 'paragraphs.dart';

const maxPdfPages = 1000;

/// A page whose text layer has fewer visible characters than this is read as
/// a scanned page; scans often carry a page number or watermark as text.
const _scannedPageChars = 10;

bool looksScanned(String pageText) => pageText.replaceAll(RegExp(r'\s'), '').length < _scannedPageChars;

/// Text layer of each page, in page order (design 5.1). Any near-empty page
/// means scanned pages, which the import queue reads on the phone page by page
/// (extract/ocr.dart readPdfText), keeping the text pages as they are.
class PdfExtractor implements TextExtractor {
  /// Tests on the host pass pdfrx_engine's `pdfrxInitialize`; the app uses the Flutter one.
  PdfExtractor({Future<void> Function()? initialize, this.split}) : _initialize = initialize ?? pdfrxFlutterInitialize;
  final Future<void> Function() _initialize;
  final Future<List<String>> Function(List<String>)? split;

  @override
  Future<List<String>> extract(Uint8List bytes) async {
    checkSize(bytes);
    await _initialize();
    final PdfDocument doc;
    try {
      doc = await PdfDocument.openData(bytes);
    } on PdfPasswordException {
      throw const ExtractionException(ExtractionFailure.encrypted);
    } catch (e) {
      throw ExtractionException(ExtractionFailure.corrupt, '$e');
    }
    try {
      if (doc.pages.length > maxPdfPages) throw const ExtractionException(ExtractionFailure.tooLarge);
      final pages = <List<Row>>[];
      for (final page in doc.pages) {
        final raw = await (page.isLoaded ? page : await page.ensureLoaded()).loadText();
        if (looksScanned(raw?.fullText ?? '')) throw const ExtractionException(ExtractionFailure.scannedPdf);
        pages.add(pdfRows(raw!, page.width, page.height));
      }
      final text = laidOutPages(pages);
      return split == null ? splitParagraphs(text) : await split!(text);
    } finally {
      await doc.dispose();
    }
  }
}

/// The rows of a page's text layer, read from each character's box: a new
/// row starts where the baseline moves or the pen jumps back.
List<Row> pdfRows(PdfPageRawText raw, double width, double height) {
  final t = raw.fullText;
  final rows = <Row>[];
  var runs = <Run>[];
  var text = StringBuffer();
  var runLeft = 0.0, top = 0.0, tall = 0.0;
  PdfRect? prev;
  var prevAt = -1;
  void endRun() {
    runs.add((text: text.toString(), left: runLeft / width, right: prev!.right / width));
    text = StringBuffer();
  }

  for (var j = 0; j < t.length; j++) {
    if (t[j].trim().isEmpty) continue;
    final c = raw.charRects[j];
    final p = prev;
    if (p == null) {
      runLeft = c.left;
      top = c.top;
    } else {
      final between = t.substring(prevAt + 1, j);
      final h = math.max(p.height, c.height);
      if ((c.bottom - p.bottom).abs() >= h * .5 || c.left <= p.left - h) {
        endRun();
        rows.add(Row(sortedRuns(runs), (height - top) / width, tall / width, spaceAfter: between.contains(' ')));
        runs = [];
        tall = 0;
        runLeft = c.left;
        top = c.top;
      } else if (c.left - p.right > h * 1.5) {
        endRun();
        runLeft = c.left;
      } else if (between.isNotEmpty) {
        text.write(' ');
      }
    }
    text.write(t[j]);
    tall = math.max(tall, c.height);
    prev = c;
    prevAt = j;
  }
  if (prev != null) {
    endRun();
    rows.add(Row(sortedRuns(runs), (height - top) / width, tall / width));
  }
  return sortedRows(rows);
}
