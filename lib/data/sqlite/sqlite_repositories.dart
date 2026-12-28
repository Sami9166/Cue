// SQLite repositories. This file is only the Dart around the SQL: it runs the
// statements from sql.dart (written by the project owner), fills their `?`
// params in the documented order, and turns rows into app objects. Rules the
// memory version checks (blank titles, missing rows) are checked here too, so
// both behave the same.

import 'dart:convert';

import 'package:sqflite/sqflite.dart';
import 'package:uuid/uuid.dart';

import '../../domain/annotation.dart';
import '../../domain/new_script.dart';
import '../../domain/paragraph_edit.dart';
import '../../domain/schedule.dart';
import '../../domain/script.dart';
import '../../domain/take.dart';
import '../repositories.dart';
import 'database.dart';
import 'sql.dart' as sql;

const _uuid = Uuid();

/// The statement, or a clear stop naming the slot in sql.dart that is still empty.
String _q(String statement, String name) => statement.trim().isEmpty
    ? throw StateError('lib/data/sqlite/sql.dart의 $name 이(가) 비어 있어요.')
    : statement;

int _ms(DateTime t) => t.millisecondsSinceEpoch;
DateTime _time(Object? v) =>
    DateTime.fromMillisecondsSinceEpoch((v as num).toInt());
DateTime? _timeOrNull(Object? v) => v == null ? null : _time(v);
int _int(Object? v) => (v as num).toInt();
bool _bool(Object? v) => _int(v) != 0;
int _flag(bool v) => v ? 1 : 0;

class SqliteScriptRepository implements ScriptRepository {
  SqliteScriptRepository(this._db);
  final Future<Database> _db;

  @override
  Future<List<ScriptSummary>> listScripts() async => [
    for (final r in await (await _db).rawQuery(
      _q(sql.selectScriptList, 'selectScriptList'),
    ))
      ScriptSummary(
        id: r['id'] as String,
        title: r['title'] as String,
        sceneCount: _int(r['scene_count']),
        memoCount: _int(r['memo_count']),
        takeCount: _int(r['take_count']),
        createdAt: _time(r['created_at']),
        lastOpenedAt: _timeOrNull(r['last_opened_at']),
      ),
  ];

  @override
  Future<Script?> getScript(String id) async {
    final db = await _db;
    final head = await db.rawQuery(_q(sql.selectScript, 'selectScript'), [id]);
    if (head.isEmpty) return null;
    final s = head.first;
    return Script(
      id: s['id'] as String,
      title: s['title'] as String,
      sourceName: s['source_name'] as String,
      sourceFormat: s['source_format'] as String,
      missedPages: (jsonDecode(s['missed_pages'] as String) as List)
          .cast<int>(),
      appendWarnings: (jsonDecode(s['append_warnings'] as String) as List)
          .cast<String>(),
      createdAt: _time(s['created_at']),
      lastOpenedAt: _timeOrNull(s['last_opened_at']),
      lastSceneId: s['last_scene_id'] as String?,
      display: DialogueDisplay.fromCode(_int(s['display_mode'])),
      hideNotes: _bool(s['hide_notes']),
      paragraphs: [
        for (final r in await db.rawQuery(
          _q(sql.selectParagraphs, 'selectParagraphs'),
          [id],
        ))
          Paragraph(
            id: r['id'] as String,
            seq: _int(r['seq']),
            text: r['text'] as String,
            picked: _bool(r['picked']),
            speakerOverride: r['speaker_override'] as String?,
          ),
      ],
      scenes: [
        for (final r in await db.rawQuery(
          _q(sql.selectScenes, 'selectScenes'),
          [id],
        ))
          Scene(
            id: r['id'] as String,
            seq: _int(r['seq']),
            name: r['name'] as String,
            startParagraphId: r['start_paragraph_id'] as String,
          ),
      ],
    );
  }

  @override
  Future<Script?> getScriptOutline(String id) async {
    final db = await _db;
    final head = await db.rawQuery(_q(sql.selectScript, 'selectScript'), [id]);
    if (head.isEmpty) return null;
    final s = head.first;
    return Script(
      id: s['id'] as String,
      title: s['title'] as String,
      sourceName: s['source_name'] as String,
      sourceFormat: s['source_format'] as String,
      missedPages: (jsonDecode(s['missed_pages'] as String) as List)
          .cast<int>(),
      appendWarnings: (jsonDecode(s['append_warnings'] as String) as List)
          .cast<String>(),
      createdAt: _time(s['created_at']),
      lastOpenedAt: _timeOrNull(s['last_opened_at']),
      lastSceneId: s['last_scene_id'] as String?,
      display: DialogueDisplay.fromCode(_int(s['display_mode'])),
      hideNotes: _bool(s['hide_notes']),
      paragraphs: const [],
      scenes: [
        for (final r in await db.rawQuery(
          _q(sql.selectScenes, 'selectScenes'),
          [id],
        ))
          Scene(
            id: r['id'] as String,
            seq: _int(r['seq']),
            name: r['name'] as String,
            startParagraphId: r['start_paragraph_id'] as String,
          ),
      ],
    );
  }

  @override
  Future<List<Paragraph>> paragraphsForScene(
    String scriptId,
    String sceneId,
  ) async => [
    for (final r in await (await _db).rawQuery(
      _q(sql.selectSceneParagraphs, 'selectSceneParagraphs'),
      [sceneId, scriptId],
    ))
      Paragraph(
        id: r['id'] as String,
        seq: _int(r['seq']),
        text: r['text'] as String,
        picked: _bool(r['picked']),
        speakerOverride: r['speaker_override'] as String?,
      ),
  ];

  @override
  Future<Script> createScript(NewScript n) async {
    final title = n.title.trim();
    if (title.isEmpty) throw const RepositoryException('대본 제목을 입력해 주세요.');
    if (n.paragraphs.isEmpty) throw const RepositoryException('본문이 비어 있어요.');
    final scriptId = _uuid.v4();
    final paraIds = [for (final _ in n.paragraphs) _uuid.v4()];
    await (await _db).transaction((txn) async {
      await txn.rawInsert(_q(sql.insertScript, 'insertScript'), [
        scriptId,
        title,
        n.sourceName,
        n.sourceFormat,
        jsonEncode(n.missedPages),
        _ms(cueNow()),
        0,
        0,
      ]);
      final batch = txn.batch();
      for (var i = 0; i < n.paragraphs.length; i++) {
        batch.rawInsert(_q(sql.insertParagraph, 'insertParagraph'), [
          paraIds[i],
          scriptId,
          i,
          n.paragraphs[i],
          0,
        ]);
      }
      for (var i = 0; i < n.scenes.length; i++) {
        batch.rawInsert(_q(sql.insertScene, 'insertScene'), [
          _uuid.v4(),
          scriptId,
          i,
          n.scenes[i].name,
          paraIds[n.scenes[i].startIndex],
        ]);
      }
      await batch.commit(noResult: true);
      if (n.sourceWarnings.isNotEmpty) {
        await txn.update(
          'scripts',
          {'append_warnings': jsonEncode(n.sourceWarnings)},
          where: 'id = ?',
          whereArgs: [scriptId],
        );
      }
      for (final job in n.sourceJobs) {
        await txn.delete('import_jobs', where: 'id = ?', whereArgs: [job]);
      }
      if (n.importJobId != null) {
        await txn.delete(
          'import_jobs',
          where: 'id = ?',
          whereArgs: [n.importJobId],
        );
      }
    });
    return (await getScript(scriptId))!;
  }

  @override
  Future<void> appendScenes(
    Script target,
    NewScript part, {
    List<String> warnings = const [],
  }) async {
    if (part.paragraphs.isEmpty ||
        part.scenes.isEmpty ||
        part.scenes.first.startIndex != 0) {
      throw const RepositoryException('이어 붙일 대본에 내용이 없어요.');
    }
    final id = target.id;
    final ids = [for (final _ in part.paragraphs) _uuid.v4()];
    await (await _db).transaction((txn) async {
      final counts = await txn.rawQuery(
        'SELECT (SELECT COUNT(*) FROM paragraphs WHERE script_id = ?) AS p, '
        '(SELECT COUNT(*) FROM scenes WHERE script_id = ?) AS s FROM scripts WHERE id = ?',
        [id, id, id],
      );
      if (counts.isEmpty ||
          counts.first['p'] != target.paragraphs.length ||
          counts.first['s'] != target.scenes.length) {
        throw const RepositoryException('대본이 변경됐어요. 다시 확인해 주세요.');
      }
      final batch = txn.batch();
      for (var i = 0; i < ids.length; i++) {
        batch.rawInsert(sql.insertParagraph, [
          ids[i],
          id,
          target.paragraphs.length + i,
          part.paragraphs[i],
          0,
        ]);
      }
      for (var i = 0; i < part.scenes.length; i++) {
        final scene = part.scenes[i];
        batch.rawInsert(sql.insertScene, [
          _uuid.v4(),
          id,
          target.scenes.length + i,
          scene.name,
          ids[scene.startIndex],
        ]);
      }
      final notices = [
        ...target.appendWarnings,
        if (part.missedPages.isNotEmpty)
          '${part.sourceName}\n${missedPageMessage(part.missedPages)}',
        ...warnings,
      ];
      if (notices.isNotEmpty) {
        batch.update(
          'scripts',
          {'append_warnings': jsonEncode(notices)},
          where: 'id = ?',
          whereArgs: [id],
        );
      }
      if (part.importJobId != null) {
        batch.delete(
          'import_jobs',
          where: 'id = ?',
          whereArgs: [part.importJobId],
        );
      }
      await batch.commit(noResult: true);
    });
  }

  @override
  Future<void> renameScript(String id, String title) async {
    final t = title.trim();
    if (t.isEmpty) throw const RepositoryException('대본 제목을 입력해 주세요.');
    final n = await (await _db).rawUpdate(
      _q(sql.updateScriptTitle, 'updateScriptTitle'),
      [t, id],
    );
    if (n == 0) throw const RepositoryException('대본을 찾을 수 없어요.');
  }

  @override
  Future<void> deleteScript(String id) async =>
      (await _db).rawDelete(_q(sql.deleteScript, 'deleteScript'), [id]);

  @override
  Future<int> mergeScenes(
    String scriptId,
    List<Scene> scenes,
    Map<String, String> takeMoves,
  ) async {
    final db = await _db;
    return db.transaction((txn) async {
      final scripts = await txn.rawQuery(_q(sql.selectScript, 'selectScript'), [
        scriptId,
      ]);
      if (scripts.isEmpty) throw const RepositoryException('대본을 찾을 수 없어요.');
      final paragraphs = await txn.rawQuery(
        _q(sql.selectParagraphs, 'selectParagraphs'),
        [scriptId],
      );
      if (scenes.isEmpty ||
          paragraphs.isEmpty ||
          scenes.first.startParagraphId != paragraphs.first['id']) {
        throw const RepositoryException('첫 씬은 첫 문단에서 시작해야 해요.');
      }
      final existing = {
        for (final row in await txn.rawQuery(
          _q(sql.selectScenes, 'selectScenes'),
          [scriptId],
        ))
          row['id'] as String,
      };
      final kept = {for (final scene in scenes) scene.id};
      if (kept.length != scenes.length)
        throw const RepositoryException('씬 구성을 저장할 수 없어요.');
      if (takeMoves.keys
              .toSet()
              .difference(existing.difference(kept))
              .isNotEmpty ||
          existing
              .difference(kept)
              .difference(takeMoves.keys.toSet())
              .isNotEmpty ||
          takeMoves.values.any((id) => !kept.contains(id)) ||
          takeMoves.values.any((id) => takeMoves.containsKey(id))) {
        throw const RepositoryException('테이크를 옮길 씬을 찾을 수 없어요.');
      }
      var movedCount = 0;
      for (final entry in takeMoves.entries) {
        final rows = await txn.rawQuery(
          _q(sql.selectTakeNumbersForScene, 'selectTakeNumbersForScene'),
          [entry.key],
        );
        final targetRows = await txn.rawQuery(
          _q(sql.selectTakeNumbersForScene, 'selectTakeNumbersForScene'),
          [entry.value],
        );
        var next = targetRows.fold<int>(
          0,
          (max, row) =>
              (row['take_no'] as int) > max ? row['take_no'] as int : max,
        );
        for (final row in rows) {
          await txn.rawUpdate(
            _q(sql.updateTakeSceneAndNumber, 'updateTakeSceneAndNumber'),
            [entry.value, ++next, row['id']],
          );
          movedCount++;
        }
      }
      for (final id in existing.difference(kept)) {
        await txn.rawDelete(_q(sql.deleteScene, 'deleteScene'), [id]);
      }
      for (var i = 0; i < scenes.length; i++) {
        final scene = scenes[i];
        if (existing.contains(scene.id)) {
          await txn.rawUpdate(_q(sql.updateScene, 'updateScene'), [
            i,
            scene.name,
            scene.startParagraphId,
            scene.id,
          ]);
        } else {
          await txn.rawInsert(_q(sql.insertScene, 'insertScene'), [
            scene.id,
            scriptId,
            i,
            scene.name,
            scene.startParagraphId,
          ]);
        }
      }
      return movedCount;
    });
  }

  @override
  Future<({bool solo, Set<String>? other})> scenePicks(String sceneId) async {
    final row = (await (await _db).query(
      'scenes',
      columns: ['solo', 'other_picks'],
      where: 'id = ?',
      whereArgs: [sceneId],
    )).single;
    final other = row['other_picks'] as String?;
    return (
      solo: _bool(row['solo']),
      other: other == null
          ? null
          : (jsonDecode(other) as List).cast<String>().toSet(),
    );
  }

  @override
  Future<void> setPicked(
    String scriptId,
    Map<String, bool> changes, {
    ({String sceneId, bool solo, Set<String>? other})? mode,
  }) async {
    await (await _db).transaction((txn) async {
      if (mode != null) {
        final updated = await txn.update(
          'scenes',
          {
            'solo': _flag(mode.solo),
            'other_picks': mode.other == null
                ? null
                : jsonEncode(mode.other!.toList()),
          },
          where: 'id = ? AND script_id = ?',
          whereArgs: [mode.sceneId, scriptId],
        );
        if (updated != 1) throw const RepositoryException('씬을 찾을 수 없어요.');
      }
      final batch = txn.batch();
      changes.forEach(
        (id, picked) => batch.rawUpdate(_q(sql.updatePicked, 'updatePicked'), [
          _flag(picked),
          id,
        ]),
      );
      await batch.commit(noResult: true);
    });
  }

  @override
  Future<void> setSpeaker(
    String scriptId,
    Set<String> ids,
    String? speaker,
  ) async {
    if (ids.isEmpty) return;
    await (await _db).transaction((txn) async {
      final batch = txn.batch();
      for (final id in ids) {
        batch.update(
          'paragraphs',
          {'speaker_override': speaker, if (speaker == '') 'picked': 0},
          where: 'script_id = ? AND id = ?',
          whereArgs: [scriptId, id],
        );
      }
      final counts = await batch.commit();
      if (counts.any((count) => count != 1)) {
        throw const RepositoryException('수정할 대사를 찾을 수 없어요.');
      }
    });
  }

  @override
  Future<Set<String>> editParagraphTexts(
    String scriptId,
    Map<String, ({String expectedText, String text})> changes,
  ) async {
    if (changes.isEmpty) return {};
    return (await _db).transaction((txn) async {
      final edited = <String>{};
      for (final MapEntry(key: paragraphId, value: (:expectedText, :text))
          in changes.entries) {
        final rows = await txn.query(
          'paragraphs',
          columns: ['text'],
          where: 'script_id = ? AND id = ?',
          whereArgs: [scriptId, paragraphId],
        );
        if (rows.isEmpty) {
          throw const RepositoryException('수정할 문단을 찾을 수 없어요.');
        }
        if (rows.single['text'] != expectedText) {
          throw const RepositoryException('본문이 이미 바뀌었어요. 입력을 복사한 뒤 다시 열어 주세요.');
        }
        if (text == expectedText) continue;
        if (text.trim().isEmpty || text.contains(RegExp(r'[\r\n]'))) {
          throw const RepositoryException('한 문단의 본문을 한 줄로 입력해 주세요.');
        }
        final edit = ParagraphEdit(expectedText, text);
        for (final table in ['highlights', 'memos']) {
          final marks = await txn.query(
            table,
            columns: ['id', 'start', 'end'],
            where: 'script_id = ? AND paragraph_id = ?',
            whereArgs: [scriptId, paragraphId],
          );
          final batch = txn.batch();
          for (final mark in marks) {
            final start = _int(mark['start']);
            final end = _int(mark['end']);
            final moved = edit.moveRange(start, end);
            if (moved.start == start && moved.end == end) continue;
            batch.update(
              table,
              {'start': moved.start, 'end': moved.end},
              where: 'id = ?',
              whereArgs: [mark['id']],
            );
          }
          await batch.commit(noResult: true);
        }
        await txn.update(
          'paragraphs',
          {'text': text},
          where: 'script_id = ? AND id = ?',
          whereArgs: [scriptId, paragraphId],
        );
        edited.add(paragraphId);
      }
      return edited;
    });
  }

  @override
  Future<void> setToggles(
    String scriptId, {
    DialogueDisplay? display,
    bool? hideNotes,
  }) async {
    final db = await _db;
    final rows = await db.rawQuery(_q(sql.selectScript, 'selectScript'), [
      scriptId,
    ]);
    if (rows.isEmpty) throw const RepositoryException('대본을 찾을 수 없어요.');
    await db.rawUpdate(_q(sql.updateToggles, 'updateToggles'), [
      display?.code ?? _int(rows.first['display_mode']),
      _flag(hideNotes ?? _bool(rows.first['hide_notes'])),
      scriptId,
    ]);
  }

  @override
  Future<void> markOpened(String scriptId, String sceneId) async {
    final n = await (await _db).rawUpdate(
      _q(sql.updateOpened, 'updateOpened'),
      [_ms(cueNow()), sceneId, scriptId],
    );
    if (n == 0) throw const RepositoryException('대본을 찾을 수 없어요.');
  }
}

Highlight _highlight(Map<String, Object?> r) => Highlight(
  id: r['id'] as String,
  scriptId: r['script_id'] as String,
  paragraphId: r['paragraph_id'] as String,
  start: _int(r['start']),
  end: _int(r['end']),
  createdAt: _time(r['created_at']),
  colorIndex: _int(r['color_index']),
  underline: _bool(r['underline']),
);

Memo _memo(Map<String, Object?> r) => Memo(
  id: r['id'] as String,
  scriptId: r['script_id'] as String,
  paragraphId: r['paragraph_id'] as String,
  start: _int(r['start']),
  end: _int(r['end']),
  quote: r['quote'] as String,
  body: r['body'] as String,
  remindBeforeShoot: _bool(r['remind_before_shoot']),
  createdAt: _time(r['created_at']),
  updatedAt: _time(r['updated_at']),
);

class SqliteAnnotationRepository implements AnnotationRepository {
  SqliteAnnotationRepository(this._db);
  final Future<Database> _db;

  @override
  Future<SceneAnnotations> annotationsForScene(
    String scriptId,
    String sceneId,
  ) async {
    final db = await _db;
    final args = [scriptId, sceneId, scriptId];
    return (
      highlights: [
        for (final r in await db.rawQuery(
          _q(sql.selectSceneHighlights, 'selectSceneHighlights'),
          args,
        ))
          _highlight(r),
      ],
      memos: [
        for (final r in await db.rawQuery(
          _q(sql.selectSceneMemos, 'selectSceneMemos'),
          args,
        ))
          _memo(r),
      ],
      inks: [
        for (final r in await db.rawQuery(
          _q(sql.selectSceneInk, 'selectSceneInk'),
          args,
        ))
          InkStroke(
            id: r['id'] as String,
            scriptId: r['script_id'] as String,
            paragraphId: r['paragraph_id'] as String,
            points: [
              for (final p in jsonDecode(r['points'] as String) as List)
                InkPoint((p[0] as num).toDouble(), (p[1] as num).toDouble()),
            ],
            colorValue: _int(r['color_value']),
            width: (r['width'] as num).toDouble(),
            canvasWidth: (r['canvas_width'] as num).toDouble(),
            fontSize: (r['font_size'] as num).toDouble(),
            lineSpacing: (r['line_spacing'] as num).toDouble(),
            createdAt: _time(r['created_at']),
          ),
      ],
    );
  }

  @override
  Future<List<Highlight>> highlightsFor(String scriptId) async => [
    for (final r in await (await _db).rawQuery(
      _q(sql.selectHighlights, 'selectHighlights'),
      [scriptId],
    ))
      _highlight(r),
  ];

  @override
  Future<Highlight> addHighlight({
    required String scriptId,
    required String paragraphId,
    required int start,
    required int end,
    int colorIndex = 0,
    bool underline = false,
  }) async {
    if (end <= start) throw const RepositoryException('선택한 글자가 없어요.');
    if (colorIndex < 0 || colorIndex > 3)
      throw const RepositoryException('형광펜 색상을 확인해 주세요.');
    final h = Highlight(
      id: _uuid.v4(),
      scriptId: scriptId,
      paragraphId: paragraphId,
      start: start,
      end: end,
      createdAt: cueNow(),
      colorIndex: colorIndex,
      underline: underline,
    );
    await (await _db).rawInsert(_q(sql.insertHighlight, 'insertHighlight'), [
      h.id,
      scriptId,
      paragraphId,
      start,
      end,
      _ms(h.createdAt),
      colorIndex,
      _flag(underline),
    ]);
    return h;
  }

  @override
  Future<List<InkStroke>> inksFor(String scriptId) async => [
    for (final r in await (await _db).rawQuery(sql.selectInk, [scriptId]))
      InkStroke(
        id: r['id'] as String,
        scriptId: r['script_id'] as String,
        paragraphId: r['paragraph_id'] as String,
        points: [
          for (final p in jsonDecode(r['points'] as String) as List)
            InkPoint((p[0] as num).toDouble(), (p[1] as num).toDouble()),
        ],
        colorValue: _int(r['color_value']),
        width: (r['width'] as num).toDouble(),
        canvasWidth: (r['canvas_width'] as num).toDouble(),
        fontSize: (r['font_size'] as num).toDouble(),
        lineSpacing: (r['line_spacing'] as num).toDouble(),
        createdAt: _time(r['created_at']),
      ),
  ];

  @override
  Future<void> addInk(InkStroke stroke) async {
    final validSize = [
      stroke.width,
      stroke.canvasWidth,
      stroke.fontSize,
      stroke.lineSpacing,
    ].every((v) => v.isFinite && v > 0);
    if (stroke.points.isEmpty ||
        !validSize ||
        stroke.points.any((p) => !p.x.isFinite || !p.y.isFinite)) {
      throw const RepositoryException('필기 데이터를 저장할 수 없어요.');
    }
    final db = await _db;
    final anchor = await db.rawQuery(
      'SELECT id FROM paragraphs WHERE id = ? AND script_id = ?',
      [stroke.paragraphId, stroke.scriptId],
    );
    if (anchor.isEmpty) throw const RepositoryException('필기할 대사를 찾을 수 없어요.');
    await db.rawInsert(sql.insertInk, [
      stroke.id,
      stroke.scriptId,
      stroke.paragraphId,
      jsonEncode([
        for (final p in stroke.points) [p.x, p.y],
      ]),
      stroke.colorValue,
      stroke.width,
      stroke.canvasWidth,
      stroke.fontSize,
      stroke.lineSpacing,
      _ms(stroke.createdAt),
    ]);
  }

  @override
  Future<void> deleteInk(String id) async =>
      (await _db).rawDelete(sql.deleteInk, [id]);

  @override
  Future<void> replaceMarks(
    String scriptId,
    List<Highlight> highlights,
    List<InkStroke> inks,
  ) async {
    if (highlights.any(
          (h) =>
              h.scriptId != scriptId ||
              h.end <= h.start ||
              h.colorIndex < 0 ||
              h.colorIndex > 3,
        ) ||
        inks.any(
          (s) =>
              s.scriptId != scriptId ||
              s.points.isEmpty ||
              [
                s.width,
                s.canvasWidth,
                s.fontSize,
                s.lineSpacing,
              ].any((v) => !v.isFinite || v <= 0) ||
              s.points.any((p) => !p.x.isFinite || !p.y.isFinite),
        )) {
      throw const RepositoryException('필기 데이터를 복원할 수 없어요.');
    }
    await (await _db).transaction((txn) async {
      final rows = await txn.rawQuery(sql.selectParagraphs, [scriptId]);
      final ids = {for (final row in rows) row['id']};
      if (highlights.any((h) => !ids.contains(h.paragraphId)) ||
          inks.any((s) => !ids.contains(s.paragraphId))) {
        throw const RepositoryException('필기할 대사를 찾을 수 없어요.');
      }
      await txn.rawDelete('DELETE FROM highlights WHERE script_id = ?', [
        scriptId,
      ]);
      await txn.rawDelete('DELETE FROM ink_strokes WHERE script_id = ?', [
        scriptId,
      ]);
      for (final h in highlights) {
        await txn.rawInsert(sql.insertHighlight, [
          h.id,
          h.scriptId,
          h.paragraphId,
          h.start,
          h.end,
          _ms(h.createdAt),
          h.colorIndex,
          _flag(h.underline),
        ]);
      }
      for (final s in inks) {
        await txn.rawInsert(sql.insertInk, [
          s.id,
          s.scriptId,
          s.paragraphId,
          jsonEncode([
            for (final p in s.points) [p.x, p.y],
          ]),
          s.colorValue,
          s.width,
          s.canvasWidth,
          s.fontSize,
          s.lineSpacing,
          _ms(s.createdAt),
        ]);
      }
    });
  }

  @override
  Future<void> replaceSceneMarks(
    String scriptId,
    String sceneId,
    List<Highlight> highlights,
    List<InkStroke> inks,
  ) async {
    final invalidHighlight = highlights.any(
      (h) =>
          h.scriptId != scriptId ||
          h.end <= h.start ||
          h.colorIndex < 0 ||
          h.colorIndex > 3,
    );
    final invalidInk = inks.any(
      (s) =>
          s.scriptId != scriptId ||
          s.points.isEmpty ||
          [
            s.width,
            s.canvasWidth,
            s.fontSize,
            s.lineSpacing,
          ].any((v) => !v.isFinite || v <= 0) ||
          s.points.any((p) => !p.x.isFinite || !p.y.isFinite),
    );
    if (invalidHighlight || invalidInk) {
      throw const RepositoryException('필기 데이터를 복원할 수 없어요.');
    }

    final db = await _db;
    await db.transaction((txn) async {
      final rows = await txn.rawQuery(
        _q(sql.selectSceneParagraphs, 'selectSceneParagraphs'),
        [sceneId, scriptId],
      );
      final ids = {for (final row in rows) row['id']};
      if (highlights.any((h) => !ids.contains(h.paragraphId)) ||
          inks.any((s) => !ids.contains(s.paragraphId))) {
        throw const RepositoryException('필기할 대사를 찾을 수 없어요.');
      }
      final args = [scriptId, sceneId, scriptId];
      await txn.rawDelete(
        _q(sql.deleteSceneHighlights, 'deleteSceneHighlights'),
        args,
      );
      await txn.rawDelete(_q(sql.deleteSceneInk, 'deleteSceneInk'), args);
      for (final h in highlights) {
        await txn.rawInsert(sql.insertHighlight, [
          h.id,
          h.scriptId,
          h.paragraphId,
          h.start,
          h.end,
          _ms(h.createdAt),
          h.colorIndex,
          _flag(h.underline),
        ]);
      }
      for (final s in inks) {
        await txn.rawInsert(sql.insertInk, [
          s.id,
          s.scriptId,
          s.paragraphId,
          jsonEncode([
            for (final p in s.points) [p.x, p.y],
          ]),
          s.colorValue,
          s.width,
          s.canvasWidth,
          s.fontSize,
          s.lineSpacing,
          _ms(s.createdAt),
        ]);
      }
    });
  }

  @override
  Future<void> deleteHighlight(String id) async =>
      (await _db).rawDelete(_q(sql.deleteHighlight, 'deleteHighlight'), [id]);

  @override
  Future<List<Memo>> memosFor(String scriptId) async => [
    for (final r in await (await _db).rawQuery(
      _q(sql.selectMemos, 'selectMemos'),
      [scriptId],
    ))
      _memo(r),
  ];

  @override
  Future<List<Memo>> recentMemos({int limit = 20}) async => [
    for (final r in await (await _db).rawQuery(
      _q(sql.selectRecentMemos, 'selectRecentMemos'),
      [limit],
    ))
      _memo(r),
  ];

  @override
  Future<Memo> addMemo({
    required String scriptId,
    required String paragraphId,
    required int start,
    required int end,
    required String quote,
    required String body,
    required bool remindBeforeShoot,
  }) async {
    final now = cueNow();
    final m = Memo(
      id: _uuid.v4(),
      scriptId: scriptId,
      paragraphId: paragraphId,
      start: start,
      end: end,
      quote: quote,
      body: body,
      remindBeforeShoot: remindBeforeShoot,
      createdAt: now,
      updatedAt: now,
    );
    await (await _db).rawInsert(_q(sql.insertMemo, 'insertMemo'), [
      m.id,
      scriptId,
      paragraphId,
      start,
      end,
      quote,
      body,
      _flag(remindBeforeShoot),
      _ms(now),
      _ms(now),
    ]);
    return m;
  }

  @override
  Future<void> updateMemo(Memo memo) async {
    final n = await (await _db).rawUpdate(_q(sql.updateMemo, 'updateMemo'), [
      memo.body,
      _flag(memo.remindBeforeShoot),
      _ms(cueNow()),
      memo.id,
    ]);
    if (n == 0) throw const RepositoryException('메모를 찾을 수 없어요.');
  }

  @override
  Future<void> deleteMemo(String id) async =>
      (await _db).rawDelete(_q(sql.deleteMemo, 'deleteMemo'), [id]);
}

TakeNote _note(Map<String, Object?> r) => TakeNote(
  id: r['id'] as String,
  takeId: r['take_id'] as String,
  positionMs: _int(r['position_ms']),
  body: r['body'] as String,
  createdAt: _time(r['created_at']),
);

class SqliteTakeRepository implements TakeRepository {
  SqliteTakeRepository(this._db);
  final Future<Database> _db;

  Future<List<Take>> _takes(
    String statement,
    String name,
    List<Object?> args,
  ) async {
    final db = await _db;
    final rows = await db.rawQuery(_q(statement, name), args);
    // All lines in a few queries instead of one per take.
    final lines = <String, List<String>>{};
    const chunk = 500; // under SQLite's 999 bound parameters
    for (var i = 0; i < rows.length; i += chunk) {
      final ids = [for (final r in rows.skip(i).take(chunk)) r['id'] as String];
      for (final l in await db.rawQuery(
        sql.selectTakeLinesFor(ids.length),
        ids,
      )) {
        (lines[l['take_id'] as String] ??= []).add(l['paragraph_id'] as String);
      }
    }
    return [
      for (final r in rows)
        Take(
          id: r['id'] as String,
          scriptId: r['script_id'] as String?,
          sceneId: r['scene_id'] as String?,
          takeNo: _int(r['take_no']),
          fileName: r['file_name'] as String,
          description: r['description'] as String,
          mediaUri: r['media_uri'] as String,
          durationMs: _int(r['duration_ms']),
          isBest: _bool(r['is_best']),
          lineIds: lines[r['id']] ?? const [],
          createdAt: _time(r['created_at']),
        ),
    ];
  }

  @override
  Future<Take?> getTake(String takeId) async =>
      (await _takes(sql.selectTake, 'selectTake', [takeId])).firstOrNull;

  @override
  Future<List<Take>> takesForScene(String sceneId) =>
      _takes(sql.selectTakesForScene, 'selectTakesForScene', [sceneId]);

  @override
  Future<List<Take>> takesForScript(String scriptId) =>
      _takes(sql.selectTakesForScript, 'selectTakesForScript', [scriptId]);

  @override
  Future<List<Take>> recentTakes({int limit = 20}) =>
      _takes(sql.selectRecentTakes, 'selectRecentTakes', [limit]);

  @override
  Future<int> nextTakeNo(String? sceneId) async {
    final rows = await (await _db).rawQuery(
      _q(sql.selectMaxTakeNo, 'selectMaxTakeNo'),
      [sceneId],
    );
    final max = rows.isEmpty ? null : rows.first['max_no'];
    return (max == null ? 0 : _int(max)) + 1;
  }

  @override
  Future<int> countTakes() async => _int(
    (await (await _db).rawQuery(_q(sql.countTakes, 'countTakes'))).first['n'],
  );

  @override
  Future<int> countFreeTakes(DateTime from, DateTime to) async => _int(
    (await (await _db).rawQuery(
      _q(sql.countFreeTakesBetween, 'countFreeTakesBetween'),
      [_ms(from), _ms(to)],
    )).first['n'],
  );

  @override
  Future<Map<String, int>> noteCounts() async => {
    for (final r in await (await _db).rawQuery(
      _q(sql.selectNoteCounts, 'selectNoteCounts'),
    ))
      r['take_id'] as String: _int(r['n']),
  };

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
  }) async {
    final t = Take(
      id: _uuid.v4(),
      scriptId: scriptId,
      sceneId: sceneId,
      takeNo: takeNo,
      fileName: fileName,
      description: description.trim(),
      mediaUri: mediaUri,
      durationMs: durationMs,
      lineIds: List.of(lineIds),
      createdAt: cueNow(),
    );
    await (await _db).transaction((txn) async {
      await txn.rawInsert(_q(sql.insertTake, 'insertTake'), [
        t.id,
        scriptId,
        sceneId,
        takeNo,
        fileName,
        mediaUri,
        durationMs,
        0,
        _ms(t.createdAt),
        t.description,
      ]);
      for (var i = 0; i < lineIds.length; i++) {
        await txn.rawInsert(_q(sql.insertTakeLine, 'insertTakeLine'), [
          t.id,
          i,
          lineIds[i],
        ]);
      }
    });
    return t;
  }

  @override
  Future<void> setImportedTakeScene(
    String takeId, {
    String? scriptId,
    String? sceneId,
  }) async {
    if ((scriptId == null) != (sceneId == null)) {
      throw const RepositoryException('대본과 씬을 함께 선택해 주세요.');
    }
    await (await _db).transaction((txn) async {
      final takes = await txn.rawQuery(
        'SELECT media_uri, script_id, scene_id FROM takes WHERE id = ? AND trashed_at IS NULL',
        [takeId],
      );
      if (takes.isEmpty ||
          !(takes.first['media_uri'] as String).startsWith('cue-gallery:')) {
        throw const RepositoryException('가져온 영상을 찾을 수 없어요.');
      }
      if (takes.first['script_id'] == scriptId &&
          takes.first['scene_id'] == sceneId)
        return;
      if (sceneId != null) {
        final scenes = await txn.rawQuery(
          'SELECT scenes.id FROM scenes JOIN scripts ON scripts.id = scenes.script_id WHERE scenes.id = ? AND scenes.script_id = ? AND scripts.trashed_at IS NULL',
          [sceneId, scriptId],
        );
        if (scenes.isEmpty) throw const RepositoryException('선택한 씬을 찾을 수 없어요.');
      }
      final rows = await txn.rawQuery(sql.selectMaxTakeNo, [sceneId]);
      final number =
          (rows.first['max_no'] == null ? 0 : _int(rows.first['max_no'])) + 1;
      await txn.rawUpdate(
        'UPDATE takes SET script_id = ?, scene_id = ?, take_no = ? WHERE id = ?',
        [scriptId, sceneId, number, takeId],
      );
    });
  }

  @override
  Future<void> renameTake(String takeId, String name) async {
    final trimmed = name.trim();
    if (trimmed.isEmpty) throw const RepositoryException('이름을 입력해 주세요.');
    final n = await (await _db).rawUpdate(
      'UPDATE takes SET file_name = ? WHERE id = ? AND trashed_at IS NULL',
      [trimmed, takeId],
    );
    if (n == 0) throw const RepositoryException('테이크를 찾을 수 없어요.');
  }

  @override
  Future<void> updateDescription(String takeId, String description) async {
    final n = await (await _db).rawUpdate(sql.updateTakeDescription, [
      description.trim(),
      takeId,
    ]);
    if (n == 0) throw const RepositoryException('테이크를 찾을 수 없어요.');
  }

  @override
  Future<void> setBest(String takeId, bool best) async {
    final n = await (await _db).rawUpdate(
      _q(sql.updateTakeBest, 'updateTakeBest'),
      [_flag(best), takeId],
    );
    if (n == 0) throw const RepositoryException('테이크를 찾을 수 없어요.');
  }

  @override
  Future<void> deleteTake(String takeId) async =>
      (await _db).rawDelete(_q(sql.deleteTake, 'deleteTake'), [takeId]);

  @override
  Future<List<TakeNote>> notesFor(String takeId) async => [
    for (final r in await (await _db).rawQuery(
      _q(sql.selectNotes, 'selectNotes'),
      [takeId],
    ))
      _note(r),
  ];

  @override
  Future<List<TakeNote>> recentNotes({int limit = 20}) async => [
    for (final r in await (await _db).rawQuery(
      _q(sql.selectRecentNotes, 'selectRecentNotes'),
      [limit],
    ))
      _note(r),
  ];

  @override
  Future<TakeNote> addNote(
    String takeId,
    int positionMs, {
    String body = '',
  }) async {
    if (await getTake(takeId) == null)
      throw const RepositoryException('테이크를 찾을 수 없어요.');
    final n = TakeNote(
      id: _uuid.v4(),
      takeId: takeId,
      positionMs: positionMs,
      body: body,
      createdAt: cueNow(),
    );
    await (await _db).rawInsert(_q(sql.insertNote, 'insertNote'), [
      n.id,
      takeId,
      positionMs,
      body,
      _ms(n.createdAt),
    ]);
    return n;
  }

  @override
  Future<void> updateNote(TakeNote note) async {
    final n = await (await _db).rawUpdate(_q(sql.updateNote, 'updateNote'), [
      note.body,
      note.id,
    ]);
    if (n == 0) throw const RepositoryException('메모를 찾을 수 없어요.');
  }

  @override
  Future<void> deleteNote(String noteId) async =>
      (await _db).rawDelete(_q(sql.deleteNote, 'deleteNote'), [noteId]);
}

class SqliteScheduleRepository implements ScheduleRepository {
  SqliteScheduleRepository(this._db);
  final Future<Database> _db;

  static int? _intOrNull(Object? v) => v == null ? null : _int(v);

  CueEvent _event(Map<String, Object?> r) => CueEvent(
    id: r['id'] as String,
    title: r['title'] as String,
    day: r['day'] as String,
    startMinute: _intOrNull(r['start_minute']),
    place: r['place'] as String?,
    scriptId: r['script_id'] as String?,
    sceneId: r['scene_id'] as String?,
    phoneEventId: r['phone_event_id'] as String?,
    ownsPhoneEvent: _bool(r['owns_phone_event']),
    sentAt: _timeOrNull(r['sent_at']),
    createdAt: _time(r['created_at']),
    updatedAt: _time(r['updated_at']),
  );

  Todo _todo(Map<String, Object?> r) => Todo(
    id: r['id'] as String,
    day: r['day'] as String,
    text: r['text'] as String,
    done: _bool(r['done']),
    seq: _int(r['seq']),
    createdAt: _time(r['created_at']),
  );

  Future<List<CueEvent>> _events(
    String statement,
    String name, [
    List<Object?> args = const [],
  ]) async => [
    for (final r in await (await _db).rawQuery(_q(statement, name), args))
      _event(r),
  ];

  @override
  Future<List<CueEvent>> eventsBetween(String fromDay, String toDay) =>
      _events(sql.selectEventsBetween, 'selectEventsBetween', [fromDay, toDay]);

  @override
  Future<List<CueEvent>> allEvents() =>
      _events(sql.selectAllEvents, 'selectAllEvents');

  @override
  Future<CueEvent?> getEvent(String id) async =>
      (await _events(sql.selectEvent, 'selectEvent', [id])).firstOrNull;

  @override
  Future<CueEvent?> nextEvent(String day) async => (await _events(
    sql.selectNextEvent,
    'selectNextEvent',
    [day],
  )).firstOrNull;

  @override
  Future<CueEvent> addEvent({
    required String title,
    required String day,
    int? startMinute,
    String? place,
    String? scriptId,
    String? sceneId,
    String? linkedPhoneEventId,
  }) async {
    final now = cueNow();
    final e = CueEvent(
      id: _uuid.v4(),
      title: checkEventTitle(title),
      day: day,
      startMinute: startMinute,
      place: place,
      scriptId: scriptId,
      sceneId: sceneId,
      phoneEventId: linkedPhoneEventId,
      createdAt: now,
      updatedAt: now,
    );
    await (await _db).rawInsert(_q(sql.insertEvent, 'insertEvent'), [
      e.id,
      e.title,
      e.day,
      e.startMinute,
      e.place,
      e.scriptId,
      e.sceneId,
      e.phoneEventId,
      _ms(now),
      _ms(now),
    ]);
    return e;
  }

  @override
  Future<void> updateEvent(CueEvent e) async {
    final n = await (await _db).rawUpdate(_q(sql.updateEvent, 'updateEvent'), [
      checkEventTitle(e.title),
      e.day,
      e.startMinute,
      e.place,
      e.scriptId,
      e.sceneId,
      _ms(cueNow()),
      e.id,
    ]);
    if (n == 0) throw const RepositoryException('일정을 찾을 수 없어요.');
  }

  @override
  Future<void> deleteEvent(String id) async {
    await (await _db).transaction((txn) async {
      final row = (await txn.rawQuery(_q(sql.selectEvent, 'selectEvent'), [
        id,
      ])).firstOrNull;
      if (row == null) return;
      final e = _event(row);
      if (e.phoneEventId case final String p when e.ownsPhoneEvent)
        await txn.rawInsert(
          _q(sql.insertPendingPhoneDelete, 'insertPendingPhoneDelete'),
          [p],
        );
      await txn.rawDelete(_q(sql.deleteEvent, 'deleteEvent'), [id]);
    });
  }

  @override
  Future<void> markSent(
    String id,
    String phoneEventId,
    DateTime sentAt,
  ) async => (await _db).rawUpdate(_q(sql.updateEventSent, 'updateEventSent'), [
    phoneEventId,
    _ms(sentAt),
    id,
  ]);

  @override
  Future<List<String>> pendingPhoneDeletes() async => [
    for (final r in await (await _db).rawQuery(
      _q(sql.selectPendingPhoneDeletes, 'selectPendingPhoneDeletes'),
    ))
      r['phone_event_id'] as String,
  ];

  @override
  Future<void> clearPhoneDelete(String phoneEventId) async =>
      (await _db).rawDelete(
        _q(sql.deletePendingPhoneDelete, 'deletePendingPhoneDelete'),
        [phoneEventId],
      );

  @override
  Future<List<PhoneEvent>> phoneEventsBetween(
    String fromDay,
    String toDay, {
    bool includeHidden = false,
  }) async => [
    for (final r in await (await _db).rawQuery(
      _q(sql.selectPhoneEventsBetween, 'selectPhoneEventsBetween'),
      [fromDay, toDay, includeHidden ? 1 : 0],
    ))
      PhoneEvent(
        id: r['id'] as String,
        title: r['title'] as String,
        day: r['day'] as String,
        startMinute: _intOrNull(r['start_minute']),
        place: r['place'] as String?,
      ),
  ];

  @override
  Future<int> replacePhoneEvents(List<PhoneEvent> events) async {
    return (await _db).transaction((txn) async {
      await txn.rawDelete(_q(sql.deletePhoneEvents, 'deletePhoneEvents'));
      final batch = txn.batch();
      for (final e in events) {
        batch.rawInsert(_q(sql.insertPhoneEvent, 'insertPhoneEvent'), [
          e.id,
          e.title,
          e.day,
          e.startMinute,
          e.place,
        ]);
      }
      await batch.commit(noResult: true);
      return Sqflite.firstIntValue(await txn.rawQuery(sql.countVisiblePhoneEvents))!;
    });
  }

  @override
  Future<List<Todo>> todosFor(String day) async => [
    for (final r in await (await _db).rawQuery(
      _q(sql.selectTodos, 'selectTodos'),
      [day],
    ))
      _todo(r),
  ];

  @override
  Future<Todo> addTodo(String day, String text) async {
    final t = checkTodoText(text);
    return (await _db).transaction((txn) async {
      final max = (await txn.rawQuery(
        _q(sql.selectMaxTodoSeq, 'selectMaxTodoSeq'),
        [day],
      )).first['max_seq'];
      final todo = Todo(
        id: _uuid.v4(),
        day: day,
        text: t,
        seq: max == null ? 0 : _int(max) + 1,
        createdAt: cueNow(),
      );
      await txn.rawInsert(_q(sql.insertTodo, 'insertTodo'), [
        todo.id,
        day,
        t,
        0,
        todo.seq,
        _ms(todo.createdAt),
      ]);
      return todo;
    });
  }

  @override
  Future<void> setTodoDone(String id, bool done) async {
    final n = await (await _db).rawUpdate(
      _q(sql.updateTodoDone, 'updateTodoDone'),
      [_flag(done), id],
    );
    if (n == 0) throw const RepositoryException('할 일을 찾을 수 없어요.');
  }

  @override
  Future<void> renameTodo(String id, String text) async {
    final n = await (await _db).rawUpdate(
      _q(sql.updateTodoText, 'updateTodoText'),
      [checkTodoText(text), id],
    );
    if (n == 0) throw const RepositoryException('할 일을 찾을 수 없어요.');
  }

  @override
  Future<void> deleteTodo(String id) async =>
      (await _db).rawDelete(_q(sql.deleteTodo, 'deleteTodo'), [id]);
}
