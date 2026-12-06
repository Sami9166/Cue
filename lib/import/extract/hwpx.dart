import 'dart:typed_data';

import 'extractor.dart';
import 'paragraphs.dart';
import 'xml_paragraphs.dart';

class HwpxExtractor implements TextExtractor {
  static final _section = RegExp(r'^Contents/section(\d+)\.xml$');

  @override
  Future<List<String>> extract(Uint8List bytes) async {
    checkSize(bytes);
    final zip = openZip(bytes);
    final sections = zip.files.where((f) => _section.hasMatch(f.name)).toList()
      ..sort((a, b) => int.parse(_section.firstMatch(a.name)!.group(1)!).compareTo(int.parse(_section.firstMatch(b.name)!.group(1)!)));
    if (sections.isEmpty) throw const ExtractionException(ExtractionFailure.corrupt);
    final texts = <String>[];
    for (final s in sections) {
      texts.addAll(
        paragraphTexts(
          parseXml(s),
          isParagraph: (e) => e.name.local == 'p' && e.name.prefix == 'hp',
          isText: (e) => e.name.local == 't' && e.name.prefix == 'hp',
          inlineBreak: (e) => e.name.prefix != 'hp'
              ? null
              : switch (e.name.local) {
                  'lineBreak' => '\n',
                  'tab' => '\t',
                  _ => null,
                },
        ),
      );
    }
    return nonEmpty(splitParagraphs(texts));
  }
}
