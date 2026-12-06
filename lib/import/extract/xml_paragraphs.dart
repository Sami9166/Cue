import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:xml/xml.dart';

import 'extractor.dart';

Archive openZip(Uint8List bytes) {
  try {
    return ZipDecoder().decodeBytes(bytes);
  } catch (_) {
    throw const ExtractionException(ExtractionFailure.corrupt);
  }
}

XmlDocument parseXml(ArchiveFile f) {
  try {
    return XmlDocument.parse(utf8.decode(f.content as List<int>));
  } catch (_) {
    throw const ExtractionException(ExtractionFailure.corrupt);
  }
}

/// Collects text of every paragraph element in document order. Text inside a
/// nested paragraph (e.g. a table cell) belongs to that nested paragraph, so
/// table cells come out as their own paragraphs.
List<String> paragraphTexts(XmlDocument doc, {required bool Function(XmlElement) isParagraph, required bool Function(XmlElement) isText, required String? Function(XmlElement) inlineBreak}) {
  final out = <String>[];
  for (final p in doc.descendants.whereType<XmlElement>().where(isParagraph)) {
    final b = StringBuffer();
    void walk(XmlNode n, bool inText) {
      for (final c in n.children) {
        if (c is XmlElement) {
          if (isParagraph(c)) continue; // nested paragraph: emitted separately
          final br = inlineBreak(c);
          if (br != null) {
            b.write(br);
          } else {
            walk(c, inText || isText(c));
          }
        } else if (inText && (c is XmlText || c is XmlCDATA)) {
          b.write(c.value);
        }
      }
    }

    walk(p, false);
    out.add(b.toString());
  }
  return out;
}
