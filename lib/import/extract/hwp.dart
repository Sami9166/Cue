import 'dart:typed_data';

import 'package:flutter_rhwp/flutter_rhwp.dart';

import 'extractor.dart';
import 'hwpx.dart';

/// HWP → HWPX with flutter_rhwp, then the HWPX reader (design 5.1). rhwp's
/// extractText() splits by screen line and repeats lines at page breaks, so it is not used.
class HwpExtractor implements TextExtractor {
  static final _encrypted = RegExp(r'password|encrypt|암호', caseSensitive: false);

  @override
  Future<List<String>> extract(Uint8List bytes) async => HwpxExtractor().extract(await convert(bytes));

  static Future<Uint8List> convert(Uint8List bytes) async {
    checkSize(bytes);
    final Uint8List hwpx;
    try {
      final doc = await Rhwp.open(bytes, fileName: 'import.hwp');
      try {
        hwpx = await doc.export(RhwpExportFormat.hwpx);
      } finally {
        await doc.close();
      }
    } on RhwpUnsupportedPlatformException {
      throw const ExtractionException(ExtractionFailure.unsupported);
    } catch (e) {
      throw ExtractionException(_encrypted.hasMatch('$e') ? ExtractionFailure.encrypted : ExtractionFailure.corrupt, '$e');
    }
    return hwpx;
  }
}
