import '../support/test_store.dart';
import 'package:cue/data/providers.dart';
import 'package:cue/domain/annotation.dart';
import 'package:cue/domain/new_script.dart';
import 'package:cue/domain/script.dart';
import 'package:cue/ui/reading/paragraph_spans.dart';
import 'package:cue/ui/reading/reading_controller.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

final _t = DateTime(2026);
Highlight hl(String pid, int s, int e) => Highlight(id: 'h$s', scriptId: 's', paragraphId: pid, start: s, end: e, createdAt: _t);
Memo memo(String pid, int s, int e) => Memo(id: 'm$s', scriptId: 's', paragraphId: pid, start: s, end: e, quote: '', body: '', remindBeforeShoot: true, createdAt: _t, updatedAt: _t);

const script = NewScript(
  title: '여름',
  sourceName: '여름.txt',
  sourceFormat: 'txt',
  paragraphs: ['연습실', '서윤: 왔구나.', '유진: 기다렸어?', '복도'],
  scenes: [
    NewScene(name: '연습실', startIndex: 0),
    NewScene(name: '복도', startIndex: 3),
  ],
);

/// The first line is picked and 대사 가리기 is on.
Future<(ProviderContainer, Script)> setUpController() async {
  final store = TestStore();
  final s = await store.scripts.createScript(script);
  await store.scripts.setPicked(s.id, {s.paragraphs[1].id: true});
  await store.scripts.setToggles(s.id, display: DialogueDisplay.hidden);
  final c = ProviderContainer(overrides: [databaseProvider.overrideWithValue(store.db)]);
  addTearDown(c.dispose);
  c.listen(readingProvider(s.id), (_, _) {}); // keep the auto-dispose provider alive
  await c.read(readingProvider(s.id).future);
  return (c, s);
}

void main() {
  group('paragraphSegments', () {
    const p = Paragraph(id: 'p', seq: 0, text: '0123456789');

    test('splits overlapping highlight and memo ranges, and at the label end', () {
      final segs = paragraphSegments(p, highlights: [hl('p', 2, 6)], memos: [memo('p', 4, 8)], split: 1);
      expect(
        [for (final s in segs) (s.start, s.end, s.highlightIds.isNotEmpty, s.memoIds.isNotEmpty)],
        [(0, 1, false, false), (1, 2, false, false), (2, 4, true, false), (4, 6, true, true), (6, 8, false, true), (8, 10, false, false)],
      );
    });

    test('UTF-16 offsets survive emoji', () {
      const e = Paragraph(id: 'p', seq: 0, text: '안녕 😀 반가워');
      final start = e.text.indexOf('😀');
      final end = start + '😀 반'.length;
      final segs = paragraphSegments(e, highlights: [hl('p', start, end)]);
      expect(segs.where((s) => s.highlightIds.isNotEmpty).single.text, '😀 반');
    });
  });

  group('ReadingController', () {
    test('highlights are refused on masked lines and empty ranges', () async {
      final (c, s) = await setUpController();
      final ctrl = c.read(readingProvider(s.id).notifier);
      expect(await ctrl.addHighlight(s.paragraphs[1].id, 4, 6), isFalse);
      expect(await ctrl.addHighlight(s.paragraphs[2].id, 5, 5), isFalse);
      expect(await ctrl.addHighlight(s.paragraphs[2].id, 4, 7), isTrue);
      ctrl.toggleReveal(s.paragraphs[1].id);
      expect(await ctrl.addHighlight(s.paragraphs[1].id, 4, 6), isTrue);
    });

    test('memo stores the quote; picks are saved', () async {
      final (c, s) = await setUpController();
      final ctrl = c.read(readingProvider(s.id).notifier);
      final m = await ctrl.addMemo(s.paragraphs[2].id, 4, 8, '천천히', true);
      expect(m!.quote, '기다렸어');
      await ctrl.setPicked({s.paragraphs[1].id: false, s.paragraphs[2].id: true});
      expect([for (final p in c.read(readingProvider(s.id)).value!.paragraphs) p.picked], [false, false, true]);
    });
  });
}
