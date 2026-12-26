import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:sqflite/sqflite.dart';

import '../domain/script.dart';
import 'providers.dart';
import 'queries.dart';

const pageSize = 30;
typedef SceneRow = ({String id, String name, int index, int takes, bool best});
typedef ScriptInfo = ({
  String id,
  String title,
  int scenes,
  int takes,
  List<int> missedPages,
  List<String> appendWarnings,

  /// The scene opened last. Null until one has been opened.
  ({String id, String name, int index})? last,
});
typedef Choice = ({String id, String title});

final listsProvider = Provider((ref) {
  ref.watch(scriptRevisionProvider);
  return ListPages(ref.watch(databaseProvider));
});
final scriptInfoProvider = FutureProvider.autoDispose.family(
  (Ref ref, String id) => ref.watch(listsProvider).info(id),
);
final libraryCountProvider = FutureProvider.autoDispose.family(
  (Ref ref, String query) => ref.watch(listsProvider).scriptCount(query),
);
final sceneInfoProvider = FutureProvider.autoDispose.family(
  (Ref ref, (String, int) key) async =>
      (await ref
              .watch(listsProvider)
              .scenes(key.$1, key.$2, shoot: true, limit: 1))
          .firstOrNull,
);

class ListPages {
  const ListPages(this.db);
  final Future<Database> db;

  Future<List<({String id, String title, String sceneName, int sceneIndex})>>
  recent(int limit) async {
    final rows = await (await db).rawQuery(
      '''
      SELECT s.id,s.title,sc.name,sc.seq FROM scripts s JOIN scenes sc
      ON sc.id=COALESCE((SELECT id FROM scenes WHERE script_id=s.id AND id=s.last_scene_id),
        (SELECT id FROM scenes WHERE script_id=s.id ORDER BY seq LIMIT 1))
      WHERE s.trashed_at IS NULL ORDER BY COALESCE(s.last_opened_at,s.created_at) DESC,s.id LIMIT ?''',
      [limit],
    );
    return [
      for (final r in rows)
        (
          id: r['id'] as String,
          title: r['title'] as String,
          sceneName: r['name'] as String,
          sceneIndex: r['seq'] as int,
        ),
    ];
  }

  Future<ScriptInfo?> info(String id) async {
    final rows = await (await db).rawQuery(
      '''
      SELECT title, missed_pages, append_warnings,
        (SELECT COUNT(*) FROM scenes WHERE script_id=s.id) AS scenes,
        (SELECT COUNT(*) FROM takes WHERE script_id=s.id AND trashed_at IS NULL) AS takes,
        sc.id AS last_id, sc.name AS last_name, sc.seq AS last_seq
      FROM scripts s LEFT JOIN scenes sc ON sc.id=s.last_scene_id AND sc.script_id=s.id
      WHERE s.id=? AND s.trashed_at IS NULL''',
      [id],
    );
    if (rows.isEmpty) return null;
    final r = rows.single;
    return (
      id: id,
      title: r['title'] as String,
      scenes: r['scenes'] as int,
      takes: r['takes'] as int,
      missedPages: (jsonDecode(r['missed_pages'] as String) as List)
          .cast<int>(),
      appendWarnings: (jsonDecode(r['append_warnings'] as String) as List)
          .cast<String>(),
      last: r['last_id'] == null
          ? null
          : (
              id: r['last_id'] as String,
              name: r['last_name'] as String,
              index: r['last_seq'] as int,
            ),
    );
  }

  Future<List<SceneRow>> scenes(
    String id,
    int start, {
    bool shoot = false,
    int limit = pageSize,
  }) async {
    // Scene seq is zero-based and reassigned on every split.
    final rows = await (await db).rawQuery(
      '''
      SELECT sc.id, sc.name, sc.seq ${shoot ? _takeStats : ''}
      FROM scenes sc JOIN scripts s ON s.id=sc.script_id
      WHERE sc.script_id=? AND sc.seq>=? AND s.trashed_at IS NULL ORDER BY sc.seq LIMIT ?''',
      [id, start, limit],
    );
    return _sceneRows(rows);
  }

  /// Scenes whose name holds [q], or whose number it is ("32", "씬 32").
  Future<List<SceneRow>> findScenes(String id, String q) async {
    final text = q.trim().toLowerCase();
    final number = RegExp(r'^(?:씬\s*)?0*(\d+)$').firstMatch(text)?.group(1);
    final rows = await (await db).rawQuery(
      '''
      SELECT sc.id, sc.name, sc.seq $_takeStats
      FROM scenes sc JOIN scripts s ON s.id=sc.script_id
      WHERE sc.script_id=? AND s.trashed_at IS NULL
        AND (instr(lower(sc.name), ?) > 0 OR CAST(sc.seq + 1 AS TEXT) = ?)
      ORDER BY sc.seq''',
      [id, text, number],
    );
    return _sceneRows(rows);
  }

  static const _takeStats = '''
      ,(SELECT COUNT(*) FROM takes t WHERE t.scene_id=sc.id AND t.trashed_at IS NULL) AS takes
      ,EXISTS(SELECT 1 FROM takes t WHERE t.scene_id=sc.id AND t.trashed_at IS NULL AND t.is_best=1) AS best''';

  static List<SceneRow> _sceneRows(List<Map<String, Object?>> rows) => [
    for (final r in rows)
      (
        id: r['id'] as String,
        name: r['name'] as String,
        index: r['seq'] as int,
        takes: r['takes'] as int? ?? 0,
        best: r['best'] == 1,
      ),
  ];

  static const _where =
      'FROM scripts s WHERE s.trashed_at IS NULL AND instr(s.title, ?) > 0';
  static const _order = 'ORDER BY last_opened_at DESC, created_at DESC, id';
  Future<int> scriptCount(String q) async => Sqflite.firstIntValue(
    await (await db).rawQuery('SELECT COUNT(*) $_where', [q]),
  )!;

  Future<Map<String, int>> selection(String q) async {
    final rows = await (await db).rawQuery(
      '''
      SELECT id,(SELECT COUNT(*) FROM takes WHERE script_id=s.id AND trashed_at IS NULL) AS n $_where''',
      [q],
    );
    return {for (final r in rows) r['id'] as String: r['n'] as int};
  }

  Future<List<ScriptSummary>> scripts(String q, int offset) async {
    final rows = await (await db).rawQuery(
      '''
      SELECT id,title,created_at,
        (SELECT COUNT(*) FROM scenes WHERE script_id=s.id) AS scenes,
        (SELECT COUNT(*) FROM takes WHERE script_id=s.id AND trashed_at IS NULL) AS takes,
        (SELECT COUNT(*) FROM memos WHERE script_id=s.id AND trashed_at IS NULL) AS memos
      $_where $_order LIMIT ? OFFSET ?''',
      [q, pageSize, offset],
    );
    return [
      for (final r in rows)
        ScriptSummary(
          id: r['id'] as String,
          title: r['title'] as String,
          createdAt: DateTime.fromMillisecondsSinceEpoch(
            r['created_at'] as int,
          ),
          sceneCount: r['scenes'] as int,
          takeCount: r['takes'] as int,
          memoCount: r['memos'] as int,
        ),
    ];
  }

  Future<List<Choice>> choices(int offset, String? exclude) async {
    final rows = await (await db).rawQuery(
      '''
      SELECT id,title FROM scripts WHERE trashed_at IS NULL AND id IS NOT ? $_order LIMIT ? OFFSET ?''',
      [exclude, pageSize, offset],
    );
    return [
      for (final r in rows)
        (id: r['id'] as String, title: r['title'] as String),
    ];
  }
}
