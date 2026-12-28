import '../domain/annotation.dart';
import '../domain/new_script.dart';
import '../domain/schedule.dart';
import '../domain/script.dart';
import '../domain/take.dart';

/// Thrown by repositories for invalid input or storage failure. The UI shows
/// [message] and keeps the user's input.
class RepositoryException implements Exception {
  const RepositoryException(this.message);
  final String message;
  @override
  String toString() => 'RepositoryException: $message';
}

/// Trimmed event title, or throws.
String checkEventTitle(String title) {
  final t = title.trim();
  if (t.isEmpty) throw const RepositoryException('제목을 입력해 주세요.');
  return t;
}

/// Trimmed todo text, or throws.
String checkTodoText(String text) {
  final t = text.trim();
  if (t.isEmpty) throw const RepositoryException('할 일을 입력해 주세요.');
  if (t.length > Todo.maxLength)
    throw const RepositoryException('할 일은 ${Todo.maxLength}자까지 쓸 수 있어요.');
  return t;
}

/// Contract for the SQLite implementation.
abstract interface class ScriptRepository {
  /// Ordered by lastOpenedAt desc; never-opened scripts after, by createdAt desc.
  Future<List<ScriptSummary>> listScripts();

  Future<Script?> getScript(String id);

  /// Script metadata and scene boundaries without loading every paragraph.
  Future<Script?> getScriptOutline(String id);

  /// Paragraphs between this scene's start and the next scene's start.
  Future<List<Paragraph>> paragraphsForScene(String scriptId, String sceneId);

  /// Assigns ids and stores everything atomically. Throws on blank title.
  Future<Script> createScript(NewScript script);

  Future<void> appendScenes(
    Script target,
    NewScript part, {
    List<String> warnings = const [],
  });

  /// Throws [RepositoryException] when [title] is blank after trim.
  Future<void> renameScript(String id, String title);

  /// Deletes the script with its paragraphs, scenes, highlights, memos, takes
  /// and take notes (video files are the caller's business).
  Future<void> deleteScript(String id);

  /// Replaces scenes and moves takes from every removed scene id in one atomic
  /// storage operation. [takeMoves] maps each removed scene id to a kept scene
  /// id. Moved takes are appended after the target scene's existing takes.
  Future<int> mergeScenes(
    String scriptId,
    List<Scene> scenes,
    Map<String, String> takeMoves,
  );

  /// Null means the other mode has not been used. An empty set means all lines were cleared.
  Future<({bool solo, Set<String>? other})> scenePicks(String sceneId);

  Future<void> setPicked(
    String scriptId,
    Map<String, bool> changes, {
    ({String sceneId, bool solo, Set<String>? other})? mode,
  });

  /// Apply a role to the selected paragraphs, or null to restore detection.
  Future<void> setSpeaker(String scriptId, Set<String> ids, String? speaker);

  /// Updates existing paragraphs and their annotation ranges atomically.
  /// Throws if any expected text no longer matches or any edit is invalid.
  /// Returns the IDs of the changed paragraphs.
  Future<Set<String>> editParagraphTexts(
    String scriptId,
    Map<String, ({String expectedText, String text})> changes,
  );

  Future<void> setToggles(
    String scriptId, {
    DialogueDisplay? display,
    bool? hideNotes,
  });

  Future<void> markOpened(String scriptId, String sceneId);
}

/// Takes and their time notes (design 5.5–5.6, part 2). Video files live in the
/// gallery; this stores only the records. A take without a scene is free shooting.
abstract interface class TakeRepository {
  Future<Take?> getTake(String takeId);

  /// takeNo ascending.
  Future<List<Take>> takesForScene(String sceneId);

  Future<List<Take>> takesForScript(String scriptId);

  /// Across all scripts and free shooting, newest createdAt first.
  Future<List<Take>> recentTakes({int limit = 20});

  /// Highest takeNo in the scene + 1 (1 for an empty scene); null counts free takes.
  Future<int> nextTakeNo(String? sceneId);

  Future<int> countTakes();

  /// Free takes created at or after [from] and before [to].
  Future<int> countFreeTakes(DateTime from, DateTime to);

  /// Note count per take id; takes without notes are absent.
  Future<Map<String, int>> noteCounts();

  Future<Take> addTake({
    String? scriptId,
    String? sceneId,
    required int takeNo,
    required String fileName,
    required String mediaUri,
    required int durationMs,
    List<String> lineIds = const [],
    String description = '',
  });

  Future<void> updateDescription(String takeId, String description);

  Future<void> renameTake(String takeId, String name);

  /// Move an imported gallery take to a scene, or unlink it from its script.
  Future<void> setImportedTakeScene(
    String takeId, {
    String? scriptId,
    String? sceneId,
  });

  Future<void> setBest(String takeId, bool best);

  /// Deletes the record and its notes. The video file is handled by the caller.
  Future<void> deleteTake(String takeId);

  /// positionMs ascending.
  Future<List<TakeNote>> notesFor(String takeId);

  /// Across all takes, newest createdAt first.
  Future<List<TakeNote>> recentNotes({int limit = 20});

  Future<TakeNote> addNote(String takeId, int positionMs, {String body = ''});

  Future<void> updateNote(TakeNote note);

  Future<void> deleteNote(String noteId);
}

/// Cue events, todos, and the last snapshot received from the phone calendar.
/// Days are [dayKey] strings; ranges are inclusive.
abstract interface class ScheduleRepository {
  /// day ascending, all-day first, then startMinute.
  Future<List<CueEvent>> eventsBetween(String fromDay, String toDay);

  Future<List<CueEvent>> allEvents();

  Future<CueEvent?> getEvent(String id);

  /// The first Cue event on or after [day] (for the D-day card).
  Future<CueEvent?> nextEvent(String day);

  /// Throws [RepositoryException] when [title] is blank after trim.
  Future<CueEvent> addEvent({
    required String title,
    required String day,
    int? startMinute,
    String? place,
    String? scriptId,
    String? sceneId,
    String? linkedPhoneEventId,
  });

  /// Saves title, day, time, place and script; bumps updatedAt.
  Future<void> updateEvent(CueEvent event);

  /// Removes the event. If it was sent, its phone copy is queued for deletion.
  Future<void> deleteEvent(String id);

  /// Records the phone copy written by 보내기. Does not bump updatedAt.
  Future<void> markSent(String id, String phoneEventId, DateTime sentAt);

  /// Phone copies of deleted Cue events, still to be removed from the phone.
  Future<List<String>> pendingPhoneDeletes();

  Future<void> clearPhoneDelete(String phoneEventId);

  /// Same order as [eventsBetween].
  Future<List<PhoneEvent>> phoneEventsBetween(String fromDay, String toDay, {bool includeHidden = false});

  /// Replaces the phone snapshot, retaining local dismissals. Returns the
  /// number of visible events.
  Future<int> replacePhoneEvents(List<PhoneEvent> events);

  /// In the order they were added.
  Future<List<Todo>> todosFor(String day);

  /// Throws [RepositoryException] when blank or longer than [Todo.maxLength].
  Future<Todo> addTodo(String day, String text);

  Future<void> setTodoDone(String id, bool done);

  /// Same checks as [addTodo].
  Future<void> renameTodo(String id, String text);

  Future<void> deleteTodo(String id);
}

abstract interface class AnnotationRepository {
  Future<SceneAnnotations> annotationsForScene(String scriptId, String sceneId);

  Future<List<Highlight>> highlightsFor(String scriptId);

  Future<Highlight> addHighlight({
    required String scriptId,
    required String paragraphId,
    required int start,
    required int end,
    int colorIndex = 0,
    bool underline = false,
  });

  Future<List<InkStroke>> inksFor(String scriptId);

  Future<void> addInk(InkStroke stroke);

  Future<void> deleteInk(String id);

  /// Restores annotation history in one transaction, retaining stable ids.
  Future<void> replaceMarks(
    String scriptId,
    List<Highlight> highlights,
    List<InkStroke> inks,
  );

  /// Replaces only marks attached to paragraphs in [sceneId].
  Future<void> replaceSceneMarks(
    String scriptId,
    String sceneId,
    List<Highlight> highlights,
    List<InkStroke> inks,
  );

  Future<void> deleteHighlight(String id);

  Future<List<Memo>> memosFor(String scriptId);

  /// Across all scripts, newest updatedAt first.
  Future<List<Memo>> recentMemos({int limit = 20});

  Future<Memo> addMemo({
    required String scriptId,
    required String paragraphId,
    required int start,
    required int end,
    required String quote,
    required String body,
    required bool remindBeforeShoot,
  });

  Future<void> updateMemo(Memo memo);

  Future<void> deleteMemo(String id);
}

typedef SceneAnnotations = ({
  List<Highlight> highlights,
  List<Memo> memos,
  List<InkStroke> inks,
});
