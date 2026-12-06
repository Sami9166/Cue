import 'dart:io';

import 'package:cue/data/sqlite/database.dart';
import 'package:cue/data/sqlite/sqlite_repositories.dart';
import 'package:flutter_test/flutter_test.dart' show addTearDown;
import 'package:path/path.dart' as p;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

/// The app's SQLite repositories on a fresh database file of its own, so tests
/// run the real statements in sql.dart. Deleted when the test ends.
class TestStore {
  TestStore() : this._(_open());
  TestStore._(this.db)
    : scripts = SqliteScriptRepository(db),
      annotations = SqliteAnnotationRepository(db),
      takes = SqliteTakeRepository(db),
      schedule = SqliteScheduleRepository(db);

  final Future<Database> db;
  final SqliteScriptRepository scripts;
  final SqliteAnnotationRepository annotations;
  final SqliteTakeRepository takes;
  final SqliteScheduleRepository schedule;

  static Future<Database> _open() async {
    sqfliteFfiInit();
    final dir = Directory.systemTemp.createTempSync('cue_test');
    final db = await openCueDatabase(factory: databaseFactoryFfi, path: p.join(dir.path, 'cue.db'));
    addTearDown(() async {
      await db.close();
      dir.deleteSync(recursive: true);
    });
    return db;
  }
}
