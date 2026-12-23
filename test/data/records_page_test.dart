import 'package:cue/data/records_page.dart';
import 'package:cue/data/sqlite/sql.dart' as sql;
import 'package:flutter_test/flutter_test.dart';

import '../support/test_store.dart';

void main() {
  test('pages keep equal timestamps and omit trashed takes', () async {
    final store = TestStore();
    final db = await store.db;
    for (var i = 0; i < 7; i++) {
      await db.rawInsert(sql.insertTake, [
        'take-$i', null, null, i, 'Take $i', 'content://$i',
        100, 0, 1000, '',
      ]);
    }
    await db.rawUpdate('UPDATE takes SET trashed_at = 1 WHERE id = ?', ['take-3']);
    final reader = RecordsPageStore(Future.value(db));
    final first = await reader.takes(limit: 3);
    final second = await reader.takes(
      limit: 3,
      beforeCreatedAt: first.last.take.createdAt,
      beforeId: first.last.take.id,
    );
    expect([...first, ...second].map((row) => row.take.id).toList(),
        ['take-6', 'take-5', 'take-4', 'take-2', 'take-1', 'take-0']);
    expect(await reader.takeIds(), [...first, ...second].map((r) => r.take.id));
    expect(await reader.notes(), isEmpty);
    for (var i = 0; i < 5; i++) {
      await db.rawInsert(sql.insertNote, ['note-$i', 'take-0', i, '메모 $i', 2000]);
    }
    final notes1 = await reader.notes(limit: 2);
    final notes2 = await reader.notes(limit: 3, beforeDate: notes1.last.date, beforeId: notes1.last.cursorId);
    expect([...notes1, ...notes2].map((n) => n.id).toList(),
        ['note-4', 'note-3', 'note-2', 'note-1', 'note-0']);
    expect((await reader.notes(search: '메모 2')).single.id, 'note-2');
    expect(await reader.noteIds('메모 2'), [(isMemo: false, id: 'note-2')]);
    expect(await reader.noteIds(''), hasLength(5));
    final grouped1 = await reader.takes(limit: 3, byScript: true);
    final grouped2 = await reader.takes(limit: 3, byScript: true,
      beforeCreatedAt: grouped1.last.take.createdAt, beforeId: grouped1.last.take.id,
      beforeSource: grouped1.last.source, beforeScriptId: grouped1.last.groupId);
    expect([...grouped1, ...grouped2].map((n) => n.take.id).toSet().length, 6);
    final groupedNotes1 = await reader.notes(limit: 2, byScript: true);
    final groupedNotes2 = await reader.notes(limit: 3, byScript: true,
      beforeDate: groupedNotes1.last.date, beforeId: groupedNotes1.last.cursorId,
      beforeSource: groupedNotes1.last.source, beforeScriptId: groupedNotes1.last.scriptId);
    expect([...groupedNotes1, ...groupedNotes2].map((n) => n.id).toSet().length, 5);
    for (final id in ['a', 'b']) {
      await db.rawInsert("INSERT INTO scripts (id,title,source_name,source_format,created_at) VALUES (?,?,?,?,?)", [id, '작품', '', 'txt', 0]);
      await db.rawInsert(sql.insertTake, ['linked-$id', id, null, 1, 'take', 'uri', 1, 0, 9999, '']);
      await db.rawInsert(sql.insertNote, ['linked-note-$id', 'linked-$id', 0, '메모', 9999]);
    }
    final takesAll = <TakeListEntry>[];
    while (true) {
      final last = takesAll.isEmpty ? null : takesAll.last;
      final page = await reader.takes(limit: 2, byScript: true,
        beforeCreatedAt: last?.take.createdAt, beforeId: last?.take.id,
        beforeSource: last?.source, beforeScriptId: last?.groupId);
      if (page.isEmpty) break;
      takesAll.addAll(page);
    }
    expect(takesAll.length, 8);
    expect(takesAll.map((x) => x.take.id).toSet().length, 8);
    final notesAll = <NoteListEntry>[];
    while (true) {
      final last = notesAll.isEmpty ? null : notesAll.last;
      final page = await reader.notes(limit: 2, byScript: true,
        beforeDate: last?.date, beforeId: last?.cursorId,
        beforeSource: last?.source, beforeScriptId: last?.scriptId);
      if (page.isEmpty) break;
      notesAll.addAll(page);
    }
    expect(notesAll.length, 7);
    expect(notesAll.map((x) => x.id).toSet().length, 7);
    await db.close();
  });
}
