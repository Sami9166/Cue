import 'package:sqflite/sqflite.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../domain/take.dart';
import '../parse/script_parser.dart';
import 'providers.dart';

final recordsPageStoreProvider = Provider<RecordsPageStore>(
  (ref) => RecordsPageStore(ref.watch(databaseProvider)),
);

/// Invalidated when a mutation changes the records list.
final recordsRevisionProvider = Provider<Object>((ref) => Object());

/// Lightweight list row. Full script and take lines are loaded when opened.
class TakeListEntry {
  const TakeListEntry(this.take, this.scriptTitle, this.sceneIndex, this.noteCount);
  final Take take;
  final String? scriptTitle;
  final int sceneIndex;
  final int noteCount;
  String get title => take.fileName;
  String get source => scriptTitle ?? '자유 촬영';
  String get groupId => take.scriptId ?? '';
  String get tally => noteCount > 0 ? '메모 $noteCount' : '';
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
  String get takeTitle => (row['take_title'] as String?) ?? '';
  int get sceneIndex => (row['scene_index'] as int?) ?? 0;
  int get positionMs => (row['position_ms'] as int?) ?? 0;
  bool get remindBeforeShoot => row['remind'] == 1;
  DateTime get date => DateTime.fromMillisecondsSinceEpoch(row['date'] as int);
  String get speakerName => (row['speaker_override'] as String?) ??
      speakerMark((row['paragraph_text'] as String?) ?? '')?.name ?? '';
  String get cursorId => '${row['kind']}:$id';
}

const noteListPageSql = '''
WITH notes AS (
  SELECT 0 AS kind, m.id, m.script_id, s.title AS script_title,
    m.body, m.quote, m.paragraph_id, NULL AS take_id, NULL AS take_title,
    NULL AS position_ms, m.remind_before_shoot AS remind,
    p.text AS paragraph_text, p.speaker_override, m.updated_at AS date,
    MAX(0, (SELECT COUNT(*) - 1 FROM scenes sc
       JOIN paragraphs sp ON sp.id = sc.start_paragraph_id
       WHERE sc.script_id = m.script_id AND sp.seq <= p.seq), 0) AS scene_index
  FROM memos m JOIN scripts s ON s.id = m.script_id
    JOIN paragraphs p ON p.id = m.paragraph_id
  WHERE m.trashed_at IS NULL AND s.trashed_at IS NULL
  UNION ALL
  SELECT 1, n.id, t.script_id, s.title, n.body, '', NULL, t.id, t.file_name,
    n.position_ms, 0, NULL, NULL, n.created_at, 0
  FROM take_notes n JOIN takes t ON t.id = n.take_id
    LEFT JOIN scripts s ON s.id = t.script_id
  WHERE n.trashed_at IS NULL AND t.trashed_at IS NULL
    AND (t.script_id IS NULL OR (s.id IS NOT NULL AND s.trashed_at IS NULL))
)
SELECT * FROM notes
WHERE (instr(lower(body), ?) > 0 OR instr(lower(quote), ?) > 0
       OR (kind = 1 AND body = '' AND instr('시점 표시', ?) > 0))
  AND (? IS NULL OR date < ? OR (date = ? AND (kind || ':' || id) < ?))
ORDER BY date DESC, (kind || ':' || id) DESC LIMIT ?
''';

/// Stable newest-first page, including only active takes and scripts.
const takeListPageSql = '''
SELECT t.id, t.script_id, t.scene_id, t.take_no, t.file_name,
       t.media_uri, t.duration_ms, t.is_best, t.created_at, t.description,
       s.title AS script_title,
       CASE WHEN sc.id IS NULL THEN -1 ELSE
         (SELECT COUNT(*) FROM scenes p WHERE p.script_id = sc.script_id AND p.seq < sc.seq)
       END AS scene_index,
       (SELECT COUNT(*) FROM take_notes n WHERE n.take_id = t.id AND n.trashed_at IS NULL) AS note_count
FROM takes t
LEFT JOIN scripts s ON s.id = t.script_id
LEFT JOIN scenes sc ON sc.id = t.scene_id
WHERE t.trashed_at IS NULL
  AND (t.script_id IS NULL OR (s.id IS NOT NULL AND s.trashed_at IS NULL))
  AND (? IS NULL OR t.created_at < ? OR (t.created_at = ? AND t.id < ?))
ORDER BY t.created_at DESC, t.id DESC
LIMIT ?
''';

class RecordsPageStore {
  const RecordsPageStore(this.database);
  final Future<Database> database;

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
    final query = byScript ? noteListPageSql
        .replaceFirst(
          'AND (? IS NULL OR date < ? OR (date = ? AND (kind || \':\' || id) < ?))',
          '''AND (? IS NULL OR (COALESCE(script_title, '자유 촬영'), COALESCE(script_id, '')) > (?, ?)
          OR ((COALESCE(script_title, '자유 촬영'), COALESCE(script_id, '')) = (?, ?)
              AND (date < ? OR (date = ? AND (kind || ':' || id) < ?))))''',
        )
        .replaceFirst("ORDER BY date DESC, (kind || ':' || id) DESC LIMIT ?",
            "ORDER BY COALESCE(script_title, '자유 촬영'), COALESCE(script_id, ''), date DESC, (kind || ':' || id) DESC LIMIT ?")
        : noteListPageSql;
    final rows = await (await database).rawQuery(query, byScript
        ? [q, q, q, timestamp, beforeSource, beforeScriptId, beforeSource, beforeScriptId, timestamp, timestamp, beforeId, limit]
        : [q, q, q, timestamp, timestamp, timestamp, beforeId, limit]);
    return [for (final row in rows) NoteListEntry(row)];
  }

  Future<Map<(String?, String?), int>> comparisonGroups() async {
    final rows = await (await database).rawQuery('''
SELECT t.script_id, t.scene_id, COUNT(*) AS n
FROM takes t LEFT JOIN scripts s ON s.id = t.script_id
WHERE t.trashed_at IS NULL
  AND (t.script_id IS NULL OR (s.id IS NOT NULL AND s.trashed_at IS NULL))
  AND (t.script_id IS NULL OR t.scene_id IS NOT NULL)
GROUP BY t.script_id, t.scene_id
''');
    return {
      for (final row in rows)
        (row['script_id'] as String?, row['scene_id'] as String?): row['n'] as int,
    };
  }

  Future<List<TakeListEntry>> takes({
    int limit = 30,
    DateTime? beforeCreatedAt,
    String? beforeId,
    bool byScript = false,
    String? beforeSource,
    String? beforeScriptId,
  }) async {
    assert((beforeCreatedAt == null) == (beforeId == null));
    final timestamp = beforeCreatedAt?.millisecondsSinceEpoch;
    final query = byScript ? takeListPageSql.replaceFirst(
      'AND (? IS NULL OR t.created_at < ? OR (t.created_at = ? AND t.id < ?))',
      '''AND (? IS NULL OR (COALESCE(s.title, '자유 촬영'), COALESCE(t.script_id, '')) > (?, ?)
        OR ((COALESCE(s.title, '자유 촬영'), COALESCE(t.script_id, '')) = (?, ?)
          AND (t.created_at < ? OR (t.created_at = ? AND t.id < ?))))''',
    ).replaceFirst('ORDER BY t.created_at DESC, t.id DESC',
      "ORDER BY COALESCE(s.title, '자유 촬영'), COALESCE(t.script_id, ''), t.created_at DESC, t.id DESC") : takeListPageSql;
    final rows = await (await database).rawQuery(query, byScript
      ? [timestamp, beforeSource, beforeScriptId, beforeSource, beforeScriptId, timestamp, timestamp, beforeId, limit]
      : [timestamp, timestamp, timestamp, beforeId, limit]);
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
            createdAt: DateTime.fromMillisecondsSinceEpoch(row['created_at'] as int),
          ),
          row['script_title'] as String?,
          row['scene_index'] as int,
          row['note_count'] as int,
        ),
    ];
  }
}
