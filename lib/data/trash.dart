import 'package:sqflite/sqflite.dart';

import 'sqlite/sql.dart' as sql;

enum TrashKind {
  script('scripts', '대본'),
  take('takes', '테이크'),
  memo('memos', '대본 메모'),
  takeNote('take_notes', '테이크 메모'),
  event('events', '일정'),
  todo('todos', '할 일');

  const TrashKind(this.table, this.label);
  final String table;
  final String label;
}

typedef TrashTarget = (TrashKind, String);

typedef TrashEntry = ({
  TrashKind kind,
  String id,
  String title,
  DateTime expires,
});

const trashLifetime = Duration(days: 7);

class Trash {
  Trash(this._db);
  final Future<Database> _db;

  int _cutoff(DateTime now) =>
      now.subtract(trashLifetime).millisecondsSinceEpoch;

  static Future<void> purgeExpired(Database db, {DateTime? now}) async {
    final cutoff = (now ?? DateTime.now())
        .subtract(trashLifetime)
        .millisecondsSinceEpoch;
    await db.transaction((txn) async {
      for (final kind in TrashKind.values) {
        await txn.delete(
          kind.table,
          where: sql.expiredTrash,
          whereArgs: [cutoff],
        );
      }
    });
  }

  Future<int> count() async {
    final db=await _db;
    await purgeExpired(db);
    return Sqflite.firstIntValue(await db.rawQuery('SELECT COUNT(*) FROM (${sql.selectTrash})'))!;
  }

  Future<List<TrashEntry>> list({int? limit,int offset=0}) async {
    final db = await _db;
    if(limit==null) await purgeExpired(db);
    return [
      for (final row in await db.rawQuery(limit==null?sql.selectTrash:'${sql.selectTrash} LIMIT ? OFFSET ?',limit==null?null:[limit,offset]))
        (
          kind: TrashKind.values.byName(row['kind'] as String),
          id: row['id'] as String,
          title: row['title'] as String,
          expires: DateTime.fromMillisecondsSinceEpoch(row['trashed_at'] as int)
              .add(trashLifetime),
        ),
    ];
  }

  Future<void> move(TrashKind kind, String id) => moveAll({(kind, id)});

  Future<void> moveAll(Set<TrashTarget> targets) async {
    final batch = (await _db).batch();
    final now = DateTime.now().millisecondsSinceEpoch;
    for (final (kind, id) in targets) {
      batch.update(
        kind.table,
        {'trashed_at': now},
        where: sql.activeTrashId,
        whereArgs: [id],
      );
    }
    await batch.commit(noResult: true);
  }

  Future<bool> restore(TrashEntry entry) async {
    final db = await _db;
    return db.transaction((txn) async {
      // A restored child must not outlive an expired parent.
      for (final kind in TrashKind.values) {
        await txn.delete(
          kind.table,
          where: sql.expiredTrash,
          whereArgs: [_cutoff(DateTime.now())],
        );
      }
      return await txn.update(
            entry.kind.table,
            {'trashed_at': null},
            where: sql.restoreTrashId,
            whereArgs: [entry.id, _cutoff(DateTime.now())],
          ) !=
          0;
    });
  }

  Future<void> empty() async {
    await (await _db).transaction((txn) async {
      for (final kind in TrashKind.values) {
        await txn.delete(kind.table, where: sql.onlyTrash);
      }
    });
  }
}
