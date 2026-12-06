import 'dart:typed_data';

import 'extractor.dart';
import 'paragraphs.dart';
import 'xml_paragraphs.dart';

class DocxExtractor implements TextExtractor {
  @override
  Future<List<String>> extract(Uint8List bytes) async {
    checkSize(bytes);
    final zip = openZip(bytes);
    final f = zip.findFile('word/document.xml') ?? (throw const ExtractionException(ExtractionFailure.corrupt));
    final texts = paragraphTexts(
      parseXml(f),
      isParagraph: (e) => e.name.local == 'p' && e.name.prefix == 'w',
      isText: (e) => e.name.local == 't' && e.name.prefix == 'w',
      inlineBreak: (e) => e.name.prefix != 'w'
          ? null
          : switch (e.name.local) {
              'br' || 'cr' => '\n',
              'tab' => '\t',
              _ => null,
            },
    );
    return nonEmpty(splitParagraphs(texts));
  }
}
