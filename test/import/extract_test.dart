import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:cue/import/extract/hwpx.dart';
import 'package:flutter_test/flutter_test.dart';

Uint8List zip(Map<String, String> files) {
  final a = Archive();
  files.forEach((name, content) {
    final bytes = utf8.encode(content);
    a.addFile(ArchiveFile(name, bytes.length, bytes));
  });
  return Uint8List.fromList(ZipEncoder().encode(a));
}

String hwpxSection(String inner) =>
    '<?xml version="1.0" encoding="UTF-8"?><hs:sec xmlns:hs="http://www.hancom.co.kr/hwpml/2011/section" xmlns:hp="http://www.hancom.co.kr/hwpml/2011/paragraph">$inner</hs:sec>';

void main() {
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
  });
}
