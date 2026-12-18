import '../support/test_store.dart';

import 'package:cue/data/repositories.dart';
import 'package:cue/domain/new_script.dart';
import 'package:cue/domain/take.dart';
import 'package:cue/media/cue_media.dart';
import 'package:cue/shoot/take_saver.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:video_player/video_player.dart';

class FakeMedia implements CueMedia {
  bool failSave = false;
  String suffix = '';
  final saved = <String>[];
  @override
  Future<SavedVideo> saveVideo(String tempPath, String name) async {
    if (failSave) throw const MediaException('공간 부족');
    saved.add(name);
    return SavedVideo('content://media/${saved.length}', '$name$suffix');
  }

  @override
  Future<bool> exists(String uri) async => true;
  @override
  Future<int> durationMs(String path) async => 1000;
  @override
  Future<bool> delete(List<String> uris) async => true;
  @override
  Future<void> share(String uri) async {}
  @override
  Future<VideoPlayerController> player(
    String uri, {
    required bool mixWithOthers,
  }) => throw UnimplementedError();
}

class FlakyTakes implements TakeRepository {
  FlakyTakes(this.inner);
  final TakeRepository inner;
  bool fail = true;
  @override
  Future<Take> addTake({
    String? scriptId,
    String? sceneId,
    required int takeNo,
    required String fileName,
    required String mediaUri,
    required int durationMs,
    List<String> lineIds = const [],
    String description = '',
  }) {
    if (fail) throw const RepositoryException('DB 오류');
    return inner.addTake(
      scriptId: scriptId,
      sceneId: sceneId,
      takeNo: takeNo,
      fileName: fileName,
      mediaUri: mediaUri,
      durationMs: durationMs,
      lineIds: lineIds,
      description: description,
    );
  }

  @override
  dynamic noSuchMethod(Invocation i) => super.noSuchMethod(i);
}

/// A store holding one script, and a request for a take of its scene.
Future<(TestStore, SaveRequest)> seeded() async {
  final store = TestStore();
  final s = await store.scripts.createScript(
    const NewScript(
      title: '여름',
      sourceName: '여름.txt',
      sourceFormat: 'txt',
      paragraphs: ['a'],
      scenes: [NewScene(name: '연습실', startIndex: 0)],
    ),
  );
  return (
    store,
    SaveRequest(
      tempPath: '/tmp/t.mp4',
      name: '여름_연습실_01',
      description: '  담담하게  ',
      scriptId: s.id,
      sceneId: s.scenes.first.id,
      takeNo: 1,
      durationMs: 1000,
    ),
  );
}

void main() {
  test('a failed file save writes no record', () async {
    final (store, req) = await seeded();
    final r = await TakeSaver(
      FakeMedia()..failSave = true,
      store.takes,
    ).save(req);
    expect(r, isA<FileSaveFailed>());
    expect(await store.takes.takesForScene(req.sceneId!), isEmpty);
  });

  test(
    'a failed record keeps the gallery file and retries only the record',
    () async {
      final (store, req) = await seeded();
      final media = FakeMedia()..suffix = ' (2)';
      final takes = FlakyTakes(store.takes);
      final saver = TakeSaver(media, takes);
      final first = await saver.save(req);
      expect(first, isA<RecordSaveFailed>());
      takes.fail = false;
      final second = await saver.save(
        req,
        alreadySaved: (first as RecordSaveFailed).video,
      );
      final take = (second as TakeSaved).take;
      expect((take.fileName, take.mediaUri, take.description),
          ('여름_연습실_01 (2)', 'content://media/1', '담담하게'));
      expect(await store.takes.takesForScene(req.sceneId!), hasLength(1));
      expect(media.saved, hasLength(1), reason: 'no second gallery copy');
    },
  );
}
