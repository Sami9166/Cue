import '../domain/script.dart';
import 'script_parser.dart';

extension RoleLine on Paragraph {
  bool get isDirection => speakerOverride == null
      ? readsAsDirection(text)
      : speakerOverride!.isEmpty;

  bool get isSpeakerLabel =>
      speakerOverride == null && speakerMark(text)?.end == text.length;

  // A short spoken line can be mistaken for a standalone name. Once
  // assigned manually it must be read in full, not stripped as a label.
  int get dialogueStart {
    final end = speakerMark(text)?.end ?? 0;
    return end == text.length && speakerOverride != null ? 0 : end;
  }
}

/// Only named dialogue is returned. A separate name belongs to the next
/// spoken paragraph in the same scene. Corrections never rewrite the text.
Map<String, String> resolvedSpeakers(
  List<Paragraph> paragraphs, {
  Set<String> sceneStarts = const {},
}) {
  final names = <String, String>{};
  String? pending;
  for (final p in paragraphs) {
    if (sceneStarts.contains(p.id)) pending = null;
    final mark = speakerMark(p.text);
    if (p.isSpeakerLabel) {
      pending = mark!.name;
      continue;
    }
    if (p.isDirection) {
      if (p.speakerOverride != null && !readsAsDirection(p.text))
        pending = null;
      continue;
    }
    final name = p.speakerOverride ?? mark?.name ?? pending;
    if (name != null) names[p.id] = name;
    pending = null;
  }
  return names;
}

Map<String, String> scriptSpeakers(Script script) => resolvedSpeakers(
  script.paragraphs,
  sceneStarts: {for (final scene in script.scenes) scene.startParagraphId},
);
