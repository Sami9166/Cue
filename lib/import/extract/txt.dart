import 'dart:convert';
import 'dart:typed_data';

import 'extractor.dart';
import 'paragraphs.dart';

class TxtExtractor implements TextExtractor {
  @override
  Future<List<String>> extract(Uint8List bytes) async {
    checkSize(bytes);
    final start = bytes.length >= 3 && bytes[0] == 0xEF && bytes[1] == 0xBB && bytes[2] == 0xBF ? 3 : 0;
    final String text;
    try {
      text = utf8.decode(bytes.sublist(start));
    } on FormatException {
      throw const ExtractionException(ExtractionFailure.notUtf8);
    }
    return nonEmpty(splitParagraphs([text]));
  }
}
