import 'package:sqflite/sqflite.dart';

import 'sqlite/sql.dart' as sql;

enum TrashKind {
  script('scripts', '대본'),
  take('takes', '테이크'),
  memo('memos', '대본 메모'),
  takeNote('take_notes', '테이크 메모'),
  event('events', '일정'),
  phoneEvent('dismissed_phone_events', '일정'),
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
    await db.transaction((txn) => _purgeExpired(txn, cutoff));
  }

  static Future<void> _purgeExpired(DatabaseExecutor txn, int cutoff) async {
    for (final kind in TrashKind.values) {
      await _purge(txn, kind, sql.expiredTrash, [cutoff]);
    }
  }

  static Future<void> _purge(
    DatabaseExecutor txn,
    TrashKind kind,
    String where, [
    List<Object?>? args,
  ]) async {
    if (kind == TrashKind.phoneEvent) {
      // Expiry removes the trash entry, not the dismissal of the original.
      await txn.update(
        kind.table,
        {'title': '', 'trashed_at': null},
        where: where,
        whereArgs: args,
      );
    } else {
      await txn.delete(kind.table, where: where, whereArgs: args);
    }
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
      if (kind == TrashKind.phoneEvent) {
        batch.rawInsert(sql.dismissPhoneEvent, [now, id]);
        continue;
      }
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
      final cutoff = _cutoff(DateTime.now());
      await _purgeExpired(txn, cutoff);
      if (entry.kind == TrashKind.phoneEvent) {
        return await txn.delete(
              entry.kind.table,
              where: sql.restoreTrashId,
              whereArgs: [entry.id, cutoff],
            ) != 0;
      }
      return await txn.update(
            entry.kind.table,
            {'trashed_at': null},
            where: sql.restoreTrashId,
            whereArgs: [entry.id, cutoff],
          ) !=
          0;
    });
  }

  Future<void> empty() async {
    await (await _db).transaction((txn) async {
      for (final kind in TrashKind.values) {
        await _purge(txn, kind, sql.onlyTrash);
      }
    });
  }
}
