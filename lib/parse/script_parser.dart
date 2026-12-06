// On-device script reader. No network, no model: it counts what the script
// itself repeats and returns candidates for the person to confirm.
//
//   • Scene starts: lines in a heading style the script uses (S#, #, 씬,
//     막/장, INT./EXT., numbered "1. 장소 / 낮"). The strongest style the
//     script uses wins, so "1." inside a line of dialogue is not a scene.
//   • Cast: words at the start of lines in a speaker form ("이름:", "[이름]",
//     "이름<tab>", "이름(E)", a name alone on its line, ...), counted across
//     the whole script. Seen twice or more in a strong form → likely. Seen
//     once, or only as "이름 대사" with a plain space → possible (left
//     unticked for the person to decide).
//   • Noise: page numbers and running headers from PDFs.
// Who says each line is decided later by assignSpeakers, using only the names
// the person ticked.

class SceneCandidate {
  const SceneCandidate(this.index, this.name, this.style);
  final int index; // paragraph index
  final String name;
  final String style;
}

enum Confidence { likely, possible }

class CastCandidate {
  CastCandidate(this.name);
  final String name;

  /// The exact speaker marks seen, e.g. "지아:", "수아(F)", "[유나]", "JIA".
  final Set<String> labels = {};

  int strong = 0; // ":", brackets, tab, (E) marks, many spaces
  int alone = 0; // the name alone on its line
  int weak = 0; // "이름 대사" with one space
  bool listed = false; // in a 등장인물 list

  int get count => strong + alone + weak;
  Confidence get confidence => (strong + alone >= 2 || (strong + alone >= 1 && listed)) ? Confidence.likely : Confidence.possible;
}

class ParseResult {
  const ParseResult({required this.scenes, required this.cast, required this.noise});
  final List<SceneCandidate> scenes;
  final List<CastCandidate> cast; // likely first, then by count
  final Set<int> noise; // paragraph indexes to drop
}

const _name = r"(?:[가-힣]{1,5}[0-9A-Z]{0,2}(?: [가-힣A-Z0-9]{1,3})?|[A-Z][A-Z0-9.'\-]*(?: [A-Z][A-Z0-9.'\-]*){0,2})";
const _mod = r'(?:\s*\([^)]{1,12}\))?';

final _colon = RegExp('^($_name)($_mod)\\s*[:：]');
final _bracket = RegExp('^[\\[【「]\\s*($_name)\\s*[\\]】」]');
final _tab = RegExp('^($_name)($_mod)\\t');
final _markSpace = RegExp('^($_name)(\\s*\\((?:E|F|N|Na|NA|V\\.?O\\.?|O\\.?S\\.?|O\\.?C\\.?|INS|속으로|전화|소리|목소리|화면)\\))\\s+\\S');
final _spaces = RegExp('^($_name)($_mod) {2,}\\S');
final _alone = RegExp('^($_name)($_mod)\$');
final _weak = RegExp(r'^([가-힣]{2,4}) \S');

final _castHeading = RegExp(r'^(등장\s*인물|인물|CAST|Cast|등장인물\s*:)$');

const _stop = {
  '지문', '씬', '신', '인서트', 'INS', '몽타주', '회상', '플래시백', '플래시컷', '사이', '침묵', '암전', '무대', '효과', '음악',
  '자막', '소리', '전화', '문자', '화면', '컷', '장소', '시간', '배경', '등장인물', '인물', '나레이션', '계속', '끝', '일동',
  '그리고', '그때', '그러자', '다시', '갑자기', '잠시', '한편', '이윽고', '순간', '모두', '같은', '다음',
  'CUT', 'CUT TO', 'FADE', 'FADE IN', 'FADE OUT', 'DISSOLVE', 'IN', 'OUT', 'NA', 'NAR', 'E', 'F', 'N', 'END', 'THE END',
  'CONTINUOUS', 'TITLE', 'SUPER', 'INT', 'EXT', 'V.O.', 'O.S.',
};
// "이름 대사" with one space is weak; skip words that end like Korean verbs or particles.
const _notNameEndings = ['다', '요', '고', '며', '서', '니', '면', '지', '게', '히', '은', '는', '가', '을', '를', '의', '에', '와', '과', '도', '로', '만'];

// ── Scene headings, strongest style first ───────────────────────────────────

class _Style {
  const _Style(this.id, this.re, {this.numbered = false});
  final String id;
  final RegExp re; // group 1: the rest of the heading (its name)
  final bool numbered;
}

final _styles = [
  _Style('S#', RegExp(r'^[Ss]\s*#\s*\d+(?:-\d+)?\s*[.)]?\s*(.*)$')),
  _Style('#', RegExp(r'^#\s*\d+(?:-\d+)?\s*[.)]?\s*(.*)$')),
  _Style('씬', RegExp(r'^(?:씬|신|[Ss]cene)\s*\d+(?:-\d+)?\s*[.):/]?\s*(.*)$')),
  _Style('막장', RegExp(r'^((?:제\s*)?\d+\s*(?:막|장)(?:\s*(?:제\s*)?\d+\s*장)?)\s*$')),
  _Style('INT', RegExp(r'^(?:INT|EXT|INT\./EXT|I/E)\.?\s+(.*)$')),
  _Style('1.', RegExp(r'^\d+(?:-\d+)?\s*[.)]\s+(.+)$'), numbered: true),
  // No number at all (bold headings lose their style as text): "거실 (밤)", "카페 - 낮".
  _Style('장소(시간)', RegExp(r'^([^:：\[\]()]{1,20}?\s*(?:\((?:낮|밤|아침|저녁|새벽|오전|오후|D|N)\)|[-–]\s*(?:낮|밤|아침|저녁|새벽|오전|오후|DAY|NIGHT)))$')),
];

final _placeTime = RegExp(r'(/|\s-\s|\((?:낮|밤|아침|저녁|새벽|오전|오후|D|N|실내|실외)\)|\b(?:낮|밤|아침|저녁|새벽|오전|오후)\b|DAY|NIGHT)');

String _sceneName(String rest, String whole) {
  final n = rest.replaceAll(RegExp(r'\s*/\s*'), ', ').replaceAll(RegExp(r'\.$'), '').trim();
  return n.isEmpty ? whole.trim() : n;
}

List<SceneCandidate> _scenes(List<String> t, Set<int> skip) {
  for (final style in _styles) {
    final found = <SceneCandidate>[];
    var lastNo = -1;
    var increasing = true;
    for (var i = 0; i < t.length; i++) {
      if (skip.contains(i)) continue;
      final m = style.re.firstMatch(t[i]);
      if (m == null) continue;
      if (style.numbered) {
        // "1. 장소 / 낮": short, names a place or time, numbers go up.
        if (t[i].length > 40 || !_placeTime.hasMatch(t[i])) continue;
        final no = int.parse(RegExp(r'^\d+').firstMatch(t[i])!.group(0)!);
        if (no <= lastNo) increasing = false;
        lastNo = no;
      }
      found.add(SceneCandidate(i, _sceneName(m.group(1) ?? '', t[i]), style.id));
    }
    if (found.isEmpty) continue;
    if (style.numbered && (found.length < 2 || !increasing)) continue;
    return found;
  }
  return const [];
}

// ── Noise ───────────────────────────────────────────────────────────────────

Set<int> _noise(List<String> t) {
  final out = <int>{};
  final pageNo = RegExp(r'^[-–—\s]*\d{1,3}[-–—\s]*$|^\d{1,3}\s*/\s*\d{1,3}$|^[Pp](?:age|\.)\s*\d+$');
  final seen = <String, List<int>>{};
  for (var i = 0; i < t.length; i++) {
    if (pageNo.hasMatch(t[i])) out.add(i);
    if (t[i].length <= 30) (seen[t[i]] ??= []).add(i);
  }
  // A short line repeated three times or more with nothing like a speaker mark is a running header.
  for (final e in seen.entries) {
    if (e.value.length >= 3 && !_colon.hasMatch(e.key) && !_alone.hasMatch(e.key) && !_bracket.hasMatch(e.key)) out.addAll(e.value);
  }
  return out;
}

// ── Cast ────────────────────────────────────────────────────────────────────

List<CastCandidate> _cast(List<String> t, Set<int> skip, Set<int> front) {
  final byName = <String, CastCandidate>{};
  CastCandidate c(String name) => byName.putIfAbsent(name, () => CastCandidate(name));
  bool ok(String name) => !_stop.contains(name) && !_stop.contains(name.toUpperCase());

  var inList = false;
  final listed = <String>[];
  for (var i = 0; i < t.length; i++) {
    if (skip.contains(i)) {
      inList = false;
      continue;
    }
    final s = t[i];
    if (_castHeading.hasMatch(s)) {
      inList = true;
      continue;
    }
    // A cast list entry describes someone: "이름 / 역할", "이름(30대)", "이름, 나이".
    if (inList && RegExp(r'[/(,]|\d|세').hasMatch(s) && !_colon.hasMatch(s)) {
      listed.add(s); // checked against real candidates below
      continue;
    }
    inList = false;
    if (front.contains(i)) continue;
    RegExpMatch? m;
    if ((m = _colon.firstMatch(s)) != null && ok(m!.group(1)!)) {
      c(m.group(1)!)
        ..strong += 1
        ..labels.add(s.substring(0, m.end));
    } else if ((m = _bracket.firstMatch(s)) != null && ok(m!.group(1)!)) {
      c(m.group(1)!)
        ..strong += 1
        ..labels.add(s.substring(0, m.end));
    } else if ((m = _tab.firstMatch(s)) != null && ok(m!.group(1)!)) {
      final mod = m.group(2)!.trim();
      c(m.group(1)!)
        ..strong += 1
        ..labels.add(mod.isEmpty ? m.group(1)! : '${m.group(1)}${m.group(2)}');
    } else if ((m = _markSpace.firstMatch(s)) != null && ok(m!.group(1)!)) {
      c(m.group(1)!)
        ..strong += 1
        ..labels.add('${m.group(1)}${m.group(2)}');
    } else if ((m = _spaces.firstMatch(s)) != null && ok(m!.group(1)!)) {
      c(m.group(1)!)
        ..strong += 1
        ..labels.add(m.group(1)!);
    } else if ((m = _alone.firstMatch(s)) != null && ok(m!.group(1)!) && i + 1 < t.length) {
      c(m.group(1)!)
        ..alone += 1
        ..labels.add(s);
    } else if ((m = _weak.firstMatch(s)) != null) {
      final w = m!.group(1)!;
      if (ok(w) && !_notNameEndings.any(w.endsWith)) {
        c(w)
          ..weak += 1
          ..labels.add(w);
      }
    }
    // A run of a cast list ends at the first scene or blank-looking line.
  }

  // Names in a 등장인물 list confirm candidates that start those lines.
  for (final line in listed) {
    for (final cand in byName.values) {
      if (line == cand.name || line.startsWith('${cand.name} ') || line.startsWith('${cand.name}(') || line.startsWith('${cand.name},')) cand.listed = true;
    }
  }

  final out = byName.values.where((x) => x.strong + x.alone >= 1 || x.weak >= 3).toList()
    ..sort((a, b) {
      final byConf = a.confidence.index.compareTo(b.confidence.index);
      return byConf != 0 ? byConf : b.count.compareTo(a.count);
    });
  return out;
}

ParseResult parseScript(List<String> paragraphs) {
  final t = [for (final p in paragraphs) p.replaceAll(' ', ' ').replaceAll('　', ' ').trim()];
  final noise = _noise(t);
  final scenes = _scenes(t, noise);
  // Title page lines before the first scene (title, writer) are not speakers;
  // a 등장인물 list there is still read.
  final front = scenes.isEmpty ? const <int>{} : {for (var i = 0; i < scenes.first.index; i++) i};
  final skip = {...noise, for (final s in scenes) s.index};
  return ParseResult(scenes: scenes, cast: _cast(t, skip, front), noise: noise);
}

// ── Reading helpers (no stored roles: everything comes from the line itself) ─

/// A speaker mark at the start of a paragraph: "민호:", "[유나]", "지훈<tab>",
/// "수아(F)", or a name alone on its line. [end] is where the speech starts
/// (the whole length for a name alone).
class SpeakerMark {
  const SpeakerMark(this.name, this.end);
  final String name;
  final int end;
}

SpeakerMark? speakerMark(String text) {
  final lead = text.length - text.trimLeft().length;
  final t = text.trimLeft();
  int skip(int at) => at + (t.length - at - t.substring(at).trimLeft().length);
  RegExpMatch? m;
  if ((m = _colon.firstMatch(t)) != null || (m = _bracket.firstMatch(t)) != null || (m = _tab.firstMatch(t)) != null) {
    return SpeakerMark(m!.group(1)!, lead + skip(m.end));
  }
  if ((m = _markSpace.firstMatch(t)) != null || (m = _spaces.firstMatch(t)) != null) {
    return SpeakerMark(m!.group(1)!, lead + skip(m.end - 1));
  }
  if ((m = _alone.firstMatch(t.trimRight())) != null && t.length <= 16 && !_stop.contains(m!.group(1))) return SpeakerMark(m.group(1)!, text.length);
  return null;
}

/// Scene headings, whole parenthesised lines and "…한다." narration read as directions.
bool readsAsDirection(String text) {
  final t = text.trim();
  if (t.startsWith('(') && t.endsWith(')')) return true;
  if (_styles.any((s) => !s.numbered && s.re.hasMatch(t))) return true;
  return speakerMark(text) == null && RegExp(r'다\.?$').hasMatch(t);
}

/// Indexes of [name]'s lines: paragraphs marked with the name ("지아:",
/// "[지아]", "지아 대사"), and the paragraph after the name alone on its line.
List<int> linesOf(List<String> texts, String name) {
  final plain = RegExp(r'^\s*' + RegExp.escape(name) + r' \S');
  final out = <int>[];
  for (var i = 0; i < texts.length; i++) {
    final m = speakerMark(texts[i]);
    if (m == null ? !plain.hasMatch(texts[i]) : m.name != name) continue;
    if (m == null || m.end < texts[i].length) {
      out.add(i);
    } else if (i + 1 < texts.length && speakerMark(texts[i + 1]) == null) {
      out.add(i + 1);
    }
  }
  return out;
}

/// Names to offer as "<이름> 대사 전부", most frequent first.
List<String> speakerNames(List<String> texts, {int max = 4}) {
  final cast = parseScript(texts).cast.toList()..sort((a, b) => b.count.compareTo(a.count));
  return [for (final c in cast.take(max)) c.name];
}
