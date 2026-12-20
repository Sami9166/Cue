import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:sqflite/sqflite.dart';

import 'repositories.dart';
import 'sqlite/database.dart';
import 'sqlite/sqlite_repositories.dart';
import 'trash.dart';

/// Opened once, on first use.
final databaseProvider = Provider<Future<Database>>((ref) => openCueDatabase());

final scriptRepositoryProvider = Provider<ScriptRepository>((ref) => SqliteScriptRepository(ref.watch(databaseProvider)));

final annotationRepositoryProvider = Provider<AnnotationRepository>((ref) => SqliteAnnotationRepository(ref.watch(databaseProvider)));

final takeRepositoryProvider = Provider<TakeRepository>((ref) => SqliteTakeRepository(ref.watch(databaseProvider)));

final scheduleRepositoryProvider = Provider<ScheduleRepository>((ref) => SqliteScheduleRepository(ref.watch(databaseProvider)));

final trashProvider = Provider<Trash>((ref) => Trash(ref.watch(databaseProvider)));
