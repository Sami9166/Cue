import 'dart:typed_data';

import 'package:pdfrx/pdfrx.dart';

import 'extractor.dart';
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
      final pages = <String>[];
      for (final page in doc.pages) {
        pages.add(await page.loadSearchText(ensureLoaded: true) ?? '');
      }
      if (pages.any(looksScanned)) throw const ExtractionException(ExtractionFailure.scannedPdf);
      return split == null ? splitParagraphs(pages) : await split!(pages);
    } finally {
      await doc.dispose();
    }
  }
}
