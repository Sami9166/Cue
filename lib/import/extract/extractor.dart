import 'dart:typed_data';

import 'docx.dart';
import 'hwp.dart';
import 'hwpx.dart';
import 'pdf.dart';
import 'txt.dart';

enum ExtractionFailure { tooLarge, corrupt, empty, scannedPdf, notUtf8, encrypted, unsupported, recognitionFailed, missingSource }

class ExtractionException implements Exception {
  const ExtractionException(this.reason, [this.detail]);
  final ExtractionFailure reason;
  final String? detail;
  @override
  String toString() => 'ExtractionException(${reason.name}${detail == null ? '' : ': $detail'})';
}

const maxImportBytes = 20 * 1024 * 1024;

/// Reads a file's bytes on the device and returns its paragraphs in order.
abstract interface class TextExtractor {
  Future<List<String>> extract(Uint8List bytes);
}

TextExtractor? extractorFor(String fileName) {
  final dot = fileName.lastIndexOf('.');
  if (dot < 0) return null;
  return switch (fileName.substring(dot + 1).toLowerCase()) {
    'txt' => TxtExtractor(),
    'docx' => DocxExtractor(),
    'hwpx' => HwpxExtractor(),
    'hwp' => HwpExtractor(),
    'pdf' => PdfExtractor(),
    _ => null,
  };
}

void checkSize(Uint8List bytes) {
  if (bytes.length > maxImportBytes) throw const ExtractionException(ExtractionFailure.tooLarge);
}

List<String> nonEmpty(List<String> paragraphs) {
  if (paragraphs.isEmpty) throw const ExtractionException(ExtractionFailure.empty);
  return paragraphs;
}
