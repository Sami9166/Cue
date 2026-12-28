import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:uuid/uuid.dart';

import '../../data/providers.dart';
import '../../data/trash.dart';
import '../../domain/annotation.dart';
import '../../domain/script.dart';
import '../../parse/roles.dart';

class ReadingState {
  const ReadingState({
    required this.script,
    required this.sceneIndex,
    required this.paragraphs,
    this.displayMode = DialogueDisplay.visible,
    this.revealed = const {},
    this.highlights = const [],
    this.memos = const [],
    this.inks = const [],
  });
  final List<InkStroke> inks;
  final Script script;
  final int sceneIndex;
  final List<Paragraph> paragraphs;
  final DialogueDisplay displayMode;

  /// Masked lines the user opened. Not stored: leaving the screen resets it.
  final Set<String> revealed;
  final List<Highlight> highlights;
  final List<Memo> memos;

  Scene get scene => script.scenes[sceneIndex];

  /// UTF-16 offset where the hidden suffix starts; length means fully visible.
  /// The speaker label and the first word remain intact in hint mode.
  int maskedFrom(Paragraph p) {
    final text = p.text;
    if (!p.picked ||
        revealed.contains(p.id) ||
        displayMode == DialogueDisplay.visible ||
        p.isDirection)
      return text.length;
    final split = p.dialogueStart;
    if (split == text.length || displayMode == DialogueDisplay.hidden)
      return split;
    final firstWord = RegExp(r'\S+').firstMatch(text.substring(split));
    if (firstWord == null) return text.length;
    final end = split + firstWord.end;
    return text.substring(end).trim().isEmpty ? text.length : end;
  }

  bool isMasked(Paragraph p) => maskedFrom(p) < p.text.length;

  ReadingState copyWith({
    Script? script,
    int? sceneIndex,
    List<Paragraph>? paragraphs,
    DialogueDisplay? displayMode,
    Set<String>? revealed,
    List<Highlight>? highlights,
    List<Memo>? memos,
    List<InkStroke>? inks,
  }) => ReadingState(
    inks: inks ?? this.inks,
    script: script ?? this.script,
    sceneIndex: sceneIndex ?? this.sceneIndex,
    paragraphs: paragraphs ?? this.paragraphs,
    displayMode: displayMode ?? this.displayMode,
    revealed: revealed ?? this.revealed,
    highlights: highlights ?? this.highlights,
    memos: memos ?? this.memos,
  );
}

final readingProvider = AsyncNotifierProvider.autoDispose
    .family<ReadingController, ReadingState, String>(ReadingController.new);

class ReadingController extends AsyncNotifier<ReadingState> {
  ReadingController(this.scriptId);
  final String scriptId;
  final _undo = <(List<Highlight>, List<InkStroke>)>[];
  final _redo = <(List<Highlight>, List<InkStroke>)>[];
  Future<void> _pending = Future.value();
  bool get canUndo => _undo.isNotEmpty;
  bool get canRedo => _redo.isNotEmpty;

  Future<T> _mutate<T>(Future<T> Function() action, {bool history = true}) {
    // Finish saving queued strokes even if the reader closes immediately.
    final keepAlive = ref.keepAlive();
    final result = _pending.then((_) async {
      final before = (_s.highlights, _s.inks);
      final value = await action();
      if (history &&
          (!identical(before.$1, _s.highlights) ||
              !identical(before.$2, _s.inks))) {
        _undo.add(before);
        if (_undo.length > 100) _undo.removeAt(0);
        _redo.clear();
        _emit(_s.copyWith());
      }
      return value;
    });
    _pending = result.then<void>((_) {}, onError: (Object _, StackTrace _) {});
    return result.whenComplete(keepAlive.close);
  }

  Future<void> replaceMarks(
    List<Highlight> highlights,
    List<InkStroke> inks,
  ) async {
    await ref
        .read(annotationRepositoryProvider)
        .replaceSceneMarks(scriptId, _s.scene.id, highlights, inks);
    _emit(_s.copyWith(highlights: List.of(highlights), inks: List.of(inks)));
  }

  Future<void> undo() => _history(_undo, _redo);
  Future<void> redo() => _history(_redo, _undo);
  Future<void> _history(
    List<(List<Highlight>, List<InkStroke>)> from,
    List<(List<Highlight>, List<InkStroke>)> to,
  ) => _mutate(() async {
    if (from.isEmpty) return;
    final before = (_s.highlights, _s.inks);
    final target = from.last;
    await replaceMarks(target.$1, target.$2);
    from.removeLast();
    to.add(before);
    _emit(_s.copyWith());
  }, history: false);

  ReadingState get _s => state.requireValue;
  void _emit(ReadingState s) => state = AsyncData(s);

  @override
  Future<ReadingState> build() async {
    final script = await ref
        .read(scriptRepositoryProvider)
        .getScriptOutline(scriptId);
    if (script == null) throw StateError('대본을 찾을 수 없어요.');
    final i = script.scenes.indexWhere((s) => s.id == script.lastSceneId);
    final sceneIndex = i < 0 ? 0 : i;
    final scene = script.scenes[sceneIndex];
    final repository = ref.read(scriptRepositoryProvider);
    final annotations = ref.read(annotationRepositoryProvider);
    final paragraphs = await repository.paragraphsForScene(scriptId, scene.id);
    final marks = await annotations.annotationsForScene(scriptId, scene.id);
    return ReadingState(
      script: script,
      sceneIndex: sceneIndex,
      paragraphs: paragraphs,
      displayMode: script.display,
      highlights: marks.highlights,
      memos: marks.memos,
      inks: marks.inks,
    );
  }

  Future<Script> _reload() async =>
      (await ref.read(scriptRepositoryProvider).getScriptOutline(scriptId))!;

  Future<void> goToScene(int index) async {
    if (index < 0 || index >= _s.script.scenes.length) return;
    await ref
        .read(scriptRepositoryProvider)
        .markOpened(scriptId, _s.script.scenes[index].id);
    if (_s.sceneIndex == index) return;
    final script = await _reload();
    final scene = script.scenes[index];
    final repository = ref.read(scriptRepositoryProvider);
    final annotations = ref.read(annotationRepositoryProvider);
    final paragraphs = await repository.paragraphsForScene(scriptId, scene.id);
    final marks = await annotations.annotationsForScene(scriptId, scene.id);
    _undo.clear();
    _redo.clear();
    _emit(
      _s.copyWith(
        script: script,
        sceneIndex: index,
        paragraphs: paragraphs,
        highlights: marks.highlights,
        memos: marks.memos,
        inks: marks.inks,
        revealed: const {},
      ),
    );
  }

  void toggleReveal(String paragraphId) {
    final r = {..._s.revealed};
    r.remove(paragraphId) || r.add(paragraphId);
    _emit(_s.copyWith(revealed: r));
  }

  void clearRevealed() => _emit(_s.copyWith(revealed: const {}));

  /// The existing stored flag remembers whether lines are hidden. Hint mode is
  /// a reading-session choice; a later session starts in full hiding mode.
  Future<void> setDisplayMode(DialogueDisplay mode) async {
    await ref
        .read(scriptRepositoryProvider)
        .setToggles(scriptId, display: mode);
    final script = await _reload();
    _emit(_s.copyWith(script: script, displayMode: mode, revealed: const {}));
  }

  Future<void> toggleHideNotes() => setHideNotes(!_s.script.hideNotes);

  Future<void> setHideNotes(bool hide) async {
    await ref
        .read(scriptRepositoryProvider)
        .setToggles(scriptId, hideNotes: hide);
    final script = await _reload();
    _emit(_s.copyWith(script: script));
  }

  Future<void> setSpeaker(Set<String> ids, String? speaker) =>
      _mutate(() async {
        await ref
            .read(scriptRepositoryProvider)
            .setSpeaker(scriptId, ids, speaker);
        final script = await _reload();
        final paragraphs = await ref
            .read(scriptRepositoryProvider)
            .paragraphsForScene(scriptId, _s.scene.id);
        _emit(
          _s.copyWith(
            script: script,
            paragraphs: paragraphs,
            revealed: _s.revealed.difference(ids),
          ),
        );
      }, history: false);

  Future<void> editParagraphTexts(
    Map<String, ({String expectedText, String text})> changes,
  ) => _mutate(() async {
    final edited = await ref
        .read(scriptRepositoryProvider)
        .editParagraphTexts(scriptId, changes);
    if (edited.isEmpty) return;
    _undo.clear();
    _redo.clear();
    final script = await _reload();
    final repository = ref.read(scriptRepositoryProvider);
    final sceneId = _s.scene.id;
    final paragraphs = await repository.paragraphsForScene(scriptId, sceneId);
    final marks = await ref
        .read(annotationRepositoryProvider)
        .annotationsForScene(scriptId, sceneId);
    _emit(
      _s.copyWith(
        script: script,
        paragraphs: paragraphs,
        highlights: marks.highlights,
        memos: marks.memos,
        inks: marks.inks,
        revealed: _s.revealed.difference(edited),
      ),
    );
  }, history: false);

  /// Paragraph id → picked. Unchanged entries are skipped.
  Future<void> setPicked(
    Map<String, bool> changes, {
    required bool solo,
    required Set<String>? other,
  }) async {
    final sceneId = _s.scene.id;
    final real = {
      for (final p in _s.paragraphs)
        if (changes.containsKey(p.id) && changes[p.id] != p.picked)
          p.id: changes[p.id]!,
    };
    await ref
        .read(scriptRepositoryProvider)
        .setPicked(
          scriptId,
          real,
          mode: (sceneId: sceneId, solo: solo, other: other),
        );
    if (!ref.mounted || _s.scene.id != sceneId || real.isEmpty) return;
    _emit(
      _s.copyWith(
        paragraphs: [
          for (final p in _s.paragraphs)
            p.copyWith(picked: real[p.id] ?? p.picked),
        ],
      ),
    );
  }

  bool canMark(String paragraphId, int start, int end) {
    final p = _s.paragraphs.where((p) => p.id == paragraphId).firstOrNull;
    return p != null && start >= 0 && start < end && end <= _s.maskedFrom(p);
  }

  Future<bool> addHighlight(
    String paragraphId,
    int start,
    int end, {
    int colorIndex = 0,
    bool underline = false,
  }) => _mutate(() async {
    if (!canMark(paragraphId, start, end)) return false;
    final h = await ref
        .read(annotationRepositoryProvider)
        .addHighlight(
          scriptId: scriptId,
          paragraphId: paragraphId,
          start: start,
          end: end,
          colorIndex: colorIndex,
          underline: underline,
        );
    _emit(_s.copyWith(highlights: [..._s.highlights, h]));
    return true;
  });

  Future<void> eraseHighlightRange(String paragraphId, int start, int end) =>
      _mutate(() async {
        if (!canMark(paragraphId, start, end)) return;
        final remaining = <Highlight>[];
        var changed = false;
        for (final h in _s.highlights) {
          if (h.underline ||
              h.paragraphId != paragraphId ||
              h.end <= start ||
              h.start >= end) {
            remaining.add(h);
            continue;
          }
          changed = true;
          Highlight part(int from, int to, String id) => Highlight(
            id: id,
            scriptId: h.scriptId,
            paragraphId: paragraphId,
            start: from,
            end: to,
            colorIndex: h.colorIndex,
            createdAt: h.createdAt,
          );
          if (h.start < start) remaining.add(part(h.start, start, h.id));
          if (h.end > end) {
            final id = h.start < start ? const Uuid().v4() : h.id;
            remaining.add(part(end, h.end, id));
          }
        }
        if (changed) await replaceMarks(remaining, _s.inks);
      });

  Future<void> removeHighlight(String id) => _mutate(() async {
    if (!_s.highlights.any((h) => h.id == id)) return;
    await ref.read(annotationRepositoryProvider).deleteHighlight(id);
    _emit(
      _s.copyWith(
        highlights: [
          for (final h in _s.highlights)
            if (h.id != id) h,
        ],
      ),
    );
  });

  Future<void> addInk(InkStroke stroke) => _mutate(() async {
    await ref.read(annotationRepositoryProvider).addInk(stroke);
    _emit(_s.copyWith(inks: [..._s.inks, stroke]));
  });

  Future<void> deleteInk(String id) => _mutate(() async {
    if (!_s.inks.any((s) => s.id == id)) return;
    await ref.read(annotationRepositoryProvider).deleteInk(id);
    _emit(_s.copyWith(inks: _s.inks.where((s) => s.id != id).toList()));
  });

  Future<Memo?> addMemo(
    String paragraphId,
    int start,
    int end,
    String body,
    bool remind,
  ) async {
    if (!canMark(paragraphId, start, end)) return null;
    final text = _s.paragraphs.firstWhere((p) => p.id == paragraphId).text;
    final m = await ref
        .read(annotationRepositoryProvider)
        .addMemo(
          scriptId: scriptId,
          paragraphId: paragraphId,
          start: start,
          end: end,
          quote: text.substring(start, end),
          body: body,
          remindBeforeShoot: remind,
        );
    _emit(_s.copyWith(memos: [..._s.memos, m]));
    return m;
  }

  Future<void> updateMemo(Memo memo) async {
    await ref.read(annotationRepositoryProvider).updateMemo(memo);
    _emit(
      _s.copyWith(
        memos: [for (final item in _s.memos) item.id == memo.id ? memo : item],
      ),
    );
  }

  Future<void> deleteMemo(String id) async {
    await ref.read(trashProvider).move(TrashKind.memo, id);
    _emit(
      _s.copyWith(
        memos: [
          for (final m in _s.memos)
            if (m.id != id) m,
        ],
      ),
    );
  }
}
