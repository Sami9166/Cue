import '../support/test_store.dart';
import 'package:cue/domain/new_script.dart';
import 'package:cue/domain/script.dart';
import 'package:cue/shoot/take_names.dart';
import 'package:flutter_test/flutter_test.dart';

Future<(TestStore, Script)> seed() async {
  final store = TestStore();
  final s = await store.scripts.createScript(
    const NewScript(
      title: '여름',
      sourceName: '여름.txt',
      sourceFormat: 'txt',
      paragraphs: ['a', 'b'],
      scenes: [
        NewScene(name: '연습실', startIndex: 0),
        NewScene(name: '복도', startIndex: 1),
      ],
    ),
  );
  return (store, s);
}

Future<void> add(TestStore store, Script s, int scene) async => store.takes.addTake(
  scriptId: s.id,
  sceneId: s.scenes[scene].id,
  takeNo: await store.takes.nextTakeNo(s.scenes[scene].id),
  fileName: 'x',
  mediaUri: 'content://media/${DateTime.now().microsecondsSinceEpoch}',
  durationMs: 1000,
);

void main() {
  test('best toggles and merging scenes moves takes forward', () async {
    final (store, s) = await seed();
    await add(store, s, 1);
    final t = (await store.takes.takesForScene(s.scenes[1].id)).single;
    await store.takes.setBest(t.id, true);
    await store.scripts.mergeScenes(s.id, [s.scenes[0]], {s.scenes[1].id: s.scenes[0].id});
    final moved = (await store.takes.takesForScene(s.scenes[0].id)).single;
    expect((moved.id, moved.isBest), (t.id, true));
  });

  test('free takes number on their own; a take keeps its lines', () async {
    final (store, s) = await seed();
    await add(store, s, 0);
    final free = await store.takes.addTake(takeNo: await store.takes.nextTakeNo(null), fileName: 'f', mediaUri: 'content://f', durationMs: 1);
    final lined = await store.takes.addTake(scriptId: s.id, sceneId: s.scenes[0].id, takeNo: 2, fileName: 'g', mediaUri: 'content://g', durationMs: 1, lineIds: [s.paragraphs[0].id]);
    expect((free.takeNo, free.isFree), (1, true));
    expect((await store.takes.getTake(lined.id))!.lineIds, [s.paragraphs[0].id]);
  });

  test('deleting the script deletes takes and notes; summary counts takes', () async {
    final (store, s) = await seed();
    await add(store, s, 0);
    expect((await store.scripts.listScripts()).single.takeCount, 1);
    final t = (await store.takes.takesForScript(s.id)).single;
    await store.takes.addNote(t.id, 10);
    await store.scripts.deleteScript(s.id);
    expect(await store.takes.takesForScript(s.id), isEmpty);
    expect(await store.takes.recentNotes(), isEmpty);
  });

  group('take names', () {
    test('default is title_scene_NN with unsafe characters replaced', () {
      expect(defaultTakeName('여름', '연습실, 오후', 3), '여름_연습실_03');
      expect(defaultTakeName('a/b', 'S:1', 12), 'a_b_S_1_12');
    });

    test('free shooting is 연습_MM월DD일_NN', () => expect(freeTakeName(DateTime(2026, 12, 3), 1), '연습_12월03일_01'));
  });
}
