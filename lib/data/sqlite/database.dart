import 'package:path/path.dart' as p;
import 'package:sqflite/sqflite.dart';

import '../trash.dart';
import 'sql.dart' as sql;

/// Opens (and on first run creates) the app's database, using only the
/// statements in sql.dart. Tests pass their own [factory] and [path].
Future<Database> openCueDatabase({
  DatabaseFactory? factory,
  String? path,
}) async {
  return (factory ?? databaseFactory).openDatabase(
    path ?? p.join(await getDatabasesPath(), 'cue.db'),
    options: OpenDatabaseOptions(
      version: sql.schemaVersion,
      onConfigure: (db) => db.execute('PRAGMA foreign_keys = ON'),
      onCreate: (db, _) async {
        if (sql.createTables.isEmpty)
          throw StateError('lib/data/sqlite/sql.dart의 createTables가 비어 있어요.');
        for (final s in sql.createTables) {
          await db.execute(s);
        }
      },
      onOpen: (db) => Trash.purgeExpired(db),
      onUpgrade: (db, from, to) async {
        for (var v = from; v < to; v++) {
          final steps =
              sql.migrations[v] ??
              (throw StateError(
                'lib/data/sqlite/sql.dart의 migrations[$v]가 없어요.',
              ));
          for (final s in steps) {
            await db.execute(s);
          }
        }
      },
    ),
  );
}

DateTime _last = DateTime.fromMillisecondsSinceEpoch(0);

/// Strictly increasing, so "newest first" ordering is stable within one millisecond.
DateTime cueNow() {
  var now = DateTime.now();
  if (!now.isAfter(_last)) now = _last.add(const Duration(milliseconds: 1));
  return _last = now;
}
