import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:cue/import/extract/extractor.dart';
import 'package:cue/import/extract/hwpx.dart';
import 'package:cue/import/extract/txt.dart';
import 'package:flutter_test/flutter_test.dart';

Uint8List zip(Map<String, String> files) {
  final a = Archive();
  files.forEach((name, content) {
    final bytes = utf8.encode(content);
    a.addFile(ArchiveFile(name, bytes.length, bytes));
  });
  return Uint8List.fromList(ZipEncoder().encode(a));
}

String docxBody(String inner) => '<?xml version="1.0" encoding="UTF-8"?><w:document xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main"><w:body>$inner</w:body></w:document>';

String hwpxSection(String inner) =>
    '<?xml version="1.0" encoding="UTF-8"?><hs:sec xmlns:hs="http://www.hancom.co.kr/hwpml/2011/section" xmlns:hp="http://www.hancom.co.kr/hwpml/2011/paragraph">$inner</hs:sec>';

Matcher failsWith(ExtractionFailure r) => throwsA(isA<ExtractionException>().having((e) => e.reason, 'reason', r));

void main() {
  group('TXT', () {
    test('invalid UTF-8 → notUtf8', () {
      expect(TxtExtractor().extract(Uint8List.fromList([0xB0, 0xA1, 0xFF])), failsWith(ExtractionFailure.notUtf8));
    });
  });

  group('DOCX', () {});

  group('HWPX', () {
    test('sections in numeric order, runs joined, table cells included, inner newline splits', () async {
      final s0 = hwpxSection(
        '<hp:p><hp:run><hp:t>서윤: </hp:t></hp:run><hp:run><hp:t>왔구나.</hp:t></hp:run></hp:p>'
        '<hp:p><hp:run><hp:tbl><hp:tr><hp:tc><hp:subList><hp:p><hp:run><hp:t>표 안 대사</hp:t></hp:run></hp:p></hp:subList></hp:tc></hp:tr></hp:tbl></hp:run></hp:p>',
      );
      final s1 = hwpxSection('<hp:p><hp:run><hp:t>첫 줄\n둘째 줄</hp:t></hp:run></hp:p>');
      final bytes = zip({'Contents/section1.xml': s1, 'Contents/section0.xml': s0, 'mimetype': 'application/hwp+zip'});
      expect(await HwpxExtractor().extract(bytes), ['서윤: 왔구나.', '표 안 대사', '첫 줄', '둘째 줄']);
    });
    test('no section → corrupt; no text → empty; over 20MB → tooLarge', () {
      expect(HwpxExtractor().extract(zip({'mimetype': 'x'})), failsWith(ExtractionFailure.corrupt));
      expect(HwpxExtractor().extract(zip({'Contents/section0.xml': hwpxSection('<hp:p></hp:p>')})), failsWith(ExtractionFailure.empty));
      expect(HwpxExtractor().extract(Uint8List(maxImportBytes + 1)), failsWith(ExtractionFailure.tooLarge));
    });
  });
}
