import 'dart:convert';
import 'dart:typed_data';

import 'package:cue/import/extract/hwp.dart';
import 'package:flutter_rhwp/flutter_rhwp.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';

import 'blank_hwp.dart';

/// A real HWP: rhwp's blank 2010 document with our lines typed in, saved as HWP.
Future<Uint8List> sampleHwp(List<String> lines) async {
  final doc = await Rhwp.open(base64.decode(blankHwpBase64), fileName: 'blank2010.hwp');
  try {
    await doc.insertText(section: 0, paragraph: 0, offset: 0, text: lines.join('\n'));
    return await doc.export(RhwpExportFormat.hwp);
  } finally {
    await doc.close();
  }
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('HwpExtractor returns the paragraphs in order', (t) async {
    final hwp = await sampleHwp(['S#1. 연습실', '서윤: 왔구나.', '유진: 기다렸어?']);
    final paras = await HwpExtractor().extract(hwp);
    expect(paras, containsAllInOrder(['S#1. 연습실', '서윤: 왔구나.', '유진: 기다렸어?']));
  });
}
