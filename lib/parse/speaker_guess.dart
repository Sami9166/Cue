import 'speaker_model.dart';

/// A name the line may start with, and where what is said starts.
class Candidate {
  Candidate(this.name, this.start, this.sep);
  final String name;
  final int start;

  /// How the name is set off: see [_seps].
  final int sep;

  /// The name opens two or more lines of the scene, and another name does
  /// too. Only these are asked.
  bool repeats = false;
}

// space, (지시), dash or arrow, quotes, (이름)
const _seps = 5;
const _josa = '이가은는을를의도에와과로';
final _token = RegExp(r'^[가-힣A-Za-z][가-힣A-Za-z0-9]{0,5}');
final _second = RegExp(r'^ ([가-힣]{1,3})(?= )');
final _mod = RegExp(r'^ \([^()]{1,10}\) ');
final _dash = RegExp(r'^ ?(?:-|–|ㅡ|>|/|→) ?');
final _quote = RegExp('^ ["“「\']');
final _transition = RegExp(r'^(?:cut|fade|dissolve|insert)$', caseSensitive: false);

/// Ways [t] can read as a name and a line. Lines with a speaker mark the
/// rules know are not asked.
List<Candidate> candidates(String t) {
  final out = <Candidate>[];
  final bracket = t.startsWith('(') || t.startsWith('<');
  final s = bracket ? t.substring(1) : t;
  final first = _token.firstMatch(s)?.group(0);
  if (first == null || _transition.hasMatch(first)) return out;
  final names = [first];
  final two = _second.firstMatch(s.substring(first.length));
  if (two != null) names.add('$first ${two.group(1)}');
  for (final n in names) {
    final at = (bracket ? 1 : 0) + n.length;
    final rest = t.substring(at);
    if (bracket) {
      final close = RegExp(r'^[)>] ?').firstMatch(rest);
      if (close != null && close.end < rest.length) out.add(Candidate(n, at + close.end, 4));
      continue;
    }
    Match? m;
    if ((m = _mod.firstMatch(rest)) != null) {
      out.add(Candidate(n, at + m!.end, 1));
    } else if ((m = _quote.firstMatch(rest)) != null) {
      out.add(Candidate(n, at + 1, 3));
    } else if ((m = _dash.firstMatch(rest)) != null && m!.end > 0 && m.end < rest.length) {
      out.add(Candidate(n, at + m.end, 2));
    } else if (rest.startsWith(' ') && rest.trim().isNotEmpty) {
      out.add(Candidate(n, at + 1, 0));
    }
  }
  return out;
}

String _plain(String n) => n.replaceAll(' ', '');

bool _endsLikeAction(String rest) => RegExp(r'다[.!]?$').hasMatch(rest.trim());

/// What each candidate of each line looks like, given the whole scene.
/// [lines] holds null for lines that are not asked.
List<List<(Candidate, List<double>)>> sceneFeatures(List<String?> lines) {
  final cands = [for (final l in lines) l == null ? <Candidate>[] : candidates(l)];
  final byName = <String, int>{}, byNameSep = <String, int>{}, acting = <String, int>{};
  final firsts = <String>[];
  for (var i = 0; i < lines.length; i++) {
    final seen = <String>{};
    for (final c in cands[i]) {
      final k = _plain(c.name);
      if (seen.add(k)) byName[k] = (byName[k] ?? 0) + 1;
      if (seen.add('$k/${c.sep}')) byNameSep['$k/${c.sep}'] = (byNameSep['$k/${c.sep}'] ?? 0) + 1;
      if (_endsLikeAction(lines[i]!.substring(c.start)) && seen.add('$k!')) {
        acting[k] = (acting[k] ?? 0) + 1;
      }
    }
    firsts.add(lines[i] == null ? '' : _token.firstMatch(lines[i]!.replaceFirst(RegExp(r'^[(<]'), ''))?.group(0) ?? '');
  }
  final names = byName.values.where((n) => n >= 2).length;
  // How often a first word goes on into the same second word: "두식 엄마".
  final longer = <String, int>{};
  for (final c in cands.expand((c) => c)) {
    if (!c.name.contains(' ')) continue;
    final head = c.name.split(' ').first, n = byName[_plain(c.name)] ?? 0;
    if ((longer[head] ?? 0) < n) longer[head] = n;
  }
  final repeating = <int, int>{};
  for (final e in byNameSep.entries) {
    if (e.value >= 2) {
      final sep = int.parse(e.key.split('/').last);
      repeating[sep] = (repeating[sep] ?? 0) + 1;
    }
  }
  final asked = lines.where((l) => l != null).length;
  final covered = [
    for (var i = 0; i < lines.length; i++)
      if (cands[i].any((c) => (byNameSep['${_plain(c.name)}/${c.sep}'] ?? 0) >= 2)) i,
  ].length;

  final mentioned = <String, int>{};
  int mentions(String n, bool withJosa) => mentioned['$n/$withJosa'] ??= _mentions(lines, n, withJosa);


  final out = <List<(Candidate, List<double>)>>[];
  for (var i = 0; i < lines.length; i++) {
    final row = <(Candidate, List<double>)>[];
    final longest = cands[i].fold(0, (a, c) => c.name.length > a ? c.name.length : a);
    for (final c in cands[i]) {
      final l = lines[i]!;
      final rest = l.substring(c.start).trim();
      final k = _plain(c.name);
      final same = byName[k] ?? 0;
      c.repeats = same >= 2 && names >= 2;
      final last = RegExp(r'([가-힣A-Za-z0-9]+)[^가-힣A-Za-z0-9]*$').firstMatch(rest)?.group(1);
      final f = <double>[
        for (var s = 0; s < _seps; s++) c.sep == s ? 1 : 0,
        k.length.toDouble(),
        c.name.contains(' ') ? 1 : 0,
        RegExp(r'\d$').hasMatch(k) ? 1 : 0,
        RegExp(r'^[A-Za-z]').hasMatch(k) ? 1 : 0,
        _josa.contains(k[k.length - 1]) ? 1 : 0,
        rest.length.toDouble(),
        _endsLikeAction(rest) ? 1 : 0,
        RegExp(r'(?:[?!~]|\.\.)$').hasMatch(rest) ? 1 : 0,
        rest.startsWith('(') ? 1 : 0,
        RegExp('^["“「\']').hasMatch(rest) ? 1 : 0,
        same.toDouble(),
        (byNameSep['$k/${c.sep}'] ?? 0).toDouble(),
        mentions(k, true).toDouble(),
        mentions(k, false).toDouble(),
        same == 0 ? 0 : (acting[k] ?? 0) / same,
        (repeating[c.sep] ?? 0).toDouble(),
        asked.toDouble(),
        asked == 0 ? 0 : covered / asked,
        i > 0 && firsts[i - 1] == firsts[i] && firsts[i].startsWith(k) ? 1 : 0,
        i + 1 < lines.length && firsts[i + 1] == firsts[i] && firsts[i].startsWith(k) ? 1 : 0,
        c.name.length == longest ? 1 : 0,
        rest.isEmpty || RegExp(r'^[.,!?…~\-]').hasMatch(rest) ? 1 : 0,
        l.length.toDouble(),
        last != null && last != k && byName.containsKey(last) ? 1 : 0,
        names.toDouble(),
        // A two-word name: how much of its first word's use it has; one word: the most any second word takes.
        c.name.contains(' ')
            ? (byName[k] ?? 0) / (byName[c.name.split(' ').first] ?? 1)
            : (longer[c.name] ?? 0) / (same == 0 ? 1 : same),
        // "종현이" when "종현" is a name: a name and a particle.
        k.length > 1 && _josa.contains(k[k.length - 1]) && (byName[k.substring(0, k.length - 1)] ?? 0) > 0 ? 1 : 0,
        RegExp(r'(?:며|곤|데|면|자|고|서|더니|다가)$').hasMatch(rest) ? 1 : 0,
      ];
      row.add((c, f));
    }
    out.add(row);
  }
  return out;
}

/// Lines that name [n] after their start, with a particle right after it when [withJosa].
int _mentions(List<String?> lines, String n, bool withJosa) {
  var count = 0;
  for (final l in lines) {
    if (l == null) continue;
    for (var at = l.indexOf(n, 1); at >= 0; at = l.indexOf(n, at + 1)) {
      final next = at + n.length < l.length ? l[at + n.length] : '';
      if (!withJosa || _josa.contains(next) && next.isNotEmpty) {
        count++;
        break;
      }
    }
  }
  return count;
}

/// Speakers of unmarked lines in a scene whose format the rules don't know,
/// by line index. [lines] holds null for lines that are not asked.
Map<int, Candidate> guessedSpeakers(List<String?> lines, {double threshold = .5}) {
  final out = <int, Candidate>{};
  final rows = sceneFeatures(lines);
  for (var i = 0; i < rows.length; i++) {
    Candidate? best;
    var p = threshold;
    for (final (c, f) in rows[i]) {
      if (!c.repeats) continue;
      final q = speakerProbability(f);
      if (q >= p) (best, p) = (c, q);
    }
    if (best != null) out[i] = best;
  }
  return out;
}
