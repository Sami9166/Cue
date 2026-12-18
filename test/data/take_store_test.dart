import '../support/test_store.dart';
import 'package:cue/domain/new_script.dart';
import 'package:cue/domain/script.dart';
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
  test('merging scenes preserves the best take; deleting its script removes take data', () async {
    final (store, s) = await seed();
    await add(store, s, 1);
    final t = (await store.takes.takesForScene(s.scenes[1].id)).single;
    await store.takes.setBest(t.id, true);
    await store.scripts.mergeScenes(s.id, [s.scenes[0]], {s.scenes[1].id: s.scenes[0].id});
    final moved = (await store.takes.takesForScene(s.scenes[0].id)).single;
    expect((moved.id, moved.isBest), (t.id, true));
    expect((await store.scripts.listScripts()).single.takeCount, 1);
    await store.takes.addNote(t.id, 10);
    await store.scripts.deleteScript(s.id);
    expect(await store.takes.takesForScript(s.id), isEmpty);
    expect(await store.takes.recentNotes(), isEmpty);
  });

  test('free takes number on their own; a take keeps its lines', () async {
    final (store, s) = await seed();
    await add(store, s, 0);
    final free = await store.takes.addTake(takeNo: await store.takes.nextTakeNo(null), fileName: 'f', mediaUri: 'content://f', durationMs: 1);
    final lined = await store.takes.addTake(scriptId: s.id, sceneId: s.scenes[0].id, takeNo: 2, fileName: 'g', mediaUri: 'content://g', durationMs: 1, lineIds: [s.paragraphs[0].id]);
    expect((free.takeNo, free.isFree), (1, true));
    expect((await store.takes.getTake(lined.id))!.lineIds, [s.paragraphs[0].id]);
  });
}
