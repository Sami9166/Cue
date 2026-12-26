import 'package:sqflite/sqflite.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../domain/take.dart';
import '../parse/script_parser.dart';
import '../shoot/take_names.dart';
import 'providers.dart';
import 'list_pages.dart';

final recordsPageStoreProvider = Provider<RecordsPageStore>(
  (ref) => RecordsPageStore(ref.watch(databaseProvider)),
);

/// Invalidated when a mutation changes the records list.
final recordsRevisionProvider = Provider<Object>((ref) => Object());

/// Lightweight list row. Full script and take lines are loaded when opened.
class TakeListEntry {
  const TakeListEntry(
    this.take,
    this.scriptTitle,
    this.sceneIndex,
    this.noteCount, {
    this.sceneName,
    this.sceneSeq,
  });
  final Take take;
  final String? scriptTitle;
  final int sceneIndex;
  final int noteCount;
  final String? sceneName;

  /// Order of the scene in the script. Null without a scene.
  final int? sceneSeq;
  String get title => takeLabel(
    fileName: take.fileName,
    takeNo: take.takeNo,
    scriptTitle: scriptTitle,
    sceneName: sceneName,
  );
  String get source => scriptTitle ?? '자유 촬영';
  String get groupId => take.scriptId ?? '';
  String get tally => noteCount > 0 ? '메모 $noteCount개' : '';
}

class NoteListEntry {
  const NoteListEntry(this.row);
  final Map<String, Object?> row;
  bool get isMemo => row['kind'] == 0;
  String get id => row['id'] as String;
  String get scriptId => (row['script_id'] as String?) ?? '';
  String get source => (row['script_title'] as String?) ?? '자유 촬영';
  String get body => row['body'] as String;
  String get quote => (row['quote'] as String?) ?? '';
  String get paragraphId => (row['paragraph_id'] as String?) ?? '';
  String get takeId => (row['take_id'] as String?) ?? '';
  String get takeTitle => takeLabel(
    fileName: (row['take_title'] as String?) ?? '',
    takeNo: (row['take_no'] as int?) ?? 0,
    scriptTitle: row['script_title'] as String?,
    sceneName: row['scene_name'] as String?,
  );

  /// -1 for a video note outside a scene.
  int get sceneIndex => (row['scene_index'] as int?) ?? 0;
  int get positionMs => (row['position_ms'] as int?) ?? 0;
  bool get remindBeforeShoot => row['remind'] == 1;
  DateTime get date => DateTime.fromMillisecondsSinceEpoch(row['date'] as int);
  String get speakerName =>
      (row['speaker_override'] as String?) ??
      speakerMark((row['paragraph_text'] as String?) ?? '')?.name ??
      '';
  String get cursorId => '${row['kind']}:$id';
}

const _notesSql = '''
WITH notes AS (
  SELECT 0 AS kind, m.id, m.script_id, s.title AS script_title,
    m.body, m.quote, m.paragraph_id, NULL AS take_id, NULL AS take_title,
    NULL AS position_ms, m.remind_before_shoot AS remind,
    p.text AS paragraph_text, p.speaker_override, m.updated_at AS date,
    MAX(0, (SELECT COUNT(*) - 1 FROM scenes sc
       JOIN paragraphs sp ON sp.id = sc.start_paragraph_id
       WHERE sc.script_id = m.script_id AND sp.seq <= p.seq), 0) AS scene_index,
    NULL AS take_no, NULL AS scene_name
  FROM memos m JOIN scripts s ON s.id = m.script_id
    JOIN paragraphs p ON p.id = m.paragraph_id
  WHERE m.trashed_at IS NULL AND s.trashed_at IS NULL
  UNION ALL
  SELECT 1, n.id, t.script_id, s.title, n.body, '', NULL, t.id, t.file_name,
    n.position_ms, 0, NULL, NULL, n.created_at,
    CASE WHEN tc.id IS NULL THEN -1 ELSE
      (SELECT COUNT(*) FROM scenes q WHERE q.script_id = tc.script_id AND q.seq < tc.seq)
    END, t.take_no, tc.name
  FROM take_notes n JOIN takes t ON t.id = n.take_id
    LEFT JOIN scripts s ON s.id = t.script_id
    LEFT JOIN scenes tc ON tc.id = t.scene_id
  WHERE n.trashed_at IS NULL AND t.trashed_at IS NULL
    AND (t.script_id IS NULL OR (s.id IS NOT NULL AND s.trashed_at IS NULL))
)
''';

const _noteFilter = '''
WHERE (instr(lower(body), ?) > 0 OR instr(lower(quote), ?) > 0
       OR (kind = 1 AND body = '' AND instr('시점 표시', ?) > 0))
''';

const noteListPageSql =
    '''
$_notesSql
SELECT * FROM notes
$_noteFilter
  AND (? IS NULL OR date < ? OR (date = ? AND (kind || ':' || id) < ?))
ORDER BY date DESC, (kind || ':' || id) DESC LIMIT ?
''';

/// Stable newest-first page, including only active takes and scripts.
const _takeRows = '''
SELECT t.id, t.script_id, t.scene_id, t.take_no, t.file_name,
       t.media_uri, t.duration_ms, t.is_best, t.created_at, t.description,
       s.title AS script_title, sc.name AS scene_name, sc.seq AS scene_seq,
       CASE WHEN sc.id IS NULL THEN -1 ELSE
         (SELECT COUNT(*) FROM scenes p WHERE p.script_id = sc.script_id AND p.seq < sc.seq)
       END AS scene_index,
       (SELECT COUNT(*) FROM take_notes n WHERE n.take_id = t.id AND n.trashed_at IS NULL) AS note_count
FROM takes t
LEFT JOIN scripts s ON s.id = t.script_id
LEFT JOIN scenes sc ON sc.id = t.scene_id
WHERE t.trashed_at IS NULL
  AND (t.script_id IS NULL OR (s.id IS NOT NULL AND s.trashed_at IS NULL))
''';
const takeListPageSql =
    '''
$_takeRows
  AND (? IS NULL OR t.created_at < ? OR (t.created_at = ? AND t.id < ?))
ORDER BY t.created_at DESC, t.id DESC
LIMIT ?
''';

/// Takes named like the search, from a script or scene like it, or described
/// so. Also by the short name on screen (see [takeLabel]): 테이크 17, 연습 01.
({String sql, List<Object?> args}) _takeFilter(String search, bool best) {
  final q = search.trim().toLowerCase();
  final compact = q.replaceAll(' ', '');
  return (
    sql: '''${best ? ' AND t.is_best = 1' : ''}${q.isEmpty ? '' : '''
  AND (instr(lower(t.file_name), ?) > 0 OR instr(lower(t.description), ?) > 0
       OR instr(lower(COALESCE(s.title, '자유 촬영')), ?) > 0
       OR instr(lower(sc.name), ?) > 0
       OR (t.file_name LIKE '%\\_' || printf('%02d', t.take_no) ESCAPE '\\'
           AND t.scene_id IS NOT NULL
           AND instr(printf('테이크%02d 테이크%d', t.take_no, t.take_no), ?) > 0)
       OR (t.file_name GLOB '연습_[0-9][0-9]월[0-9][0-9]일_[0-9]*'
           AND instr('연습' || substr(t.file_name, 11), ?) > 0))'''}''',
    args: q.isEmpty ? const [] : [q, q, q, q, compact, compact],
  );
}

/// Takes without a scene come after the script's scenes.
const _noScene = 1 << 30;

class RecordsPageStore {
  const RecordsPageStore(this.database);
  final Future<Database> database;

  // Select across pages without fetching note bodies or scene details.
  Future<List<({bool isMemo, String id})>> noteIds(String search) async {
    final q = search.trim().toLowerCase();
    final rows = await (await database).rawQuery(
      '$_notesSql SELECT kind, id FROM notes $_noteFilter',
      [q, q, q],
    );
    return [
      for (final row in rows)
        (isMemo: row['kind'] == 0, id: row['id'] as String),
    ];
  }

  Future<List<NoteListEntry>> notes({
    int limit = 30,
    String search = '',
    DateTime? beforeDate,
    String? beforeId,
    bool byScript = false,
    String? beforeSource,
    String? beforeScriptId,
  }) async {
    assert((beforeDate == null) == (beforeId == null));
    final q = search.trim().toLowerCase();
    final timestamp = beforeDate?.millisecondsSinceEpoch;
    final query = byScript
        ? noteListPageSql
              .replaceFirst('AND (? IS NULL OR date < ? OR (date = ? AND (kind || \':\' || id) < ?))', '''AND (? IS NULL OR (COALESCE(script_title, '자유 촬영'), COALESCE(script_id, '')) > (?, ?)
          OR ((COALESCE(script_title, '자유 촬영'), COALESCE(script_id, '')) = (?, ?)
              AND (date < ? OR (date = ? AND (kind || ':' || id) < ?))))''')
              .replaceFirst(
                "ORDER BY date DESC, (kind || ':' || id) DESC LIMIT ?",
                "ORDER BY COALESCE(script_title, '자유 촬영'), COALESCE(script_id, ''), date DESC, (kind || ':' || id) DESC LIMIT ?",
              )
        : noteListPageSql;
    final rows = await (await database).rawQuery(
      query,
      byScript
          ? [
              q,
              q,
              q,
              timestamp,
              beforeSource,
              beforeScriptId,
              beforeSource,
              beforeScriptId,
              timestamp,
              timestamp,
              beforeId,
              limit,
            ]
          : [q, q, q, timestamp, timestamp, timestamp, beforeId, limit],
    );
    return [for (final row in rows) NoteListEntry(row)];
  }

  /// The gallery videos behind the takes, each once.
  Future<List<String>> takeVideos() async {
    final rows = await (await database).rawQuery('''
SELECT DISTINCT t.media_uri FROM takes t LEFT JOIN scripts s ON s.id = t.script_id
WHERE t.trashed_at IS NULL
  AND (t.script_id IS NULL OR (s.id IS NOT NULL AND s.trashed_at IS NULL))
''');
    return [for (final row in rows) row['media_uri'] as String];
  }

  Future<List<String>> takeIds({String search = '', bool best = false}) async {
    final filter = _takeFilter(search, best);
    final rows = await (await database).rawQuery('''
SELECT t.id FROM takes t LEFT JOIN scripts s ON s.id = t.script_id
LEFT JOIN scenes sc ON sc.id = t.scene_id
WHERE t.trashed_at IS NULL
  AND (t.script_id IS NULL OR (s.id IS NOT NULL AND s.trashed_at IS NULL))${filter.sql}
ORDER BY t.created_at DESC, t.id DESC
''', filter.args);
    return [for (final row in rows) row['id'] as String];
  }

  Future<List<TakeListEntry>> takes({
    int limit = 30,
    String search = '',
    bool best = false,
    DateTime? beforeCreatedAt,
    String? beforeId,
    bool byScript = false,
    String? beforeSource,
    String? beforeScriptId,
    int? beforeSceneSeq,
  }) async {
    assert((beforeCreatedAt == null) == (beforeId == null));
    final timestamp = beforeCreatedAt?.millisecondsSinceEpoch;
    final filter = _takeFilter(search, best);
    final page = byScript
        ? takeListPageSql
              .replaceFirst('AND (? IS NULL OR t.created_at < ? OR (t.created_at = ? AND t.id < ?))', '''AND (? IS NULL OR (COALESCE(s.title, '자유 촬영'), COALESCE(t.script_id, ''), COALESCE(sc.seq, $_noScene)) > (?, ?, ?)
        OR ((COALESCE(s.title, '자유 촬영'), COALESCE(t.script_id, ''), COALESCE(sc.seq, $_noScene)) = (?, ?, ?)
          AND (t.created_at < ? OR (t.created_at = ? AND t.id < ?))))''')
              .replaceFirst(
                'ORDER BY t.created_at DESC, t.id DESC',
                "ORDER BY COALESCE(s.title, '자유 촬영'), COALESCE(t.script_id, ''), COALESCE(sc.seq, $_noScene), t.created_at DESC, t.id DESC",
              )
        : takeListPageSql;
    final rows = await (await database).rawQuery(
      page.replaceFirst('  AND (? IS NULL', '${filter.sql}\n  AND (? IS NULL'),
      [
        ...filter.args,
        ...byScript
          ? [
              timestamp,
              beforeSource,
              beforeScriptId,
              beforeSceneSeq ?? _noScene,
              beforeSource,
              beforeScriptId,
              beforeSceneSeq ?? _noScene,
              timestamp,
              timestamp,
              beforeId,
              limit,
            ]
          : [timestamp, timestamp, timestamp, beforeId, limit],
      ],
    );
    return _entries(rows);
  }

  Future<List<TakeListEntry>> sceneTakes(
    String id,
    int offset,
  ) async => _entries(
    await (await database).rawQuery(
      '$_takeRows AND t.scene_id=? ORDER BY t.take_no,t.id LIMIT ? OFFSET ?',
      [id, pageSize, offset],
    ),
  );

  Future<List<String>> sceneIds(String id) async {
    final rows = await (await database).rawQuery(
      '''
      SELECT t.id FROM takes t JOIN scripts s ON s.id=t.script_id WHERE t.scene_id=?
      AND s.trashed_at IS NULL AND t.trashed_at IS NULL ORDER BY t.take_no,t.id''',
      [id],
    );
    return [for (final r in rows) r['id'] as String];
  }

  List<TakeListEntry> _entries(List<Map<String, Object?>> rows) {
    return [
      for (final row in rows)
        TakeListEntry(
          Take(
            id: row['id'] as String,
            scriptId: row['script_id'] as String?,
            sceneId: row['scene_id'] as String?,
            takeNo: row['take_no'] as int,
            fileName: row['file_name'] as String,
            description: row['description'] as String,
            mediaUri: row['media_uri'] as String,
            durationMs: row['duration_ms'] as int,
            isBest: row['is_best'] == 1,
            lineIds: const [],
            createdAt: DateTime.fromMillisecondsSinceEpoch(
              row['created_at'] as int,
            ),
          ),
          row['script_title'] as String?,
          row['scene_index'] as int,
          row['note_count'] as int,
          sceneName: row['scene_name'] as String?,
          sceneSeq: row['scene_seq'] as int?,
        ),
    ];
  }
}
