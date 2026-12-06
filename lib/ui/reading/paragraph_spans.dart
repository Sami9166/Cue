import '../../domain/annotation.dart';
import '../../domain/script.dart';

/// One non-overlapping piece of a paragraph. Offsets are UTF-16 offsets into
/// the paragraph text, the same ones highlights and memos store.
class ParagraphSegment {
  const ParagraphSegment(this.start, this.end, this.text, this.highlightIds, this.memoIds);
  final int start;
  final int end;
  final String text;
  final List<String> highlightIds;
  final List<String> memoIds;
}

/// Cuts the whole paragraph at highlight and memo edges, and at [split]
/// (where the speaker label ends), so each piece has one style.
List<ParagraphSegment> paragraphSegments(Paragraph paragraph, {List<Highlight> highlights = const [], List<Memo> memos = const [], bool hideNotes = false, int split = 0}) {
  final to = paragraph.text.length;
  if (to == 0) return const [];
  final hs = hideNotes ? const <Highlight>[] : highlights.where((h) => h.paragraphId == paragraph.id && h.start < to && h.start < h.end).toList();
  final ms = hideNotes ? const <Memo>[] : memos.where((m) => m.paragraphId == paragraph.id && m.start < to && m.start < m.end).toList();
  final cuts = <int>{0, to, split.clamp(0, to)};
  for (final h in hs) {
    cuts.add(h.start);
    cuts.add(h.end.clamp(0, to));
  }
  for (final m in ms) {
    cuts.add(m.start);
    cuts.add(m.end.clamp(0, to));
  }
  final sorted = cuts.toList()..sort();
  return [
    for (var i = 0; i < sorted.length - 1; i++)
      if (sorted[i] < sorted[i + 1])
        ParagraphSegment(
          sorted[i],
          sorted[i + 1],
          paragraph.text.substring(sorted[i], sorted[i + 1]),
          [
            for (final h in hs)
              if (h.start <= sorted[i] && h.end >= sorted[i + 1]) h.id,
          ],
          [
            for (final m in ms)
              if (m.start <= sorted[i] && m.end >= sorted[i + 1]) m.id,
          ],
        ),
  ];
}
