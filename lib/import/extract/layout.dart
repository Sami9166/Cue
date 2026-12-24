import 'dart:math' as math;

/// A stretch of text on one printed row, its edges in page widths.
typedef Run = ({String text, double left, double right});

/// One printed row, left to right. Runs split where the gap is wider than a
/// few glyphs, so a name column and a dialogue column stay apart. Positions
/// and [height] are in page widths, [top] measured down from the top edge.
class Row {
  Row(this.runs, this.top, this.height, {this.spaceAfter = true});
  final List<Run> runs;
  final double top, height;

  /// The source text has a space after this row, so a wrapped word ended here.
  final bool spaceAfter;

  double get left => runs.first.left;
  double get right => runs.last.right;
  String get text => runs.map((r) => r.text).join(' ');
}

List<Run> sortedRuns(List<Run> runs) => runs..sort((a, b) => a.left.compareTo(b.left));

/// Pieces of one row that arrived separately (a name drawn after its
/// dialogue, OCR lines in two columns) are put back on that row.
List<Row> sortedRows(Iterable<Row> rows) {
  final sorted = rows.where((r) => r.runs.isNotEmpty).toList()..sort((a, b) => a.top.compareTo(b.top));
  final out = <Row>[];
  for (final r in sorted) {
    final last = out.isEmpty ? null : out.last;
    if (last != null &&
        (r.top - last.top).abs() < math.min(r.height, last.height) * .5 &&
        r.runs.every((a) => last.runs.every((b) => a.right <= b.left || a.left >= b.right))) {
      out[out.length - 1] = Row([...last.runs, ...r.runs]..sort((a, b) => a.left.compareTo(b.left)), last.top,
          math.max(last.height, r.height),
          spaceAfter: r.left > last.left ? r.spaceAfter : last.spaceAfter);
    } else {
      out.add(r);
    }
  }
  return out;
}

String _base(String name) => name.split('(').first.replaceAll(' ', '');

final _nameLike = RegExp(r'^[가-힣A-Za-z0-9 .]{1,12}(\([^)]{1,12}\))?$');

final _nameStart = RegExp(r'^[가-힣A-Za-z]');

bool _separatedName(Row r) =>
    r.runs.length >= 2 &&
    _nameLike.hasMatch(r.runs.first.text.trim()) &&
    _nameStart.hasMatch(r.runs.first.text.trim()) &&
    r.runs[1].left - r.runs.first.right >= r.height * 1.5;

double _quantile(List<double> xs, double q) {
  if (xs.isEmpty) return 0;
  final s = [...xs]..sort();
  return s[math.min(s.length - 1, (s.length * q).floor())];
}

/// Page numbers, running headers and watermarks: the same text, numbers
/// aside, at the same height on at least half the pages.
List<List<Row>> _withoutRepeats(List<List<Row>> pages) {
  String spot(Run r, Row row) => '${r.text.trim().replaceAll(RegExp(r'\d+'), '#')}@${(row.top * 50).round()}';
  final seen = <String, int>{};
  for (final p in pages) {
    for (final k in {for (final row in p) for (final r in row.runs) spot(r, row)}) {
      seen[k] = (seen[k] ?? 0) + 1;
    }
  }
  final many = math.max(5, pages.length / 2);
  List<Run> keep(Row row) {
    final runs = row.runs.where((r) => seen[spot(r, row)]! < many).toList();
    // A name or a short reply may recur at the same height across pages.
    // If one half of a name/body pair survives, keep the other half too.
    if (_separatedName(row) && (runs.contains(row.runs.first) || runs.contains(row.runs[1]))) {
      return [for (final (i, run) in row.runs.indexed) if (i < 2 || runs.contains(run)) run];
    }
    return runs;
  }

  return [
    for (final p in pages)
      [
        for (final row in p)
          if (keep(row) case final kept when kept.isNotEmpty)
            Row(kept, row.top, row.height, spaceAfter: row.spaceAfter),
      ],
  ];
}

/// The paragraphs of laid-out pages, one string per page with a paragraph
/// per line. Rows wrapped by the page width are joined back. Scripts that
/// centre the speaker's name over the dialogue keep the name on its own line;
/// scripts with a name column beside the dialogue become `이름<tab>대사`.
List<String> laidOutPages(List<List<Row>> pages) {
  pages = _withoutRepeats(pages);
  final rows = [for (final p in pages) ...p];
  if (rows.isEmpty) return [for (final _ in pages) ''];

  // Centred names: short rows sharing one centre, the same names recurring.
  final short = {for (final r in rows) if (r.runs.length == 1 && _nameLike.hasMatch(r.text.trim())) r};
  final centres = <int, int>{};
  for (final r in short) {
    final c = ((r.left + r.right) * 100).round(); // centre in half-percent steps
    centres[c] = (centres[c] ?? 0) + 1;
  }
  final mid = centres.isEmpty ? 0 : centres.entries.reduce((a, b) => a.value >= b.value ? a : b).key;
  bool centred(Row r) => short.contains(r) && (((r.left + r.right) * 100).round() - mid).abs() <= 2;
  final centredNames = <String, int>{};
  for (final r in rows.where(centred)) {
    centredNames[_base(r.text)] = (centredNames[_base(r.text)] ?? 0) + 1;
  }
  final centredLayout = mid >= 70 && mid <= 130 &&
      centredNames.values.where((n) => n >= 2).length >= 2 &&
      centredNames.values.fold(0, (a, b) => a + b) >= 8;
  bool isName(Row r) => centredLayout && centred(r) && centredNames[_base(r.text)]! >= 2;

  // A name column: a short first run, the dialogue starting at one place.
  final starts = <int, int>{};
  for (final r in rows) {
    if (r.runs.length >= 2 && _nameLike.hasMatch(r.runs.first.text.trim())) {
      final x = (r.runs[1].left * 100).round();
      starts[x] = (starts[x] ?? 0) + 1;
    }
  }
  final col = starts.isEmpty ? 0 : starts.entries.reduce((a, b) => a.value >= b.value ? a : b).key;
  bool besides(Row r) =>
      r.runs.length >= 2 && _nameLike.hasMatch(r.runs.first.text.trim()) && ((r.runs[1].left * 100).round() - col).abs() <= 1;
  final sideNames = <String, int>{};
  for (final r in rows.where(besides)) {
    sideNames[_base(r.runs.first.text)] = (sideNames[_base(r.runs.first.text)] ?? 0) + 1;
  }
  final firsts = <int, int>{};
  for (final r in rows.where(besides)) {
    final x = (r.left * 100).round();
    firsts[x] = (firsts[x] ?? 0) + 1;
  }
  final nameCol = firsts.isEmpty ? -1 : firsts.entries.reduce((a, b) => a.value >= b.value ? a : b).key;
  // Repetition identifies the format; a one-line role in the same columns
  // still has a speaker mark when the name and body are clearly separated.
  bool aligned(Row r) =>
      besides(r) &&
      ((r.left * 100).round() - nameCol).abs() <= 1 &&
      _separatedName(r);
  final alignedRows = rows.where(aligned).toList();
  final alignedNames = <String, int>{};
  for (final r in alignedRows) {
    final name = _base(r.runs.first.text);
    alignedNames[name] = (alignedNames[name] ?? 0) + 1;
  }
  final sideCount = sideNames.values.fold(0, (a, b) => a + b);
  final established = sideNames.values.where((n) => n >= 2).length >= 2 && sideCount >= 8;
  // Short audition excerpts need fewer rows when both columns agree.
  final compact = alignedRows.length >= 3 &&
      alignedNames.length >= 2 &&
      alignedNames.values.any((n) => n >= 2) &&
      alignedRows.length * 3 >= sideCount * 2;
  final columns = !centredLayout && (established || compact);
  // A name in the name column printed a little off its dialogue's row.
  final paired = <Row>{};
  List<Row> pair(List<Row> page) {
    if (!columns) return page;
    final out = <Row>[];
    for (final r in page) {
      final p = out.isEmpty ? null : out.last;
      if (p != null && (r.top - p.top).abs() < math.max(p.height, r.height) * 1.2) {
        final (a, b) = p.left < r.left ? (p, r) : (r, p);
        if (a.runs.length == 1 &&
            _nameLike.hasMatch(a.text.trim()) &&
            ((a.left * 100).round() - nameCol).abs() <= 1 &&
            ((b.left * 100).round() - col).abs() <= 1) {
          final row = Row([...a.runs, ...b.runs], math.min(a.top, b.top), math.max(a.height, b.height), spaceAfter: b.spaceAfter);
          paired.add(row);
          out[out.length - 1] = row;
          continue;
        }
      }
      out.add(r);
    }
    return out;
  }

  bool isSpeaker(Row r) => paired.contains(r) || columns && (aligned(r) || besides(r) && sideNames[_base(r.runs.first.text)]! >= 2);

  // Dialogue starts where the row under a name starts.
  final under = <int, int>{};
  for (final p in pages) {
    for (var i = 1; i < p.length; i++) {
      if (isName(p[i - 1]) || isSpeaker(p[i - 1])) {
        final x = (p[i].left * 100).round();
        under[x] = (under[x] ?? 0) + 1;
      }
    }
  }
  final speech = !centredLayout && !columns || under.isEmpty
      ? -1
      : columns
          ? col
          : under.entries.reduce((a, b) => a.value >= b.value ? a : b).key;

  // Line pitch: most rows sit one pitch below the last.
  final steps = <double>[];
  for (final p in pages) {
    for (var i = 1; i < p.length; i++) {
      final d = p[i].top - p[i - 1].top;
      if (d > 0 && d < p[i].height * 4) steps.add(d);
    }
  }
  final pitch = _quantile(steps, .25);

  // Where rows starting at one place end when they run out of room.
  final rights = <int, List<double>>{};
  for (final r in rows) {
    (rights[(r.runs.last.left * 100).round()] ??= []).add(r.right);
  }
  // Too few rows to tell where they end: only the page edge wraps.
  final pageRight = rows.length >= 20 ? _quantile([for (final r in rows) r.right], .95) : 1.0;
  double margin(double left) {
    final near = [
      for (var k = (left * 100).round() - 1; k <= (left * 100).round() + 1; k++) ...?rights[k],
    ];
    return near.length >= 5 ? _quantile(near, .9) : pageRight;
  }

  // A row wrapped when the next row's first word would not have fitted.
  bool wraps(Row prev, Row next, double paraLeft) {
    if (next.top - prev.top > pitch * 1.5 || next.top <= prev.top) return false;
    final tol = prev.height;
    if ((next.left - paraLeft).abs() > tol && (next.left - prev.runs.last.left).abs() > tol) return false;
    final word = next.text.trimLeft().split(' ').first.length;
    return prev.right + (word + 1) * prev.height > margin(prev.runs.last.left);
  }

  final out = <String>[];
  for (final page in pages.map(pair)) {
    final paras = <String>[];
    StringBuffer? cur;
    Row? last;
    double paraLeft = 0;
    void flush() {
      if (cur != null) paras.add(cur.toString());
      cur = null;
      last = null;
    }

    var named = false;
    for (final r in page) {
      // A wide gap on a plain row parts unrelated text: a page number and a watermark.
      final far = !isSpeaker(r) && [for (var i = 1; i < r.runs.length; i++) r.runs[i].left - r.runs[i - 1].right].any((g) => g > r.height * 4);
      if (isName(r)) {
        flush();
        paras.add(r.text.trim());
        named = true;
        continue;
      }
      if (far) {
        flush();
        paras.addAll(r.runs.map((x) => x.text.trim()));
      } else if (isSpeaker(r)) {
        flush();
        cur = StringBuffer('${r.runs.first.text.trim()}\t${r.runs.skip(1).map((x) => x.text).join(' ').trim()}');
        paraLeft = r.runs[1].left;
        last = r;
      } else if (cur != null && last != null && wraps(last!, r, paraLeft)) {
        cur!.write('${last!.spaceAfter ? ' ' : ''}${r.text.trim()}');
        last = r;
      } else {
        flush();
        // Dialogue with no name over it goes on from the last speaker.
        final more = !named && speech >= 0 && ((r.left * 100).round() - speech).abs() <= 1;
        cur = StringBuffer('${more ? '\t' : ''}${r.text.trim()}');
        paraLeft = r.left;
        last = r;
      }
      named = false;
    }
    flush();
    out.add(paras.join('\n'));
  }
  return out;
}
