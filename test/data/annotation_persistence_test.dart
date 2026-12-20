import 'dart:io';

import 'package:cue/data/sqlite/database.dart';
import 'package:cue/data/sqlite/sql.dart' show schemaVersion;
import 'package:cue/data/sqlite/sqlite_repositories.dart';
import 'package:cue/domain/annotation.dart';
import 'package:cue/domain/new_script.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  late Directory dir;
  late String path;
  Database? active;
  setUp(() {
    sqfliteFfiInit();
    dir = Directory.systemTemp.createTempSync('cue_annotations');
    path = p.join(dir.path, 'cue.db');
  });
  tearDown(() async {
    await active?.close();
    dir.deleteSync(recursive: true);
  });

  test(
    'annotations and take descriptions survive reopen and scene merge',
    () async {
      var db = await openCueDatabase(factory: databaseFactoryFfi, path: path);
      active = db;
      var scripts = SqliteScriptRepository(Future.value(db));
      var annotations = SqliteAnnotationRepository(Future.value(db));
      var takes = SqliteTakeRepository(Future.value(db));
      final script = await scripts.createScript(
        const NewScript(
          title: '연습',
          sourceName: '연습.txt',
          sourceFormat: 'txt',
          paragraphs: ['지아: 기다렸어?', '민호: 응.'],
          scenes: [
            NewScene(name: '입구', startIndex: 0),
            NewScene(name: '복도', startIndex: 1),
          ],
        ),
      );
      final pid = script.paragraphs.last.id;
      await annotations.addHighlight(
        scriptId: script.id,
        paragraphId: pid,
        start: 0,
        end: 2,
        colorIndex: 3,
      );
      await annotations.addHighlight(
        scriptId: script.id,
        paragraphId: pid,
        start: 4,
        end: 6,
        underline: true,
      );
      final ink = InkStroke(
        id: 'stroke',
        scriptId: script.id,
        paragraphId: pid,
        points: const [InkPoint(.1, .2), InkPoint(.3, .4)],
        colorValue: 0xff315c9d,
        width: 2.1,
        canvasWidth: 390,
        fontSize: 16.5,
        lineSpacing: 1.85,
        createdAt: DateTime(2026),
      );
      await annotations.addInk(ink);
      final take = await takes.addTake(
        scriptId: script.id,
        sceneId: script.scenes.last.id,
        takeNo: 1,
        fileName: '연습',
        mediaUri: 'content://test',
        durationMs: 1000,
        description: '  담담하게  ',
      );
      expect(take.description, '담담하게');
      await takes.updateDescription(take.id, '  한 박자 쉬고  ');
      await scripts.mergeScenes(
        script.id,
        [script.scenes.first],
        {script.scenes.last.id: script.scenes.first.id},
      );
      await db.close();
      db = await openCueDatabase(factory: databaseFactoryFfi, path: path);
      active = db;
      scripts = SqliteScriptRepository(Future.value(db));
      annotations = SqliteAnnotationRepository(Future.value(db));
      takes = SqliteTakeRepository(Future.value(db));
      final highlights = await annotations.highlightsFor(script.id);
      expect(highlights.map((h) => (h.colorIndex, h.underline)), [
        (3, false),
        (0, true),
      ]);
      final savedInk = (await annotations.inksFor(script.id)).single;
      expect(savedInk.paragraphId, pid);
      expect(savedInk.points.map((point) => (point.x, point.y)), [
        (.1, .2),
        (.3, .4),
      ]);
      expect(
        (
          savedInk.canvasWidth,
          savedInk.fontSize,
          savedInk.lineSpacing,
          savedInk.colorValue,
          savedInk.width,
        ),
        (390, 16.5, 1.85, ink.colorValue, 2.1),
      );
      expect((await takes.getTake(take.id))!.description, '한 박자 쉬고');
      expect(
        (await takes.takesForScript(script.id)).single.description,
        '한 박자 쉬고',
      );
      expect(
        (await takes.takesForScene(script.scenes.first.id)).single.description,
        '한 박자 쉬고',
      );
      expect((await takes.recentTakes()).single.description, '한 박자 쉬고');
      await annotations.replaceMarks(script.id, [], []);
      expect(await annotations.highlightsFor(script.id), isEmpty);
      expect(await annotations.inksFor(script.id), isEmpty);
      await annotations.replaceMarks(script.id, highlights, [savedInk]);
      expect(
        (await annotations.highlightsFor(script.id)).map((h) => h.id),
        highlights.map((h) => h.id),
      );
      await expectLater(
        annotations.replaceMarks(script.id, [
          highlights.first,
          highlights.first,
        ], []),
        throwsA(isA<DatabaseException>()),
      );
      expect((await annotations.highlightsFor(script.id)).length, 2);
      expect((await annotations.inksFor(script.id)).single.id, savedInk.id);
      await annotations.deleteInk(ink.id);
      expect(await annotations.inksFor(script.id), isEmpty);
      await annotations.addInk(ink);
      await scripts.deleteScript(script.id);
      expect(await annotations.inksFor(script.id), isEmpty);
      expect(await annotations.highlightsFor(script.id), isEmpty);
    },
  );

  test(
    'version 1 migration preserves old highlights, selections, memos and takes',
    () async {
      final legacy = await databaseFactoryFfi.openDatabase(
        path,
        options: OpenDatabaseOptions(
          version: 1,
          onCreate: (db, _) async {
            for (final statement in legacySchema) {
              await db.execute(statement);
            }
            await db.rawInsert(
              "INSERT INTO scripts VALUES ('s','작품','작품.txt','txt',1,NULL,NULL,1,0)",
            );
            await db.rawInsert(
              "INSERT INTO paragraphs VALUES ('p','s',0,'민호: 응.',1)",
            );
            await db.rawInsert(
              "INSERT INTO scenes VALUES ('c','s',0,'복도','p')",
            );
            await db.rawInsert(
              "INSERT INTO highlights VALUES ('h','s','p',4,6,1)",
            );
            await db.rawInsert(
              "INSERT INTO memos VALUES ('m','s','p',4,6,'응.','쉼',1,1,1)",
            );
            await db.rawInsert(
              "INSERT INTO takes VALUES ('t','s','c',1,'테이크','content://old',1234,1,1)",
            );
          },
        ),
      );
      await legacy.close();
      final db = await openCueDatabase(factory: databaseFactoryFfi, path: path);
      active = db;
      final annotations = SqliteAnnotationRepository(Future.value(db));
      final highlight = (await annotations.highlightsFor('s')).single;
      expect(
        (
          highlight.id,
          highlight.colorIndex,
          highlight.underline,
          highlight.start,
          highlight.end,
        ),
        ('h', 0, false, 4, 6),
      );
      expect((await annotations.memosFor('s')).single.body, '쉼');
      expect(
        (await SqliteScriptRepository(Future.value(db)).getScript('s'))!
            .paragraphs
            .single
            .picked,
        true,
      );
      final takes = SqliteTakeRepository(Future.value(db));
      final take = (await takes.getTake('t'))!;
      expect(
        (take.fileName, take.mediaUri, take.isBest, take.description),
        ('테이크', 'content://old', true, ''),
      );
      await takes.updateDescription('t', '다시');
      expect((await takes.getTake('t'))!.description, '다시');
      expect(await annotations.inksFor('s'), isEmpty);
      expect(await db.getVersion(), schemaVersion);
    },
  );
}

// Frozen version 1 tables used by the queries above, independent of the new
// CREATE TABLE statements so migration coverage catches accidental rewrites.
const legacySchema = [
  'CREATE TABLE events (id TEXT PRIMARY KEY, title TEXT, day TEXT, start_minute INTEGER, place TEXT, scene_id TEXT, script_id TEXT, phone_event_id TEXT, sent_at INTEGER, created_at INTEGER, updated_at INTEGER)',
  'CREATE TABLE pending_phone_deletes (phone_event_id TEXT PRIMARY KEY)',
  'CREATE TABLE scripts (id TEXT PRIMARY KEY, title TEXT, source_name TEXT, source_format TEXT, created_at INTEGER, last_opened_at INTEGER, last_scene_id TEXT, display_mode INTEGER, hide_notes INTEGER)',
  'CREATE TABLE paragraphs (id TEXT PRIMARY KEY, script_id TEXT REFERENCES scripts(id), seq INTEGER, text TEXT, picked INTEGER)',
  'CREATE TABLE scenes (id TEXT PRIMARY KEY, script_id TEXT REFERENCES scripts(id), seq INTEGER, name TEXT, start_paragraph_id TEXT REFERENCES paragraphs(id))',
  'CREATE TABLE highlights (id TEXT PRIMARY KEY, script_id TEXT, paragraph_id TEXT, start INTEGER, end INTEGER, created_at INTEGER)',
  'CREATE TABLE memos (id TEXT PRIMARY KEY, script_id TEXT, paragraph_id TEXT, start INTEGER, end INTEGER, quote TEXT, body TEXT, remind_before_shoot INTEGER, created_at INTEGER, updated_at INTEGER)',
  'CREATE TABLE takes (id TEXT PRIMARY KEY, script_id TEXT, scene_id TEXT, take_no INTEGER, file_name TEXT, media_uri TEXT, duration_ms INTEGER, is_best INTEGER, created_at INTEGER)',
  'CREATE TABLE take_lines (take_id TEXT, seq INTEGER, paragraph_id TEXT)',
  'CREATE TABLE take_notes (id TEXT PRIMARY KEY, take_id TEXT REFERENCES takes(id) ON DELETE CASCADE, position_ms INTEGER, body TEXT, created_at INTEGER)',
  'CREATE TABLE todos (id TEXT PRIMARY KEY, day TEXT, text TEXT, done INTEGER, seq INTEGER, created_at INTEGER)',
];
