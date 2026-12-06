import 'dart:convert';

import 'package:file_picker/file_picker.dart';

import '../../domain/script.dart';

final _forbidden = RegExp(r'[\\/:*?"<>|]');

/// Trimmed file name with `.txt` added when missing. Throws [FormatException]
/// for a blank name or one with `\ / : * ? " < > |`.
String exportFileName(String input) {
  final name = input.trim();
  if (name.isEmpty) throw const FormatException('파일 이름을 입력해 주세요.');
  if (_forbidden.hasMatch(name)) throw const FormatException(r'파일 이름에 \ / : * ? " < > | 는 쓸 수 없어요.');
  return name.toLowerCase().endsWith('.txt') ? name : '$name.txt';
}

/// The original text, one paragraph per line. Highlights and memos are not included.
String exportText(Script script) => script.paragraphs.map((p) => p.text).join('\n');

/// Opens the system save dialog. Returns false when the user cancelled.
Future<bool> saveScriptText(Script script, String fileName) async {
  final uri = await FilePicker.saveFile(fileName: fileName, bytes: utf8.encode(exportText(script)), mimeType: 'text/plain');
  return uri != null;
}
