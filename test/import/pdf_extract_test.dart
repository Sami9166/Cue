import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:cue/import/extract/extractor.dart';
import 'package:cue/import/extract/pdf.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pdfrx/pdfrx.dart' show pdfrxInitialize;

/// Minimal PDF with one page per entry; an empty entry is a page without text.
Uint8List pdf(List<String> pages) {
  final objs = <String>[
    '<< /Type /Catalog /Pages 2 0 R >>',
    '<< /Type /Pages /Kids [${[for (var i = 0; i < pages.length; i++) '${4 + i * 2} 0 R'].join(' ')}] /Count ${pages.length} >>',
    '<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>',
  ];
  for (var i = 0; i < pages.length; i++) {
    final lines = pages[i].split('\n');
    final ops = pages[i].isEmpty ? '' : 'BT /F1 12 Tf 72 720 Td 14 TL ${[for (final l in lines) '($l) Tj T*'].join(' ')} ET';
    objs.add('<< /Type /Page /Parent 2 0 R /MediaBox [0 0 612 792] /Resources << /Font << /F1 3 0 R >> >> /Contents ${5 + i * 2} 0 R >>');
    objs.add('<< /Length ${ops.length} >>\nstream\n$ops\nendstream');
  }
  final b = StringBuffer('%PDF-1.4\n');
  final offsets = <int>[];
  for (var i = 0; i < objs.length; i++) {
    offsets.add(b.length);
    b.write('${i + 1} 0 obj\n${objs[i]}\nendobj\n');
  }
  final xref = b.length;
  b.write('xref\n0 ${objs.length + 1}\n0000000000 65535 f \n');
  for (final o in offsets) {
    b.write('${o.toString().padLeft(10, '0')} 00000 n \n');
  }
  b.write('trailer\n<< /Size ${objs.length + 1} /Root 1 0 R >>\nstartxref\n$xref\n%%EOF\n');
  return Uint8List.fromList(latin1.encode(b.toString()));
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('text PDF keeps page order, one line per paragraph', () async {
    final paras = await PdfExtractor(initialize: () => pdfrxInitialize(tmpPath: Directory.systemTemp.path)).extract(pdf(['S#1. Studio\nSEOYUN: Hi.', 'S#2. Main Hall']));
    expect(paras, ['S#1. Studio', 'SEOYUN: Hi.', 'S#2. Main Hall']);
  });

  test('PDF without any text is reported as scanned', () async {
    await expectLater(
      PdfExtractor(initialize: () => pdfrxInitialize(tmpPath: Directory.systemTemp.path)).extract(pdf(['', ''])),
      throwsA(isA<ExtractionException>().having((e) => e.reason, 'reason', ExtractionFailure.scannedPdf)),
    );
  });

  test('a near-empty page among text pages is reported as scanned', () async {
    await expectLater(
      PdfExtractor(initialize: () => pdfrxInitialize(tmpPath: Directory.systemTemp.path)).extract(pdf(['S#1. Studio\nSEOYUN: Hi.', '3'])),
      throwsA(isA<ExtractionException>().having((e) => e.reason, 'reason', ExtractionFailure.scannedPdf)),
    );
  });
}
