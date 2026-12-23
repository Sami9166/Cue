import 'dart:async';

import 'package:cue/data/providers.dart';
import 'package:cue/data/sqlite/sqlite_repositories.dart';
import 'package:cue/domain/annotation.dart';
import 'package:cue/domain/new_script.dart';
import 'package:cue/domain/script.dart';
import 'package:cue/ui/reading/reading_controller.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/test_store.dart';

class _DelayedScripts extends SqliteScriptRepository {
  _DelayedScripts(super.db);
  Completer<void>? release;
  final loading = Completer<void>();

  @override
  Future<Script?> getScriptOutline(String id) async {
    final script = await super.getScriptOutline(id);
    final pending = release;
    if (pending != null) {
      loading.complete();
      await pending.future;
    }
    return script;
  }
}

void main() {
  test('a script reload cannot overwrite ink saved while it awaits', () async {
    final store = TestStore();
    final scripts = _DelayedScripts(store.db);
    final script = await scripts.createScript(
      const NewScript(
        title: '연습',
        sourceName: '연습.txt',
        sourceFormat: 'txt',
        paragraphs: ['지아: 같이 가자.'],
        scenes: [NewScene(name: '첫 씬', startIndex: 0)],
      ),
    );
    final c = ProviderContainer(
      overrides: [
        databaseProvider.overrideWithValue(store.db),
        scriptRepositoryProvider.overrideWithValue(scripts),
      ],
    );
    addTearDown(c.dispose);
    c.listen(readingProvider(script.id), (_, _) {});
    await c.read(readingProvider(script.id).future);
    final ctrl = c.read(readingProvider(script.id).notifier);
    scripts.release = Completer<void>();
    final toggle = ctrl.toggleHideNotes();
    await scripts.loading.future;
    await ctrl.addInk(
      InkStroke(
        id: 'during-reload',
        scriptId: script.id,
        paragraphId: script.paragraphs.single.id,
        points: const [InkPoint(.1, .1)],
        colorValue: 0xFF20221F,
        width: 2.1,
        canvasWidth: 352,
        fontSize: 16.5,
        lineSpacing: 1.85,
        createdAt: DateTime(2026),
      ),
    );
    scripts.release!.complete();
    await toggle;
    expect(
      c.read(readingProvider(script.id)).requireValue.inks.single.id,
      'during-reload',
    );
    await ctrl.undo();
    await ctrl.redo();
    expect(
      (await store.annotations.inksFor(script.id)).single.id,
      'during-reload',
    );
  });
}
