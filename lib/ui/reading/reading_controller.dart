import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../data/providers.dart';
import '../../domain/annotation.dart';
import '../../domain/script.dart';
import '../../parse/script_parser.dart';

class ReadingState {
  const ReadingState({required this.script, required this.sceneIndex, this.displayMode = DialogueDisplay.visible, this.revealed = const {}, this.highlights = const [], this.memos = const []});
  final Script script;
  final int sceneIndex;
  final DialogueDisplay displayMode;

  /// Masked lines the user opened. Not stored: leaving the screen resets it.
  final Set<String> revealed;
  final List<Highlight> highlights;
  final List<Memo> memos;

  Scene get scene => script.scenes[sceneIndex];
  List<Paragraph> get paragraphs => script.paragraphsOf(scene.id);

  /// UTF-16 offset where the hidden suffix starts; length means fully visible.
  /// The speaker label and the first word remain intact in hint mode.
  int maskedFrom(Paragraph p) {
    final text = p.text;
    if (!p.picked || revealed.contains(p.id) || displayMode == DialogueDisplay.visible || readsAsDirection(text)) return text.length;
    final split = speakerMark(text)?.end ?? 0;
    if (split == text.length || displayMode == DialogueDisplay.hidden) return split;
    final firstWord = RegExp(r'\S+').firstMatch(text.substring(split));
    if (firstWord == null) return text.length;
    final end = split + firstWord.end;
    return text.substring(end).trim().isEmpty ? text.length : end;
  }

  bool isMasked(Paragraph p) => maskedFrom(p) < p.text.length;

  ReadingState copyWith({Script? script, int? sceneIndex, DialogueDisplay? displayMode, Set<String>? revealed, List<Highlight>? highlights, List<Memo>? memos}) => ReadingState(
    script: script ?? this.script,
    sceneIndex: sceneIndex ?? this.sceneIndex,
    displayMode: displayMode ?? this.displayMode,
    revealed: revealed ?? this.revealed,
    highlights: highlights ?? this.highlights,
    memos: memos ?? this.memos,
  );
}

final readingProvider = AsyncNotifierProvider.autoDispose.family<ReadingController, ReadingState, String>(ReadingController.new);

class ReadingController extends AsyncNotifier<ReadingState> {
  ReadingController(this.scriptId);
  final String scriptId;

  ReadingState get _s => state.requireValue;
  void _emit(ReadingState s) => state = AsyncData(s);

  @override
  Future<ReadingState> build() async {
    final script = await ref.read(scriptRepositoryProvider).getScript(scriptId);
    if (script == null) throw StateError('대본을 찾을 수 없어요.');
    final ann = ref.read(annotationRepositoryProvider);
    final i = script.scenes.indexWhere((s) => s.id == script.lastSceneId);
    return ReadingState(
      script: script,
      sceneIndex: i < 0 ? 0 : i,
      displayMode: script.display,
      highlights: await ann.highlightsFor(scriptId),
      memos: await ann.memosFor(scriptId),
    );
  }

  Future<Script> _reload() async => (await ref.read(scriptRepositoryProvider).getScript(scriptId))!;

  Future<void> goToScene(int index) async {
    if (index < 0 || index >= _s.script.scenes.length) return;
    await ref.read(scriptRepositoryProvider).markOpened(scriptId, _s.script.scenes[index].id);
    _emit(_s.copyWith(script: await _reload(), sceneIndex: index, revealed: const {}));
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
    await ref.read(scriptRepositoryProvider).setToggles(scriptId, display: mode);
    _emit(_s.copyWith(script: await _reload(), displayMode: mode, revealed: const {}));
  }

  Future<void> toggleHideLines() => setDisplayMode(_s.displayMode == DialogueDisplay.visible ? DialogueDisplay.hidden : DialogueDisplay.visible);

  Future<void> toggleHideNotes() async {
    await ref.read(scriptRepositoryProvider).setToggles(scriptId, hideNotes: !_s.script.hideNotes);
    _emit(_s.copyWith(script: await _reload()));
  }

  /// Paragraph id → picked. Unchanged entries are skipped.
  Future<void> setPicked(Map<String, bool> changes) async {
    final real = {
      for (final p in _s.script.paragraphs)
        if (changes.containsKey(p.id) && changes[p.id] != p.picked) p.id: changes[p.id]!,
    };
    if (real.isEmpty) return;
    await ref.read(scriptRepositoryProvider).setPicked(scriptId, real);
    _emit(_s.copyWith(script: await _reload()));
  }

  bool canMark(String paragraphId, int start, int end) {
    final p = _s.script.paragraphs.where((p) => p.id == paragraphId).firstOrNull;
    return p != null && start >= 0 && start < end && end <= _s.maskedFrom(p);
  }

  Future<bool> addHighlight(String paragraphId, int start, int end) async {
    if (!canMark(paragraphId, start, end)) return false;
    final h = await ref.read(annotationRepositoryProvider).addHighlight(scriptId: scriptId, paragraphId: paragraphId, start: start, end: end);
    _emit(_s.copyWith(highlights: [..._s.highlights, h]));
    return true;
  }

  Future<void> removeHighlight(String id) async {
    await ref.read(annotationRepositoryProvider).deleteHighlight(id);
    _emit(
      _s.copyWith(
        highlights: [
          for (final h in _s.highlights)
            if (h.id != id) h,
        ],
      ),
    );
  }

  Future<Memo?> addMemo(String paragraphId, int start, int end, String body, bool remind) async {
    if (!canMark(paragraphId, start, end)) return null;
    final text = _s.script.paragraphs.firstWhere((p) => p.id == paragraphId).text;
    final m = await ref.read(annotationRepositoryProvider).addMemo(scriptId: scriptId, paragraphId: paragraphId, start: start, end: end, quote: text.substring(start, end), body: body, remindBeforeShoot: remind);
    _emit(_s.copyWith(memos: [..._s.memos, m]));
    return m;
  }

  Future<void> updateMemo(Memo memo) async {
    await ref.read(annotationRepositoryProvider).updateMemo(memo);
    _emit(_s.copyWith(memos: await ref.read(annotationRepositoryProvider).memosFor(scriptId)));
  }

  Future<void> deleteMemo(String id) async {
    await ref.read(annotationRepositoryProvider).deleteMemo(id);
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
