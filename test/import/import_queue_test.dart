import 'dart:typed_data';

import 'package:cue/data/providers.dart';
import 'package:cue/import/extract/extractor.dart';
import 'package:cue/import/import_queue.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

const demo = 'S#1. 연습실\n서윤: 왔구나.\n유진: 기다렸어?\nS#2. 복도\n서윤: 먼저 갈게.';

void main() {
  late ProviderContainer c;
  ImportQueue q() => c.read(importQueueProvider.notifier);
  List<QueueItem> items() => c.read(importQueueProvider);

  setUp(() => c = ProviderContainer());
  tearDown(() => c.dispose());

  test('failed extraction is marked with its reason and cannot finish', () async {
    await q().addFiles([
      ImportSource('broken.docx', Uint8List.fromList([1, 2, 3])),
    ]);
    expect(items().single.status, QueueStatus.failed);
    expect(items().single.failure, ExtractionFailure.corrupt);
    expect(() => q().finish(0), throwsStateError);
  });

  test('pasted script is split into scenes and saved with every paragraph', () async {
    q().addPasted('여름', demo);
    q().splitScenes(0);
    final id = await q().finish(0);
    final s = (await c.read(scriptRepositoryProvider).getScript(id))!;
    expect(s.paragraphs.length, 5);
    expect(s.scenes.length, 2);
    expect(s.scenes[1].startParagraphId, s.paragraphs[3].id);
  });
}
