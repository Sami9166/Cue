import '../support/test_store.dart';
import 'package:cue/domain/new_script.dart';
import 'package:flutter_test/flutter_test.dart';

NewScript sample(String title) => NewScript(
  title: title,
  sourceName: '$title.hwp',
  sourceFormat: 'hwp',
  paragraphs: const ['S#1. 연습실', '서윤: 왔구나.', '유진: 기다렸어?', 'S#2. 복도'],
  scenes: const [
    NewScene(name: '연습실', startIndex: 0),
    NewScene(name: '복도', startIndex: 3),
  ],
);

void main() {
  late TestStore store;
  setUp(() => store = TestStore());

  test('scene mode and picks save together and stay local to the scene', () async {
    final s = await store.scripts.createScript(sample('연습'));
    final id = s.scenes.first.id;
    final line = s.paragraphs[1].id;
    final other = {s.paragraphs[2].id};
    await store.scripts.setPicked(s.id, {line: true},
        mode: (sceneId: id, solo: true, other: other));
    final saved = await store.scripts.scenePicks(id);
    expect(saved.solo, isTrue);
    expect(saved.other, other);
    expect((await store.scripts.scenePicks(s.scenes.last.id)).solo, isFalse);
    await expectLater(store.scripts.setPicked(s.id, {line: false},
        mode: (sceneId: 'missing', solo: false, other: null)), throwsException);
    expect((await store.scripts.getScript(s.id))!.paragraphs[1].picked, isTrue);
    await store.scripts.setPicked(s.id, {},
        mode: (sceneId: id, solo: false, other: {}));
    expect((await store.scripts.scenePicks(id)).other, isEmpty);
  });

  test('script round-trip keeps order, picks and scenes, then removes its marks', () async {
    final s = await store.scripts.createScript(sample('여름'));
    await store.scripts.setPicked(s.id, {s.paragraphs[1].id: true});
    final got = (await store.scripts.getScript(s.id))!;
    expect(got.paragraphs.map((p) => p.text), ['S#1. 연습실', '서윤: 왔구나.', '유진: 기다렸어?', 'S#2. 복도']);
    expect(got.scenes.map((x) => x.name), ['연습실', '복도']);
    expect(got.scenes[1].startParagraphId, got.paragraphs[3].id);
    expect(got.paragraphsOf(got.scenes[0].id).length, 3);
    expect([for (final p in got.paragraphs) p.picked], [false, true, false, false]);
    final pid = s.paragraphs[1].id;
    await store.annotations.addHighlight(scriptId: s.id, paragraphId: pid, start: 4, end: 7);
    await store.annotations.addMemo(scriptId: s.id, paragraphId: pid, start: 4, end: 7, quote: '왔구나', body: 'x', remindBeforeShoot: true);
    await store.scripts.deleteScript(s.id);
    expect(await store.annotations.highlightsFor(s.id), isEmpty);
    expect(await store.annotations.memosFor(s.id), isEmpty);
    expect(await store.scripts.listScripts(), isEmpty);
  });
}
