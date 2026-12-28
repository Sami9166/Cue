// ─────────────────────────────────────────────────────────────────────────────
// Cue SQL — written by the project owner. Only SQL lives in this file.
//
// The Dart around it (lib/data/sqlite/sqlite_repositories.dart) runs these
// strings with sqflite and turns rows into app objects. It relies on two
// things per query:
//   • Params: the `?` placeholders, filled in the order written above it.
//   • Columns: SELECT queries must return the column names written above it
//     (use `AS` if your column is named differently).
// An empty string means "not written yet"; the app stops with the query's
// name if it ever reaches one.
//
// Value types:
//   ids         TEXT (UUID made by the app)
//   times       INTEGER, epoch milliseconds
//   booleans    INTEGER 0 or 1
//   start/end   INTEGER UTF-16 offsets into paragraphs.text, end exclusive
//
// Things the data must keep true (design doc section 6):
//   • Deleting a script removes everything under it: paragraphs, scenes,
//     highlights, memos, takes, the lines of those takes, take notes.
//   • Paragraph and scene order is their `seq`, from 0.
//   • `paragraphs.picked`: the line is picked for practice in its scene.
//   • A take shot without a script (free shooting) has NULL script_id and
//     scene_id. Each take remembers the paragraphs picked when it was shot
//     (take lines, in order).
//   • Scenes are updated in place when re-split; only removed scenes are
//     deleted, and the app moves their takes to the previous scene first.
//   • The app turns on `PRAGMA foreign_keys = ON` for every connection.
//   • Leave scenes.seq without a UNIQUE constraint: re-splitting updates rows
//     one by one, so two scenes can briefly share a seq inside the transaction.
//   • Schedule days are TEXT 'YYYY-MM-DD' (sorts as a string). start_minute
//     is minutes after midnight, NULL for an all-day event.
//   • Deleting a script keeps its events but clears their script_id and
//     scene_id (ON DELETE SET NULL works). A deleted scene clears scene_id.
//   • phone_events is a copy of the phone calendar, replaced as a whole on
//     every 받기. Hidden instance IDs are independent of this snapshot.
// ─────────────────────────────────────────────────────────────────────────────

// ── Schema ──────────────────────────────────────────────────────────────────

/// Bump this when tables change, and add the steps to [migrations].
const schemaVersion = 14;

/// Run in order on a brand-new database (CREATE TABLE, CREATE INDEX, ...).
const createTables = <String>[
  '''
    CREATE TABLE scripts (
        id TEXT PRIMARY KEY NOT NULL,
        title TEXT NOT NULL,
        source_name TEXT NOT NULL,
        source_format TEXT NOT NULL,
        missed_pages TEXT NOT NULL DEFAULT '[]',
        append_warnings TEXT NOT NULL DEFAULT '[]',
        created_at INTEGER NOT NULL,
        last_opened_at INTEGER,
        last_scene_id TEXT,
        display_mode INTEGER NOT NULL DEFAULT 0, -- 0 visible, 1 hidden, 2 first word only
        hide_notes INTEGER NOT NULL DEFAULT 0,
        trashed_at INTEGER
    )
    ''',
  '''
    CREATE TABLE paragraphs (
        id TEXT PRIMARY KEY NOT NULL,
        script_id TEXT NOT NULL REFERENCES scripts(id) ON DELETE CASCADE,
        seq INTEGER NOT NULL,
        text TEXT NOT NULL,
        picked INTEGER NOT NULL DEFAULT 0,
        speaker_override TEXT
    )
    ''',
  '''
    CREATE TABLE scenes (
        solo INTEGER NOT NULL DEFAULT 0,
        other_picks TEXT,
        id TEXT PRIMARY KEY NOT NULL,
        script_id TEXT NOT NULL REFERENCES scripts(id) ON DELETE CASCADE,
        seq INTEGER NOT NULL,
        name TEXT NOT NULL,
        start_paragraph_id TEXT NOT NULL REFERENCES paragraphs(id) ON DELETE CASCADE
    )
    ''',
  '''
    CREATE TABLE highlights (
        id TEXT PRIMARY KEY NOT NULL,
        script_id TEXT NOT NULL REFERENCES scripts(id) ON DELETE CASCADE,
        paragraph_id TEXT NOT NULL REFERENCES paragraphs(id) ON DELETE CASCADE,
        start INTEGER NOT NULL,
        end INTEGER NOT NULL,
        created_at INTEGER NOT NULL,
        color_index INTEGER NOT NULL DEFAULT 0,
        underline INTEGER NOT NULL DEFAULT 0
    )
    ''',
  '''
    CREATE TABLE memos (
        id TEXT PRIMARY KEY NOT NULL,
        script_id TEXT NOT NULL REFERENCES scripts(id) ON DELETE CASCADE,
        paragraph_id TEXT NOT NULL REFERENCES paragraphs(id) ON DELETE CASCADE,
        start INTEGER NOT NULL,
        end INTEGER NOT NULL,
        quote TEXT NOT NULL,
        body TEXT NOT NULL,
        remind_before_shoot INTEGER NOT NULL DEFAULT 0,
        created_at INTEGER NOT NULL,
        updated_at INTEGER NOT NULL,
        trashed_at INTEGER
    )
    ''',
  '''
    CREATE TABLE takes (
        id TEXT PRIMARY KEY NOT NULL,
        script_id TEXT REFERENCES scripts(id) ON DELETE CASCADE,
        scene_id TEXT REFERENCES scenes(id) ON DELETE CASCADE,
        take_no INTEGER NOT NULL,
        file_name TEXT NOT NULL,
        media_uri TEXT NOT NULL,
        duration_ms INTEGER NOT NULL,
        is_best INTEGER NOT NULL DEFAULT 0,
        created_at INTEGER NOT NULL,
        description TEXT NOT NULL DEFAULT '',
        trashed_at INTEGER
    )
    ''',
  '''
    CREATE TABLE take_lines (
        take_id TEXT NOT NULL REFERENCES takes(id) ON DELETE CASCADE,
        seq INTEGER NOT NULL,
        paragraph_id TEXT NOT NULL REFERENCES paragraphs(id) ON DELETE CASCADE,
        PRIMARY KEY (take_id, seq)
    )
    ''',
  '''
    CREATE TABLE take_notes (
        id TEXT PRIMARY KEY NOT NULL,
        take_id TEXT NOT NULL REFERENCES takes(id) ON DELETE CASCADE,
        position_ms INTEGER NOT NULL,
        body TEXT NOT NULL,
        created_at INTEGER NOT NULL,
        trashed_at INTEGER
    )
    ''',
  '''
    CREATE TABLE events (
        id TEXT PRIMARY KEY NOT NULL,
        title TEXT NOT NULL,
        day TEXT NOT NULL,
        start_minute INTEGER,
        place TEXT,
        scene_id TEXT REFERENCES scenes(id) ON DELETE SET NULL,
        script_id TEXT REFERENCES scripts(id) ON DELETE SET NULL,
        phone_event_id TEXT,
        owns_phone_event INTEGER NOT NULL DEFAULT 0,
        sent_at INTEGER,
        created_at INTEGER NOT NULL,
        updated_at INTEGER NOT NULL,
        trashed_at INTEGER
    )
    ''',
  '''
    CREATE TABLE todos(
        id TEXT PRIMARY KEY NOT NULL,
        day TEXT NOT NULL,
        text TEXT NOT NULL,
        done INTEGER NOT NULL DEFAULT 0,
        seq INTEGER NOT NULL,
        created_at INTEGER NOT NULL,
        trashed_at INTEGER
    )
    ''',
  '''
    CREATE TABLE phone_events(
        id TEXT PRIMARY KEY NOT NULL,
        title TEXT NOT NULL,
        day TEXT NOT NULL,
        start_minute INTEGER,
        place TEXT
    )
    ''',
  createDismissedPhoneEvents,
  // pending phone deletes: phone calendar events for deletion on the next sync(Only events created by this application)
  '''
    CREATE TABLE pending_phone_deletes(
        phone_event_id TEXT PRIMARY KEY
    )
    ''',
  createInkTable,
  createInkIndex,
  createImportJobs,
  createImportParts,
  addImportTarget,
  addImportBatch,
  createTakesLiveCreatedIndex,
  createTakeNotesLiveTakeIndex,
  createScenesScriptSeqIndex,
  ...listIndexes,
  createParagraphsScriptSeqIndex,
  createHighlightsScriptParagraphIndex,
  createMemosLiveScriptParagraphIndex,
  createInkScriptParagraphIndex,
];

// An instance stays hidden after its seven-day trash entry expires. Only the
// ID remains then; a refresh never changes the user's local dismissal.
const createDismissedPhoneEvents = '''
    CREATE TABLE dismissed_phone_events(
        id TEXT PRIMARY KEY NOT NULL,
        title TEXT NOT NULL,
        trashed_at INTEGER
    )
    ''';

const listIndexes = [
  'CREATE INDEX live_scene_takes ON takes(scene_id, take_no, id) WHERE trashed_at IS NULL',
  'CREATE INDEX live_script_takes ON takes(script_id) WHERE trashed_at IS NULL',
  'CREATE INDEX IF NOT EXISTS live_memos_script_paragraph ON memos(script_id, paragraph_id) WHERE trashed_at IS NULL',
  'CREATE INDEX live_scripts ON scripts(last_opened_at DESC, created_at DESC, id) WHERE trashed_at IS NULL',
];

const createTakesLiveCreatedIndex =
    'CREATE INDEX takes_live_created ON takes(created_at DESC, id DESC) WHERE trashed_at IS NULL';
const createTakeNotesLiveTakeIndex =
    'CREATE INDEX take_notes_live_take ON take_notes(take_id) WHERE trashed_at IS NULL';
const createScenesScriptSeqIndex =
    'CREATE INDEX scenes_script_seq ON scenes(script_id, seq)';
const createParagraphsScriptSeqIndex =
    'CREATE INDEX IF NOT EXISTS paragraphs_script_seq ON paragraphs(script_id, seq)';
const createHighlightsScriptParagraphIndex =
    'CREATE INDEX IF NOT EXISTS highlights_script_paragraph ON highlights(script_id, paragraph_id)';
const createMemosLiveScriptParagraphIndex =
    'CREATE INDEX IF NOT EXISTS live_memos_script_paragraph ON memos(script_id, paragraph_id) WHERE trashed_at IS NULL';
const createInkScriptParagraphIndex =
    'CREATE INDEX IF NOT EXISTS ink_script_paragraph ON ink_strokes(script_id, paragraph_id)';

const addImportBatch = 'ALTER TABLE import_jobs ADD COLUMN batch_id TEXT';

const addImportTarget = 'ALTER TABLE import_jobs ADD COLUMN target_id TEXT';

const createImportJobs = '''
  CREATE TABLE import_jobs (
    id TEXT PRIMARY KEY NOT NULL,
    name TEXT NOT NULL,
    ext TEXT NOT NULL,
    status TEXT NOT NULL,
    failure TEXT,
    paths TEXT NOT NULL DEFAULT '[]'
  )
''';

const createImportParts = '''
  CREATE TABLE import_parts (
    job TEXT NOT NULL REFERENCES import_jobs(id) ON DELETE CASCADE,
    part INTEGER NOT NULL,
    seq INTEGER NOT NULL,
    data BLOB NOT NULL,
    PRIMARY KEY(job, part, seq)
  )
''';

const createInkTable = '''
  CREATE TABLE ink_strokes (
    id TEXT PRIMARY KEY NOT NULL,
    script_id TEXT NOT NULL REFERENCES scripts(id) ON DELETE CASCADE,
    paragraph_id TEXT NOT NULL REFERENCES paragraphs(id) ON DELETE CASCADE,
    points TEXT NOT NULL,
    color_value INTEGER NOT NULL,
    width REAL NOT NULL,
    canvas_width REAL NOT NULL,
    font_size REAL NOT NULL,
    line_spacing REAL NOT NULL,
    created_at INTEGER NOT NULL
  )
''';
const createInkIndex = 'CREATE INDEX ink_script ON ink_strokes(script_id)';

/// `migrations[v]` runs when upgrading from version v to v + 1.
const migrations = <int, List<String>>{
  1: [
    'ALTER TABLE highlights ADD COLUMN color_index INTEGER NOT NULL DEFAULT 0',
    'ALTER TABLE highlights ADD COLUMN underline INTEGER NOT NULL DEFAULT 0',
    "ALTER TABLE takes ADD COLUMN description TEXT NOT NULL DEFAULT ''",
    createInkTable,
    createInkIndex,
  ],
  2: ["ALTER TABLE scripts ADD COLUMN missed_pages TEXT NOT NULL DEFAULT '[]'"],
  3: [createImportJobs, createImportParts],
  4: [
    "ALTER TABLE scripts ADD COLUMN append_warnings TEXT NOT NULL DEFAULT '[]'",
    addImportTarget,
  ],
  5: [addImportBatch],
  6: [
    'ALTER TABLE events ADD COLUMN owns_phone_event INTEGER NOT NULL DEFAULT 0',
    // Old IDs don't distinguish Cue copies from phone originals.
    'DELETE FROM pending_phone_deletes',
  ],
  7: ['ALTER TABLE paragraphs ADD COLUMN speaker_override TEXT'],
  8: [
    'ALTER TABLE scripts ADD COLUMN trashed_at INTEGER',
    'ALTER TABLE takes ADD COLUMN trashed_at INTEGER',
    'ALTER TABLE memos ADD COLUMN trashed_at INTEGER',
    'ALTER TABLE take_notes ADD COLUMN trashed_at INTEGER',
    'ALTER TABLE events ADD COLUMN trashed_at INTEGER',
    'ALTER TABLE todos ADD COLUMN trashed_at INTEGER',
  ],
  9: [
    createTakesLiveCreatedIndex,
    createTakeNotesLiveTakeIndex,
    createScenesScriptSeqIndex,
  ],
  10: listIndexes,
  11: [
    'DROP INDEX IF EXISTS live_script_memos',
    createParagraphsScriptSeqIndex,
    createHighlightsScriptParagraphIndex,
    createMemosLiveScriptParagraphIndex,
    createInkScriptParagraphIndex,
  ],
  12: [createDismissedPhoneEvents],
  13: [
    'ALTER TABLE scenes ADD COLUMN solo INTEGER NOT NULL DEFAULT 0',
    'ALTER TABLE scenes ADD COLUMN other_picks TEXT',
  ],
};

// ── Scripts ─────────────────────────────────────────────────────────────────

/// Params: id, title, source_name, source_format, missed_pages, created_at, display_mode, hide_notes
const insertScript = '''
        INSERT INTO scripts (
            id,
            title,
            source_name,
            source_format,
            missed_pages,
            created_at,
            display_mode,
            hide_notes    
        )
        VALUES (?, ?, ?, ?, ?, ?, ?, ?)
    ''';

/// Params: id, script_id, seq, text, picked
const insertParagraph = '''
        INSERT INTO paragraphs (
            id,
            script_id,
            seq,
            text,
            picked    
        )
        VALUES (?, ?, ?, ?, ?)
    ''';

/// Params: id, script_id, seq, name, start_paragraph_id
const insertScene = '''
        INSERT INTO scenes (
            id,
            script_id,
            seq,
            name,
            start_paragraph_id    
        )
        VALUES (?, ?, ?, ?, ?)
    ''';

/// Params: none
/// Columns: id, title, created_at, last_opened_at, scene_count, memo_count, take_count
/// Order: last_opened_at newest first; never-opened scripts after them, created_at newest first.
/// Created, opened => milliseconds passed from 1970-01-01
const selectScriptList = '''
        SELECT id, title, source_name, source_format, created_at, last_opened_at, last_scene_id, display_mode, hide_notes,
        (SELECT COUNT(*) FROM scenes sc WHERE scr.id = sc.script_id) AS scene_count,
        (SELECT COUNT(*) FROM memos m WHERE scr.id = m.script_id AND m.trashed_at IS NULL) AS memo_count,
        (SELECT COUNT(*) FROM takes t WHERE scr.id = t.script_id AND t.trashed_at IS NULL) AS take_count
        FROM scripts scr
        WHERE scr.trashed_at IS NULL
        ORDER BY last_opened_at DESC, created_at DESC
    ''';

/// Params: id
/// Columns: id, title, source_name, source_format, created_at, last_opened_at,
///          last_scene_id, display_mode, hide_notes
const selectScript = '''
        SELECT id, title, source_name, source_format, missed_pages, append_warnings, created_at, last_opened_at, last_scene_id, display_mode, hide_notes
        FROM scripts
        WHERE trashed_at IS NULL AND id = ?
    ''';

/// Params: script_id
/// Columns: id, seq, text, picked, speaker_override   — ordered by seq
const selectParagraphs = '''
        SELECT id, seq, text, picked, speaker_override
        FROM paragraphs
        WHERE script_id = ?
        ORDER BY seq
    ''';

const _sceneParagraphIds = '''
        SELECT p.id
        FROM paragraphs p
        JOIN scenes current_scene
          ON current_scene.id = ? AND current_scene.script_id = p.script_id
        WHERE p.script_id = ?
          AND p.seq >= (
            SELECT start_paragraph.seq
            FROM paragraphs start_paragraph
            WHERE start_paragraph.id = current_scene.start_paragraph_id
          )
          AND p.seq < COALESCE((
            SELECT next_start.seq
            FROM scenes next_scene
            JOIN paragraphs next_start
              ON next_start.id = next_scene.start_paragraph_id
            WHERE next_scene.script_id = current_scene.script_id
              AND next_scene.seq > current_scene.seq
            ORDER BY next_scene.seq
            LIMIT 1
          ), 9223372036854775807)
    ''';

/// Params: scene_id, script_id
/// Columns: id, seq, text, picked, speaker_override — one scene only
const selectSceneParagraphs = '''
        SELECT p.id, p.seq, p.text, p.picked, p.speaker_override
        FROM paragraphs p
        JOIN scenes current_scene
          ON current_scene.id = ? AND current_scene.script_id = p.script_id
        WHERE p.script_id = ?
          AND p.seq >= (
            SELECT start_paragraph.seq
            FROM paragraphs start_paragraph
            WHERE start_paragraph.id = current_scene.start_paragraph_id
          )
          AND p.seq < COALESCE((
            SELECT next_start.seq
            FROM scenes next_scene
            JOIN paragraphs next_start
              ON next_start.id = next_scene.start_paragraph_id
            WHERE next_scene.script_id = current_scene.script_id
              AND next_scene.seq > current_scene.seq
            ORDER BY next_scene.seq
            LIMIT 1
          ), 9223372036854775807)
        ORDER BY p.seq
    ''';

/// Params: script_id
/// Columns: id, seq, name, start_paragraph_id   — ordered by seq
const selectScenes = '''
        SELECT id, seq, name, start_paragraph_id
        FROM scenes
        WHERE script_id = ?
        ORDER BY seq
    ''';

/// Params: title, id
const updateScriptTitle = '''
        UPDATE scripts
        SET title = ?
        WHERE id = ?
    ''';

/// Each statement gets one param: the script id. Run in order inside one
/// transaction. With ON DELETE CASCADE this can be a single DELETE.
const deleteScript = '''
        DELETE FROM scripts WHERE id = ?
    ''';

/// Params: seq, name, start_paragraph_id, id
const updateScene = '''
        UPDATE scenes
        SET seq = ?, name = ?, start_paragraph_id = ?
        WHERE id = ?
    ''';

/// Params: id
const deleteScene = '''
        DELETE FROM scenes WHERE id = ?
    ''';

/// Params: picked, id
const updatePicked = '''
        UPDATE paragraphs
        SET picked = ?
        WHERE id = ?
    ''';

/// Params: display_mode, hide_notes, id
const updateToggles = '''
        UPDATE scripts
        SET display_mode = ?, hide_notes = ?
        WHERE id = ?
    ''';

/// Params: last_opened_at, last_scene_id, id
const updateOpened = '''
        UPDATE scripts
        SET last_opened_at = ?, last_scene_id = ?
        WHERE id = ?
    ''';

// ── Highlights and memos ────────────────────────────────────────────────────

/// Params: script_id
/// Columns: id, script_id, paragraph_id, start, end, created_at
const selectHighlights = '''
        SELECT id, script_id, paragraph_id, start, end, created_at, color_index, underline
        FROM highlights
        WHERE script_id = ?
    ''';

/// Params: script_id, scene_id, script_id — one scene only
const selectSceneHighlights =
    '''
        SELECT id, script_id, paragraph_id, start, end, created_at, color_index, underline
        FROM highlights
        WHERE script_id = ? AND paragraph_id IN ($_sceneParagraphIds)
    ''';

/// Params: id, script_id, paragraph_id, start, end, created_at
const insertHighlight = '''
        INSERT INTO highlights (
            id,
            script_id,
            paragraph_id,
            start,
            end,
            created_at,
            color_index,
            underline
        )
        VALUES (?, ?, ?, ?, ?, ?, ?, ?)
    ''';

/// Params: id
const deleteHighlight = '''
        DELETE FROM highlights WHERE id = ?
    ''';

const selectInk =
    'SELECT * FROM ink_strokes WHERE script_id = ? ORDER BY created_at, id';

/// Params: script_id, scene_id, script_id — one scene only
const selectSceneInk =
    '''
        SELECT * FROM ink_strokes
        WHERE script_id = ? AND paragraph_id IN ($_sceneParagraphIds)
        ORDER BY created_at, id
    ''';
const insertInk = '''INSERT INTO ink_strokes
  (id, script_id, paragraph_id, points, color_value, width, canvas_width, font_size, line_spacing, created_at)
  VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?)''';
const deleteInk = 'DELETE FROM ink_strokes WHERE id = ?';

/// Params: script_id
/// Columns: id, script_id, paragraph_id, start, end, quote, body,
///          remind_before_shoot, created_at, updated_at
const selectMemos = '''
        SELECT id, script_id, paragraph_id, start, end, quote, body, remind_before_shoot, created_at, updated_at
        FROM memos
        WHERE trashed_at IS NULL AND NOT EXISTS (SELECT 1 FROM scripts s WHERE s.id = memos.script_id AND s.trashed_at IS NOT NULL) AND script_id = ?
    ''';

/// Params: script_id, scene_id, script_id — live memos in one scene
const selectSceneMemos =
    '''
        SELECT id, script_id, paragraph_id, start, end, quote, body, remind_before_shoot, created_at, updated_at
        FROM memos
        WHERE trashed_at IS NULL
          AND NOT EXISTS (SELECT 1 FROM scripts s WHERE s.id = memos.script_id AND s.trashed_at IS NOT NULL)
          AND script_id = ?
          AND paragraph_id IN ($_sceneParagraphIds)
    ''';

/// Params: script_id, scene_id, script_id — clear marks in one scene
const deleteSceneHighlights =
    '''
        DELETE FROM highlights
        WHERE script_id = ? AND paragraph_id IN ($_sceneParagraphIds)
    ''';

/// Params: script_id, scene_id, script_id — clear ink in one scene
const deleteSceneInk =
    '''
        DELETE FROM ink_strokes
        WHERE script_id = ? AND paragraph_id IN ($_sceneParagraphIds)
    ''';

/// Params: limit
/// Columns: same as [selectMemos]   — across all scripts, updated_at newest first
const selectRecentMemos = '''
        SELECT id, script_id, paragraph_id, start, end, quote, body, remind_before_shoot, created_at, updated_at
        FROM memos
        WHERE trashed_at IS NULL AND NOT EXISTS (SELECT 1 FROM scripts s WHERE s.id = memos.script_id AND s.trashed_at IS NOT NULL)
        ORDER BY updated_at DESC, created_at DESC
        LIMIT ?
    ''';

/// Params: id, script_id, paragraph_id, start, end, quote, body,
///         remind_before_shoot, created_at, updated_at
const insertMemo = '''
        INSERT INTO memos (
            id,
            script_id,
            paragraph_id,
            start,
            end,
            quote,
            body,
            remind_before_shoot,
            created_at,
            updated_at
        )
        VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
    ''';

/// Params: body, remind_before_shoot, updated_at, id
const updateMemo = '''
        UPDATE memos
        SET body = ?, remind_before_shoot = ?, updated_at = ?
        WHERE id = ?
    ''';

/// Params: id
const deleteMemo = '''
        DELETE FROM memos WHERE id = ?
    ''';

// ── Takes and take notes ────────────────────────────────────────────────────

/// Params: id
/// Columns: id, script_id, scene_id, take_no, file_name, media_uri,
///          duration_ms, is_best, created_at   (script_id, scene_id may be NULL)
const selectTake = '''
        SELECT id, script_id, scene_id, take_no, file_name, media_uri, duration_ms, is_best, created_at, description
        FROM takes
        WHERE trashed_at IS NULL AND NOT EXISTS (SELECT 1 FROM scripts s WHERE s.id = takes.script_id AND s.trashed_at IS NOT NULL) AND id = ?
    ''';

/// Params: scene_id
/// Columns: same as [selectTake]   — take_no ascending
const selectTakesForScene = '''
        SELECT id, script_id, scene_id, take_no, file_name, media_uri, duration_ms, is_best, created_at, description
        FROM takes
        WHERE trashed_at IS NULL AND NOT EXISTS (SELECT 1 FROM scripts s WHERE s.id = takes.script_id AND s.trashed_at IS NOT NULL) AND scene_id = ?
        ORDER BY take_no ASC
    ''';

/// Params: script_id
/// Columns: same as [selectTake]
const selectTakesForScript = '''
        SELECT id, script_id, scene_id, take_no, file_name, media_uri, duration_ms, is_best, created_at, description
        FROM takes
        WHERE trashed_at IS NULL AND NOT EXISTS (SELECT 1 FROM scripts s WHERE s.id = takes.script_id AND s.trashed_at IS NOT NULL) AND script_id = ?
    ''';

/// Params: limit
/// Columns: same as [selectTake]   — all takes including free ones, created_at newest first
const selectRecentTakes = '''
        SELECT id, script_id, scene_id, take_no, file_name, media_uri, duration_ms, is_best, created_at, description
        FROM takes
        WHERE trashed_at IS NULL AND NOT EXISTS (SELECT 1 FROM scripts s WHERE s.id = takes.script_id AND s.trashed_at IS NOT NULL)
        ORDER BY created_at DESC
        LIMIT ?
    ''';

/// Params: scene_id
/// Columns: max_no
const selectMaxTakeNo = '''
        SELECT MAX(take_no) AS max_no
        FROM takes
        WHERE scene_id IS ?
    ''';

/// Params: id, script_id, scene_id, take_no, file_name, media_uri,
///         duration_ms, is_best, created_at   (script_id, scene_id may be NULL)
const insertTake = '''
        INSERT INTO takes (
            id,
            script_id,
            scene_id,
            take_no,
            file_name,
            media_uri,
            duration_ms,
            is_best,
            created_at,
            description
        )
        VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
    ''';

/// Params: take_id, seq, paragraph_id   — one row per line picked when the take was shot
const insertTakeLine = '''
        INSERT INTO take_lines (
            take_id,
            seq,
            paragraph_id   
        )
        VALUES (?, ?, ?)
    ''';

/// Params: take_id
/// Columns: paragraph_id   — ordered by seq
const selectTakeLines = '''
        SELECT paragraph_id
        FROM take_lines
        WHERE take_id = ?
        ORDER BY seq
    ''';

/// Params: take_id × n   (n = [placeholders] count)
/// Columns: take_id, paragraph_id   — each take's lines ordered by seq
String selectTakeLinesFor(int n) =>
    '''
        SELECT take_id, paragraph_id
        FROM take_lines
        WHERE take_id IN (${List.filled(n, '?').join(', ')})
        ORDER BY take_id, seq
    ''';

/// Columns: n
const countTakes = '''
        SELECT COUNT(*) AS n
        FROM takes
        WHERE trashed_at IS NULL AND NOT EXISTS (SELECT 1 FROM scripts s WHERE s.id = takes.script_id AND s.trashed_at IS NOT NULL)
    ''';

/// Params: from_ms, to_ms   — free takes created in [from, to)
/// Columns: n
const countFreeTakesBetween = '''
        SELECT COUNT(*) AS n
        FROM takes
        WHERE trashed_at IS NULL AND NOT EXISTS (SELECT 1 FROM scripts s WHERE s.id = takes.script_id AND s.trashed_at IS NOT NULL) AND script_id IS NULL AND created_at >= ? AND created_at < ?
    ''';

/// Columns: take_id, n   — takes without notes are left out
const selectNoteCounts = '''
        SELECT take_id, COUNT(*) AS n
        FROM take_notes
        WHERE trashed_at IS NULL AND NOT EXISTS (SELECT 1 FROM takes t LEFT JOIN scripts s ON t.script_id = s.id WHERE t.id = take_notes.take_id AND (t.trashed_at IS NOT NULL OR s.trashed_at IS NOT NULL))
        GROUP BY take_id
    ''';

/// Params: is_best, id
const updateTakeBest = '''
        UPDATE takes
        SET is_best = ?
        WHERE id = ?
    ''';

/// delete take with its lines and memos(DELETE ON CASCADE)
/// Params: id
const deleteTake = '''
    DELETE FROM takes WHERE id = ?
    ''';

/// Params: scene_id — id, take_no ascending
const selectTakeNumbersForScene = '''
        SELECT id, take_no
        FROM takes
        WHERE scene_id = ?
        ORDER BY take_no ASC, created_at ASC, id ASC
    ''';

/// Params: scene_id, take_no, id
const updateTakeSceneAndNumber = '''
        UPDATE takes
        SET scene_id = ?, take_no = ?
        WHERE id = ?
    ''';

/// Params: take_id
/// Columns: id, take_id, position_ms, body, created_at   — position_ms ascending
const selectNotes = '''
        SELECT id, take_id, position_ms, body, created_at
        FROM take_notes
        WHERE trashed_at IS NULL AND NOT EXISTS (SELECT 1 FROM takes t LEFT JOIN scripts s ON t.script_id = s.id WHERE t.id = take_notes.take_id AND (t.trashed_at IS NOT NULL OR s.trashed_at IS NOT NULL)) AND take_id = ?
        ORDER BY position_ms ASC
    ''';

/// Params: limit
/// Columns: same as [selectNotes]   — across all takes, created_at newest first
const selectRecentNotes = '''
        SELECT id, take_id, position_ms, body, created_at
        FROM take_notes
        WHERE trashed_at IS NULL AND NOT EXISTS (SELECT 1 FROM takes t LEFT JOIN scripts s ON t.script_id = s.id WHERE t.id = take_notes.take_id AND (t.trashed_at IS NOT NULL OR s.trashed_at IS NOT NULL))
        ORDER BY created_at DESC
        LIMIT ?
    ''';

/// Params: id, take_id, position_ms, body, created_at
const insertNote = '''
        INSERT INTO take_notes (
            id,
            take_id,
            position_ms,
            body,
            created_at
        )
        VALUES (?, ?, ?, ?, ?)
    ''';

/// Params: body, id
const updateNote = '''
        UPDATE take_notes
        SET body = ?
        WHERE id = ?
    ''';

/// Params: id
const deleteNote = '''
        DELETE FROM take_notes WHERE id = ?
    ''';

// ── Schedule: Cue events, todos, phone calendar copy ───────────────────────

/// Params: from_day, to_day   (inclusive)
/// Columns: id, title, day, start_minute, place, script_id, scene_id,
///          phone_event_id, owns_phone_event, sent_at, created_at, updated_at
///          (start_minute, place, script_id, scene_id, phone_event_id, sent_at may be NULL)
/// Order: day, then all-day (start_minute NULL) first, then start_minute.
/// sqlite => NULL first
const selectEventsBetween = '''
        SELECT id, title, day, start_minute, place, script_id, scene_id, phone_event_id, owns_phone_event, sent_at, created_at, updated_at
        FROM events
        WHERE trashed_at IS NULL AND day BETWEEN ? AND ?
        ORDER BY day ASC, start_minute ASC
    ''';

/// Params: none
/// Columns, order: same as [selectEventsBetween]
const selectAllEvents = '''
        SELECT id, title, day, start_minute, place, script_id, scene_id, phone_event_id, owns_phone_event, sent_at, created_at, updated_at
        FROM events
        WHERE trashed_at IS NULL
        ORDER BY day ASC, start_minute ASC
    ''';

/// Params: id
/// Columns: same as [selectEventsBetween]
const selectEvent = '''
        SELECT id, title, day, start_minute, place, script_id, scene_id, phone_event_id, owns_phone_event, sent_at, created_at, updated_at
        FROM events
        WHERE trashed_at IS NULL AND id = ?
        ORDER BY day ASC, start_minute ASC
    ''';

/// Params: day
/// Columns: same as [selectEventsBetween]   — the first event with day >= ?, in the same order; at most 1 row
const selectNextEvent = '''
        SELECT id, title, day, start_minute, place, script_id, scene_id, phone_event_id, owns_phone_event, sent_at, created_at, updated_at
        FROM events
        WHERE trashed_at IS NULL AND day >= ?
        ORDER BY day ASC, start_minute ASC
        LIMIT 1
    ''';

/// Params: id, title, day, start_minute, place, script_id, scene_id, phone_event_id, created_at, updated_at
const insertEvent = '''
        INSERT INTO events (
            id,
            title,
            day,
            start_minute,
            place,
            script_id,
            scene_id,
            phone_event_id,
            created_at,
            updated_at
        )
        VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
    ''';

/// Params: title, day, start_minute, place, script_id, scene_id, updated_at, id
const updateEvent = '''
        UPDATE events
        SET title = ?, day = ?, start_minute = ?, place = ?, script_id = ?, scene_id = ?, updated_at = ?
        WHERE id = ?
    ''';

/// Params: phone_event_id, sent_at, id
const updateEventSent = '''
        UPDATE events
        SET phone_event_id = ?, sent_at = ?, owns_phone_event = 1
        WHERE id = ?
    ''';

/// Params: id
const deleteEvent = '''
        DELETE FROM events WHERE id = ?
    ''';

/// Params: phone_event_id   — a phone copy to delete on the next 보내기
const insertPendingPhoneDelete = '''
        INSERT OR IGNORE INTO pending_phone_deletes (
            phone_event_id
        )
        VALUES (?)
    ''';

/// Params: none
/// Columns: phone_event_id
const selectPendingPhoneDeletes = '''
        SELECT phone_event_id
        FROM pending_phone_deletes
    ''';

/// Params: phone_event_id
const deletePendingPhoneDelete = '''
        DELETE FROM pending_phone_deletes WHERE phone_event_id = ?
    ''';

const visiblePhoneEvent = '''
        NOT EXISTS (SELECT 1 FROM dismissed_phone_events d WHERE d.id = phone_events.id)
    ''';

/// Params: from_day, to_day (inclusive), include_hidden (0 or 1)
/// Columns: id, title, day, start_minute, place   — same order as [selectEventsBetween]
const selectPhoneEventsBetween = '''
        SELECT id, title, day, start_minute, place
        FROM phone_events
        WHERE day BETWEEN ? AND ? AND (? = 1 OR $visiblePhoneEvent)
        ORDER BY day ASC, start_minute ASC
    ''';

const countVisiblePhoneEvents = 'SELECT COUNT(*) FROM phone_events WHERE $visiblePhoneEvent';

/// Params: trashed_at, instance_id
const dismissPhoneEvent = '''
        INSERT OR IGNORE INTO dismissed_phone_events (id, title, trashed_at)
        SELECT id, title, ? FROM phone_events WHERE id = ?
    ''';

/// Params: none   — empties phone_events before a new 받기 is stored
const deletePhoneEvents = '''
        DELETE FROM phone_events
    ''';

/// Params: id, title, day, start_minute, place
const insertPhoneEvent = '''
        INSERT INTO phone_events (
            id,
            title,
            day,
            start_minute,
            place
        )
        VALUES (?, ?, ?, ?, ?)
    ''';

/// Params: day
/// Columns: id, day, text, done, seq, created_at   — seq ascending
const selectTodos = '''
        SELECT id, day, text, done, seq, created_at
        FROM todos
        WHERE trashed_at IS NULL AND day = ?
        ORDER BY seq
    ''';

/// Params: day
/// Columns: max_seq   — the highest seq on that day, NULL when there is none
const selectMaxTodoSeq = '''
        SELECT MAX(seq) AS max_seq
        FROM todos
        WHERE day = ?
    ''';

/// Params: id, day, text, done, seq, created_at
const insertTodo = '''
        INSERT INTO todos (
            id,
            day,
            text,
            done,
            seq,
            created_at
        )
        VALUES (?, ?, ?, ?, ?, ?)
    ''';

/// Params: done, id
const updateTodoDone = '''
        UPDATE todos
        SET done = ?
        WHERE id = ?
    ''';

/// Params: text, id
const updateTodoText = '''
        UPDATE todos
        SET text = ?
        WHERE id = ?
    ''';

/// Params: id
const deleteTodo = '''
        DELETE FROM todos WHERE id = ?
    ''';

const updateTakeDescription = "UPDATE takes SET description = ? WHERE id = ?";

// Trash stores only timestamps on existing records. Phone/gallery assets
// never participate in expiration or emptying.
const onlyTrash = 'trashed_at IS NOT NULL';
const expiredTrash = 'trashed_at <= ?';
const activeTrashId = 'id = ? AND trashed_at IS NULL';
const restoreTrashId = 'id = ? AND trashed_at > ?';

const selectTrash = '''
  SELECT 'script' AS kind, id, title, trashed_at FROM scripts
    WHERE trashed_at IS NOT NULL
  UNION ALL SELECT 'take', t.id, t.file_name, t.trashed_at FROM takes t
    LEFT JOIN scripts s ON s.id = t.script_id
    WHERE t.trashed_at IS NOT NULL AND s.trashed_at IS NULL
  UNION ALL SELECT 'memo', m.id, COALESCE(NULLIF(m.body, ''), m.quote), m.trashed_at FROM memos m
    JOIN scripts s ON s.id = m.script_id
    WHERE m.trashed_at IS NOT NULL AND s.trashed_at IS NULL
  UNION ALL SELECT 'takeNote', n.id, COALESCE(NULLIF(n.body, ''), '시점 표시'), n.trashed_at FROM take_notes n
    JOIN takes t ON t.id = n.take_id LEFT JOIN scripts s ON s.id = t.script_id
    WHERE n.trashed_at IS NOT NULL AND t.trashed_at IS NULL AND s.trashed_at IS NULL
  UNION ALL SELECT 'event', id, title, trashed_at FROM events
    WHERE trashed_at IS NOT NULL
  UNION ALL SELECT 'phoneEvent', id, title, trashed_at FROM dismissed_phone_events
    WHERE trashed_at IS NOT NULL
  UNION ALL SELECT 'todo', id, text, trashed_at FROM todos
    WHERE trashed_at IS NOT NULL
  ORDER BY trashed_at DESC, kind, id
''';
