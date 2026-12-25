import 'package:cue/domain/annotation.dart';
import 'package:cue/domain/script.dart';
import 'package:cue/ui/reading/paragraph_spans.dart';
import 'package:flutter_test/flutter_test.dart';

final _t = DateTime(2026);
Highlight hl(String pid, int s, int e) => Highlight(id: 'h$s', scriptId: 's', paragraphId: pid, start: s, end: e, createdAt: _t);
Memo memo(String pid, int s, int e) => Memo(id: 'm$s', scriptId: 's', paragraphId: pid, start: s, end: e, quote: '', body: '', remindBeforeShoot: true, createdAt: _t, updatedAt: _t);

void main() {
  group('paragraphSegments', () {
    const p = Paragraph(id: 'p', seq: 0, text: '0123456789');

    test('splits overlaps and labels without breaking UTF-16 offsets', () {
      final segs = paragraphSegments(p, highlights: [hl('p', 2, 6)], memos: [memo('p', 4, 8)], split: 1);
      expect(
        [for (final s in segs) (s.start, s.end, s.highlightIds.isNotEmpty, s.memoIds.isNotEmpty)],
        [(0, 1, false, false), (1, 2, false, false), (2, 4, true, false), (4, 6, true, true), (6, 8, false, true), (8, 10, false, false)],
      );
      const e = Paragraph(id: 'p', seq: 0, text: '안녕 😀 반가워');
      final start = e.text.indexOf('😀');
      final end = start + '😀 반'.length;
      final emojiSegments = paragraphSegments(e, highlights: [hl('p', start, end)]);
      expect(emojiSegments.where((s) => s.highlightIds.isNotEmpty).single.text, '😀 반');
    });
  });
}
