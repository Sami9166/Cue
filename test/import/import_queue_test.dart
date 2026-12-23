import 'dart:typed_data';

import 'package:cue/data/providers.dart';
import 'package:cue/import/extract/extractor.dart';
import 'package:cue/import/import_queue.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/test_store.dart';

const demo = 'S#1. 연습실\n서윤: 왔구나.\n유진: 기다렸어?\nS#2. 복도\n서윤: 먼저 갈게.';

void main() {
  late ProviderContainer c;
  ImportQueue q() => c.read(importQueueProvider.notifier);
  List<QueueItem> items() => c.read(importQueueProvider);

  setUp(() => c = ProviderContainer());
  tearDown(() => c.dispose());

  test('numbered scene headings survive a missing OCR separator before time', () {
    final scenes = proposeScenes([
      '9.사장실.밤',
      '민규 형님, 확인했습니다.',
      '10. 킹스 카바래 화장실밤',
      '승호 미안합니다.',
    ]);
    expect(scenes.map((s) => s.start), [0, 2]);
  });

  test('failed extraction is marked with its reason and cannot finish', () async {
    await q().addFiles([
      ImportSource('broken.docx', Uint8List.fromList([1, 2, 3])),
    ]);
    expect(items().single.status, QueueStatus.failed);
    expect(items().single.failure, ExtractionFailure.corrupt);
    expect(() => q().finish(items().single.id), throwsStateError);
  });

  test('pasted script is split into scenes and saved with every paragraph', () async {
    final store = TestStore();
    final container = ProviderContainer(overrides: [scriptRepositoryProvider.overrideWithValue(store.scripts)]);
    addTearDown(container.dispose);
    final queue = container.read(importQueueProvider.notifier);
    final removed = queue.addPasted('이전 파일', demo);
    final itemId = queue.addPasted('여름', demo);
    queue.remove(removed);
    queue.update(itemId, (d) {
      final scenes = proposeScenes(d.paragraphs);
      return d.copyWith(boundaries: scenes, proposal: scenes);
    });
    final id = await queue.finish(itemId);
    final s = (await store.scripts.getScript(id))!;
    expect(s.paragraphs.length, 5);
    expect(s.scenes.length, 2);
    expect(s.scenes[1].startParagraphId, s.paragraphs[3].id);
  });
}
