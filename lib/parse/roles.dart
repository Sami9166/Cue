import '../domain/script.dart';
import 'script_parser.dart';
import 'speaker_guess.dart';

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

  /// Where what [speaker] says starts. A line with no mark the rules know
  /// starts after the name it opens with ("지아 - 정말?", speaker_guess.dart).
  int spokenFrom(String? speaker) {
    if (speaker == null || speakerOverride != null || speakerMark(text) != null) return dialogueStart;
    for (final c in candidates(text)) {
      if (c.name.replaceAll(' ', '') == speaker.replaceAll(' ', '')) return c.start;
    }
    return 0;
  }
}

// A line ending like this finishes what was said; anything else wrapped.
final _said = RegExp(r'[.?!…~)\]」』"”’/\-–—]$');
final _endsLikeNarration = RegExp(r'다\.?$');

/// Only named dialogue is returned. A separate name belongs to the next
/// spoken paragraph in the same scene. An unmarked line right after dialogue
/// keeps that speaker when the dialogue stopped mid-sentence (a wrapped PDF
/// line) or the line is tab-indented (`이름<tab>대사` scripts). Corrections
/// never rewrite the text.
Map<String, String> resolvedSpeakers(
  List<Paragraph> paragraphs, {
  Set<String> sceneStarts = const {},
}) {
  final names = <String, String>{};
  final marks = <String, int>{};
  final found = [for (final p in paragraphs) speakerMark(p.text)];
  for (final m in found) {
    if (m != null) marks[m.name] = (marks[m.name] ?? 0) + 1;
  }
  // The way names are set off that most recurring names use is the script's
  // format; another way counts only where a scene uses it for its own cast
  // (a cover page's "연락처:", a place line in a tab script).
  final scene = <int>[];
  for (var i = 0, k = 0; i < paragraphs.length; i++) {
    if (i > 0 && sceneStarts.contains(paragraphs[i].id)) k++;
    scene.add(k);
  }
  final kinds = <MarkKind, int>{};
  final local = <(int, MarkKind), int>{};
  for (var i = 0; i < found.length; i++) {
    final m = found[i];
    if (m == null || marks[m.name]! < 2) continue;
    kinds[m.kind] = (kinds[m.kind] ?? 0) + 1;
    local[(scene[i], m.kind)] = (local[(scene[i], m.kind)] ?? 0) + 1;
  }
  final main = kinds.values.fold(0, (a, b) => a > b ? a : b);
  final usual = {for (final e in kinds.entries) if (e.value == main) e.key};
  final regulars = <String, int>{};
  for (final m in found) {
    if (m != null && usual.contains(m.kind)) regulars[m.name] = (regulars[m.name] ?? 0) + 1;
  }
  bool fits(int i) {
    final m = found[i]!;
    // A name alone on its line stays: scans part a name column from its dialogue.
    return m.kind == MarkKind.alone ||
        (kinds[m.kind] ?? 0) * 10 >= main || (local[(scene[i], m.kind)] ?? 0) >= 3 || (regulars[m.name] ?? 0) >= 2;
  }
  // A scene set out in no format the rules know ("지아 정말?") is read by the
  // model trained on such scenes (speaker_guess.dart).
  final guessed = <int, String>{};
  final read = <int>{};
  final byScene = <int, List<int>>{};
  for (var i = 0; i < paragraphs.length; i++) {
    (byScene[scene[i]] ??= []).add(i);
  }
  for (final ids in byScene.values) {
    if (ids.where((i) => found[i] != null).length >= 2) continue;
    final asked = [
      for (final i in ids)
        found[i] == null && paragraphs[i].speakerOverride == null ? paragraphs[i].text : null,
    ];
    for (final e in guessedSpeakers(asked).entries) {
      guessed[ids[e.key]] = e.value.name;
      read.add(scene[ids.first]);
    }
  }
  final cast = [
    for (final e in marks.entries)
      if (e.value >= 3) RegExp.escape(e.key),
  ];
  // Narration is written about the cast: "종현이 걸어온다", "윤영화, 스위치를
  // 누른다", "…바라보는 희준."
  final narration = cast.isEmpty
      ? null
      : RegExp('^(?:${cast.join('|')})[이가은는과와도의,]|는 (?:${cast.join('|')})[.,]');
  // voice: the scene's last speaker, which a tab-led line after narration goes back to.
  String? pending, last, voice;
  var open = false, labelled = false;
  for (var i = 0; i < paragraphs.length; i++) {
    final p = paragraphs[i];
    if (sceneStarts.contains(p.id)) pending = last = voice = null;
    final mark = found[i] != null && fits(i) ? found[i] : null;
    // A line set off another way is something else (a cover page's "연락처:").
    if (found[i] != null && mark == null) {
      pending = last = null;
      open = false;
    }
    if (p.isSpeakerLabel) {
      final afterLabel = labelled;
      labelled = true;
      if (mark == null) continue;
      // Two names in a row: the second is what the first one says ("종현아").
      if (afterLabel && pending != null && marks[mark.name]! < 3) {
        names[p.id] = last = voice = pending;
        pending = null;
        labelled = false;
        open = false;
        continue;
      }
      pending = mark.name;
      last = null;
      continue;
    }
    labelled = false;
    final t = p.text.trim();
    final narrates = narration?.hasMatch(t) ?? false;
    // Wrapped dialogue can end like narration ("…않습니다.").
    final wrapped = open && last != null && !narrates && _endsLikeNarration.hasMatch(t);
    if (p.isDirection && !guessed.containsKey(i) && (p.speakerOverride != null || !wrapped)) {
      if (p.speakerOverride != null && !readsAsDirection(p.text))
        pending = null;
      last = null;
      continue;
    }
    final tabbed = p.text.startsWith('\t');
    // Whole paragraphs in the model's scenes: nothing wraps into the next.
    final continues = last != null && !read.contains(scene[i]) && ((open && !narrates) || tabbed);
    final name = p.speakerOverride ??
        mark?.name ??
        guessed[i] ??
        pending ??
        (continues ? last : null) ??
        (tabbed ? voice : null);
    if (name != null) names[p.id] = name;
    pending = null;
    last = name;
    if (name != null) voice = name;
    // Tab-laid-out scripts indent every continuation, so only untabbed text wraps.
    open = !p.text.contains('\t') && !_said.hasMatch(p.text.trimRight());
  }
  // "단추 구멍" and "단추구멍" are one role; keep the spelling used most.
  final uses = <String, int>{};
  for (final n in names.values) {
    uses[n] = (uses[n] ?? 0) + 1;
  }
  final spelling = <String, String>{};
  for (final n in uses.keys) {
    final key = n.replaceAll(' ', '');
    final best = spelling[key];
    if (best == null || uses[n]! > uses[best]!) spelling[key] = n;
  }
  return names.map((id, n) => MapEntry(id, spelling[n.replaceAll(' ', '')]!));
}

Map<String, String> scriptSpeakers(Script script) => resolvedSpeakers(
  script.paragraphs,
  sceneStarts: {for (final scene in script.scenes) scene.startParagraphId},
);
