import 'package:flutter_test/flutter_test.dart';
import 'package:cue/data/sqlite/sql.dart' as sql;
import 'package:cue/data/records_page.dart';
import '../support/test_store.dart';

void main() {
  test('compare full take query with indexed first-page query', () async {
    final store = TestStore();
    final db = await store.db;
    final batch = db.batch();
    for (var i = 0; i < 50; i++) {
      batch.rawInsert("INSERT INTO scripts(id,title,source_name,source_format,created_at) VALUES (?,?,?,?,?)",
          ['script-$i', '대본 $i', 'script.txt', 'txt', i]);
      batch.rawInsert("INSERT INTO paragraphs(id,script_id,seq,text) VALUES (?,?,?,?)",
          ['paragraph-$i', 'script-$i', 0, '대사 $i']);
      batch.rawInsert("INSERT INTO scenes(id,script_id,seq,name,start_paragraph_id) VALUES (?,?,?,?,?)",
          ['scene-$i', 'script-$i', 0, '씬 $i', 'paragraph-$i']);
    }
    for (var i = 0; i < 10000; i++) {
      batch.rawInsert(sql.insertTake, [
        'take-$i', 'script-${i % 50}', 'scene-${i % 50}', i, '테이크 $i', 'content://video/$i', 1000, 0,
        1700000000000 + i, '',
      ]);
      if (i.isEven) {
        batch.rawInsert("INSERT INTO take_notes(id,take_id,position_ms,body,created_at) VALUES (?,?,?,?,?)",
            ['note-$i', 'take-$i', 0, '메모 $i', i]);
      }
    }
    for (var i = 0; i < 5000; i++) {
      batch.rawInsert(sql.insertMemo, [
        'memo-$i', 'script-${i % 50}', 'paragraph-${i % 50}',
        0, 2, '대사', '메모 $i', 0, i, i,
      ]);
    }
    await batch.commit(noResult: true);
    await db.execute('DROP INDEX takes_live_created');
    Future<int> measure(String query, List<Object?> arguments, int expected) async {
      final results = <int>[];
      for (var i = 0; i < 8; i++) {
        final watch = Stopwatch()..start();
        final rows = await db.rawQuery(query, arguments);
        watch.stop();
        expect(rows.length, expected);
        if (i > 1) results.add(watch.elapsedMicroseconds);
      }
      results.sort();
      return results[results.length ~/ 2];
    }
    final before = await measure(sql.selectRecentTakes, [1 << 30], 10000);
    await db.execute(sql.createTakesLiveCreatedIndex);
    final indexedFull = await measure(sql.selectRecentTakes, [1 << 30], 10000);
    const args = [null, null, null, null, 30];
    final after = await measure(takeListPageSql, args, 30);
    final plan = await db.rawQuery('EXPLAIN QUERY PLAN $takeListPageSql', args);
    final firstPage = await RecordsPageStore(store.db).takes();
    expect(firstPage.length, 30);
    expect(firstPage.first.take.id, 'take-9999');
    print('10000 takes SQLite FFI median: full=$before µs, indexed full=$indexedFull µs, first indexed page=$after µs');
    print('Query plan: $plan');
    Future<int> benchmark(Future<void> Function() run) async {
      final timings = <int>[];
      for (var i = 0; i < 8; i++) {
        final clock = Stopwatch()..start();
        await run();
        clock.stop();
        if (i >= 2) timings.add(clock.elapsedMicroseconds);
      }
      timings.sort();
      return timings[timings.length ~/ 2];
    }
    final oldNotes = await benchmark(() async {
      expect((await db.rawQuery(sql.selectRecentMemos, [1 << 30])).length, 5000);
      expect((await db.rawQuery(sql.selectRecentNotes, [1 << 30])).length, 5000);
    });
    final records = RecordsPageStore(store.db);
    final dateNotes = await benchmark(() async {
      expect((await records.notes()).length, 30);
    });
    final scriptNotes = await benchmark(() async {
      expect((await records.notes(byScript: true)).length, 30);
    });
    final matchingNotes = await benchmark(() async {
      expect((await records.notes(search: '메모')).length, 30);
    });
    print('10000 notes (5000 script + 5000 take) SQLite FFI median: old two full SQL queries=$oldNotes µs, actual date page=$dateNotes µs, script page=$scriptNotes µs, search page=$matchingNotes µs');
  });
}
