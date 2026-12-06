import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../domain/annotation.dart';
import '../domain/script.dart';
import '../domain/take.dart';
import '../parse/script_parser.dart';
import 'providers.dart';
import 'schedule_queries.dart';

/// Read-side providers for screens. Anything that writes calls [refreshData]
/// afterwards so every screen re-reads from the repository.
final scriptListProvider = FutureProvider.autoDispose<List<ScriptSummary>>((ref) => ref.watch(scriptRepositoryProvider).listScripts());

final scriptProvider = FutureProvider.autoDispose.family<Script?, String>((ref, id) => ref.watch(scriptRepositoryProvider).getScript(id));

/// A memo with what the record and home rows show next to it.
class MemoRecord {
  const MemoRecord(this.memo, this.script, this.sceneIndex);
  final Memo memo;
  final Script script;
  final int sceneIndex;

  /// The speaker mark of the memo's paragraph ("지아"), or ''.
  String get speakerName {
    final p = script.paragraphs.where((p) => p.id == memo.paragraphId).firstOrNull;
    return p == null ? '' : speakerMark(p.text)?.name ?? '';
  }
}

Future<Script?> Function(String) _scriptCache(Ref ref) {
  final repo = ref.watch(scriptRepositoryProvider);
  final cache = <String, Script?>{};
  return (id) async => cache.containsKey(id) ? cache[id] : cache[id] = await repo.getScript(id);
}

/// All memos, newest first.
final memoRecordsProvider = FutureProvider.autoDispose<List<MemoRecord>>((ref) async {
  final memos = await ref.watch(annotationRepositoryProvider).recentMemos(limit: 1 << 30);
  final script = _scriptCache(ref);
  return [
    for (final m in memos)
      if (await script(m.scriptId) case final s?) MemoRecord(m, s, s.sceneIndexOfParagraph(m.paragraphId)),
  ];
});

/// A take with its script and scene position. Free takes have no script.
class TakeRecord {
  const TakeRecord(this.take, this.script, this.sceneIndex, this.noteCount);
  final Take take;
  final Script? script;
  final int sceneIndex;
  final int noteCount;

  /// "씬 02 테이크 03", or the saved name for free shooting.
  String get title {
    String two(int n) => n.toString().padLeft(2, '0');
    return script == null ? take.fileName : '씬 ${two(sceneIndex + 1)} 테이크 ${two(take.takeNo)}';
  }

  /// The script title, or 자유 촬영.
  String get source => script?.title ?? '자유 촬영';

  /// "대사 2, 메모 1", leaving out what is zero.
  String get tally => [if (take.lineIds.isNotEmpty) '대사 ${take.lineIds.length}', if (noteCount > 0) '메모 $noteCount'].join(', ');

  /// Groups free takes together in 노트.
  String get groupId => script?.id ?? '';
}

/// A time note with its take.
class TakeNoteRecord {
  const TakeNoteRecord(this.note, this.take);
  final TakeNote note;
  final TakeRecord take;
}

Future<TakeRecord?> _takeRecord(Ref ref, Take t, Future<Script?> Function(String) script) async {
  final s = t.scriptId == null ? null : await script(t.scriptId!);
  if (s == null && !t.isFree) return null;
  final notes = await ref.read(takeRepositoryProvider).notesFor(t.id);
  return TakeRecord(t, s, s?.scenes.indexWhere((x) => x.id == t.sceneId) ?? -1, notes.length);
}

/// All takes, newest first.
final takeRecordsProvider = FutureProvider.autoDispose<List<TakeRecord>>((ref) async {
  final takes = await ref.watch(takeRepositoryProvider).recentTakes(limit: 1 << 30);
  final script = _scriptCache(ref);
  return [
    for (final t in takes)
      if (await _takeRecord(ref, t, script) case final r?) r,
  ];
});

/// All time notes, newest first.
final takeNoteRecordsProvider = FutureProvider.autoDispose<List<TakeNoteRecord>>((ref) async {
  final repo = ref.watch(takeRepositoryProvider);
  final notes = await repo.recentNotes(limit: 1 << 30);
  final takes = {for (final r in await ref.watch(takeRecordsProvider.future)) r.take.id: r};
  return [
    for (final n in notes)
      if (takes[n.takeId] case final t?) TakeNoteRecord(n, t),
  ];
});

/// Takes of one scene, takeNo ascending.
final sceneTakesProvider = FutureProvider.autoDispose.family<List<TakeRecord>, String>((ref, sceneId) async {
  final takes = await ref.watch(takeRepositoryProvider).takesForScene(sceneId);
  final script = _scriptCache(ref);
  return [
    for (final t in takes)
      if (await _takeRecord(ref, t, script) case final r?) r,
  ];
});

/// Takes of one script (for scene rows and delete counts).
final scriptTakesProvider = FutureProvider.autoDispose.family<List<Take>, String>((ref, scriptId) => ref.watch(takeRepositoryProvider).takesForScript(scriptId));

void refreshData(WidgetRef ref) {
  ref.invalidate(scriptListProvider);
  ref.invalidate(scriptProvider);
  ref.invalidate(memoRecordsProvider);
  ref.invalidate(takeRecordsProvider);
  ref.invalidate(takeNoteRecordsProvider);
  ref.invalidate(sceneTakesProvider);
  ref.invalidate(scriptTakesProvider);
  // Event rows show script titles and scenes.
  refreshSchedule(ref);
}
