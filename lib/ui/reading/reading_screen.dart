import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../app/theme.dart';
import '../../data/providers.dart';
import '../../data/queries.dart';
import '../../domain/annotation.dart';
import '../../domain/script.dart';
import '../../parse/roles.dart';
import '../../parse/script_parser.dart';
import '../common/coach_marks.dart';
import '../common/widgets.dart';
import '../script/script_screen.dart' show two;
import 'ink_canvas.dart';
import 'reader_tools.dart';
import 'rehearsal.dart';
import 'voice_download_dialog.dart';
import 'voice_pack.dart';
import 'paragraph_spans.dart';
import 'reading_controller.dart';
import 'script_text_editor.dart';
import 'sheets.dart';
import 'speaker_editor.dart';

// [spoken] is the scene's resolved speakers: wrapped dialogue can read like
// narration.
bool _canPick(Paragraph p, Map<String, String> spoken) =>
    spoken.containsKey(p.id) || (!p.isSpeakerLabel && !p.isDirection);

/// Reading a scene, with manual own-line picks and temporary focused practice.
class ReadingScreen extends ConsumerStatefulWidget {
  const ReadingScreen({
    super.key,
    required this.scriptId,
    required this.sceneIndex,
    this.focusParagraphId,
    this.pick = false,
    this.rehearsal,
  });
  final String scriptId;
  final int sceneIndex;
  final String? focusParagraphId;
  final bool pick;
  @visibleForTesting
  final Rehearsal? rehearsal;
  @override
  ConsumerState<ReadingScreen> createState() => _ReadingScreenState();
}

class _ReadingScreenState extends ConsumerState<ReadingScreen>
    with WidgetsBindingObserver {
  late final _voice = widget.rehearsal ?? Rehearsal();
  bool _voiceOpening = false;
  String? _lastTurn;
  bool _memoOpen = false;

  bool get _suspendVoiceFollow => _toolsOpen || _tool != null || _memoOpen;

  void _stopFollowingMotion() {
    if (_voice.active && _scroll.hasClients) _scroll.jumpTo(_scroll.offset);
  }

  void _followVoice() {
    final id = _voice.current;
    if (id == null || _suspendVoiceFollow) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _voice.current != id || _suspendVoiceFollow) {
        return;
      }
      final target = _keys[id]?.currentContext?.findRenderObject();
      if (target != null && _scroll.hasClients) {
        _scroll.position.ensureVisible(
          target,
          alignment: .35,
          duration: const Duration(milliseconds: 220),
        );
      }
    });
  }

  void _voiceChanged() {
    if (!mounted) return;
    setState(() {});
    final id = _voice.current;
    if (id != null && id != _lastTurn) _followVoice();
    _lastTurn = id;
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.hidden) {
      _stopVoice();
    }
  }

  int _voiceContext = 0;

  void _stopVoice({bool notify = true}) {
    _voiceContext++;
    _voice.stop(notify: notify);
  }

  bool _voiceRequestCurrent(int request) =>
      mounted &&
      request == _voiceContext &&
      ModalRoute.of(context)?.isCurrent == true;

  Future<({VoicePack pack, bool downloaded})?> _prepareVoicePack(
    int request,
  ) async {
    final pack = await VoicePack.load();
    if (!mounted || !_voiceRequestCurrent(request)) {
      return null;
    }
    if (pack == null) {
      toast(context, '이 기기는 상대역 음성을 지원하지 않아요.');
      return null;
    }
    var downloaded = false;
    if (!await downloadVoiceIfNeeded(
      context,
      pack,
      canShow: () => _voiceRequestCurrent(request),
      onDownloaded: () => downloaded = true,
    )) {
      return null;
    }
    if (!_voiceRequestCurrent(request)) return null;
    return (pack: pack, downloaded: downloaded);
  }

  Future<void> _startVoice(
    VoicePack pack,
    ReadingState s,
    List<Turn> turns,
    VoiceOptions options,
    int request,
  ) async {
    try {
      await _voice.start(pack, s.script, turns, preparedOptions: options);
    } catch (_) {
      if (mounted && request == _voiceContext) {
        _stopVoice();
        toast(context, '상대역 음성을 불러오지 못했어요.');
      }
    }
  }

  Future<void> _toggleVoice(ReadingState s, {bool settings = false}) async {
    if (_voiceOpening || _changingScene) return;
    if (_voice.active && !settings) {
      _stopVoice();
      return;
    }
    final voiceContext = _voiceContext;
    final mode = await ref
        .read(scriptRepositoryProvider)
        .scenePicks(s.scene.id);
    if (!mounted || _changingScene || voiceContext != _voiceContext) return;
    if (mode.solo) {
      toast(context, '독백에서는 상대역 음성이 꺼져요.');
      return;
    }
    final turns = rehearsalTurns(s.paragraphs, _range);
    if (!turns.any((t) => t.mine)) {
      toast(context, '내 대사를 먼저 골라 주세요.');
      _beginPick();
      return;
    }
    if (turns.every((t) => t.mine)) {
      toast(context, '상대역 대사가 없어요.');
      return;
    }

    final request = _voiceContext;
    final wasActive = _voice.active;
    final wasPaused = _voice.paused;
    setState(() => _voiceOpening = true);
    try {
      if (wasActive) {
        await _voice.pauseForSettings();
        if (!_voiceRequestCurrent(request) || !_voice.active) return;
      }
      final prepared = await _prepareVoicePack(request);
      if (prepared == null || !_voiceRequestCurrent(request)) return;
      final showSettings = settings || prepared.downloaded;
      final fullScript = await ref.read(scriptProvider(widget.scriptId).future);
      if (fullScript == null || !_voiceRequestCurrent(request)) return;
      final options = await VoiceOptions.load(
        prepared.pack,
        widget.scriptId,
        fullScript.paragraphs,
        persistAssignments: !showSettings,
      );
      if (!mounted || !_voiceRequestCurrent(request)) {
        return;
      }
      if (showSettings) {
        final hidden = s.displayMode == DialogueDisplay.hidden;
        final result = await voiceSheet(
          context,
          options,
          turns,
          hidden,
          editing: wasActive,
        );
        if (result == null || !_voiceRequestCurrent(request)) return;
        await options.save(widget.scriptId);
        if (!_voiceRequestCurrent(request)) return;
        if (result != hidden) {
          await _ctrl.setDisplayMode(
            result ? DialogueDisplay.hidden : DialogueDisplay.visible,
          );
          if (!_voiceRequestCurrent(request)) return;
        }
        if (wasActive) {
          if (_voice.active) _voice.options = options;
          return;
        }
      }
      if (!_voiceRequestCurrent(request)) return;
      unawaited(_startVoice(prepared.pack, s, turns, options, request));
    } catch (_) {
      if (mounted && _voiceRequestCurrent(request)) {
        toast(context, '상대역 음성을 불러오지 못했어요.');
      }
    } finally {
      if (wasActive &&
          !wasPaused &&
          mounted &&
          request == _voiceContext &&
          _voice.active &&
          _voice.paused) {
        if (ModalRoute.of(context)?.isCurrent == true) {
          _voice.resume();
        } else {
          _stopVoice();
        }
      }
      if (mounted) {
        setState(() => _voiceOpening = false);
      } else {
        _voiceOpening = false;
      }
    }
  }

  bool _opened = false;
  bool _toolsOpen = false;
  bool _hideInk = false;
  ReaderTool? _tool;
  ReaderTool _lastTool = ReaderTool.highlight;
  static const _toolKey = 'reader.lastTool';
  bool _toolChosen = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _voice.addListener(_voiceChanged);
    _restoreTool();
  }

  Future<void> _restoreTool() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final name = prefs.getString(_toolKey);
      final saved = ReaderTool.values.where((t) => t.name == name).firstOrNull;
      if (mounted && !_toolChosen && saved != null) {
        setState(() => _lastTool = saved);
      }
    } catch (_) {
      // Preferences are optional. Reading must still work without storage.
    }
  }

  int _color = 0;
  int _penColor = 0;
  double _penWidth = 2.1;
  double _fontSize = 16.5;
  double _lineSpacing = 1.85;
  final _transform = TransformationController();
  bool _picking = false;
  // Keep the viewport when selection adds a header and a drag detector.
  final _viewportKey = GlobalKey();
  final _scroll = ScrollController();
  final _touchCount = ValueNotifier<int>(0);
  final _touchPointers = <int>{};
  bool _choosingRange = false;
  bool _awaitingSecond = false;
  (int, int)? _range;
  (int, int)? _draftRange;
  final _focusKey = GlobalKey();
  final _coach = CoachTargets();
  final _keys = <String, GlobalKey>{};

  /// Range being dragged in pick mode, shown before it is saved.
  Map<String, bool> _preview = const {};
  Map<String, bool> _draftPicks = {};
  final Map<bool, Map<String, bool>> _modePicks = {};
  bool _solo = false;
  bool _draftReady = false;
  bool _savingPicks = false;
  int _pickGeneration = 0;
  int? _dragFrom;
  bool _dragValue = true;

  ReadingController get _ctrl =>
      ref.read(readingProvider(widget.scriptId).notifier);

  Future<void> _open() async {
    _opened = true;
    try {
      await _ctrl.goToScene(
        widget.sceneIndex,
      ); // also remembers it as the last scene
      if (!mounted) return;
      refreshData(ref);
      if (widget.pick) _beginPick();
      WidgetsBinding.instance.addPostFrameCallback((_) {
        final c = _focusKey.currentContext;
        if (c != null && c.mounted) Scrollable.ensureVisible(c, alignment: 0.3);
      });
    } catch (_) {
      if (mounted) toast(context, '씬을 열지 못했어요.');
    } finally {
      if (mounted) setState(() => _changingScene = false);
    }
  }

  bool _changingScene = true;

  Future<void> _go(int index) async {
    if (_changingScene) return;
    _stopVoice();
    setState(() {
      _changingScene = true;
      _range = null;
      _draftRange = null;
      _choosingRange = false;
    });
    try {
      await _ctrl.goToScene(index);
      if (!mounted) return;
      refreshData(ref);
      _transform.value = Matrix4.identity();
      _scrollToTop();
    } catch (_) {
      if (mounted) toast(context, '씬을 열지 못했어요.');
    } finally {
      if (mounted) setState(() => _changingScene = false);
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _voice.dispose();
    _scroll.dispose();
    _touchCount.dispose();
    _transform.dispose();
    super.dispose();
  }

  void _scrollToTop() => WidgetsBinding.instance.addPostFrameCallback((_) {
    if (mounted && _scroll.hasClients) _scroll.jumpTo(0);
  });

  void _editRange() {
    _stopVoice();
    _transform.value = Matrix4.identity();
    setState(() {
      _tool = null;
      _toolsOpen = false;
      _choosingRange = true;
      _draftRange = _range;
      _awaitingSecond = false;
    });
  }

  void _cancelRange() => setState(() {
    _choosingRange = false;
    _draftRange = null;
  });

  void _selectRange(int index) => setState(() {
    final draft = _draftRange;
    if (draft == null) {
      _draftRange = (index, index);
      _awaitingSecond = true;
      return;
    }
    var (first, last) = draft;
    if (_awaitingSecond) {
      last = index;
      _awaitingSecond = false;
    } else if ((index - first).abs() < (index - last).abs()) {
      first = index;
    } else {
      last = index;
    }
    _draftRange = first <= last ? (first, last) : (last, first);
  });

  void _applyRange() {
    if (_draftRange == null) return;
    _stopVoice();
    _ctrl.clearRevealed();
    setState(() {
      _range = _draftRange;
      _choosingRange = false;
    });
    _scrollToTop();
  }

  void _clearRange() {
    _stopVoice();
    _ctrl.clearRevealed();
    setState(() => _range = null);
    _scrollToTop();
  }

  Future<void> _pick(Map<String, bool> changes) async {
    if (!_picking || !_draftReady || _savingPicks) return;
    setState(() => _draftPicks.addAll(changes));
  }

  bool _picked(Paragraph p) =>
      _preview[p.id] ?? (_picking ? _draftPicks[p.id] : null) ?? p.picked;

  (Script, String)? _spokenKey;
  Map<String, String> _spoken = const {};
  Map<String, String> _speakers(ReadingState s) {
    final key = (s.script, s.scene.id);
    if (key != _spokenKey) {
      _spokenKey = key;
      _spoken = resolvedSpeakers(s.paragraphs);
    }
    return _spoken;
  }

  int? _indexAt(List<Paragraph> paras, Offset global) {
    final spoken = resolvedSpeakers(paras);
    for (var k = 0; k < paras.length; k++) {
      if (!_canPick(paras[k], spoken)) continue;
      final box =
          _keys[paras[k].id]?.currentContext?.findRenderObject() as RenderBox?;
      if (box == null || !box.hasSize) continue;
      final local = box.globalToLocal(global);
      if ((Offset.zero & box.size).contains(local)) return k;
    }
    return null;
  }

  void _dragTo(List<Paragraph> paras, Offset global) {
    final from = _dragFrom;
    final to = _indexAt(paras, global);
    if (from == null || to == null) return;
    final (a, b) = from <= to ? (from, to) : (to, from);
    final spoken = resolvedSpeakers(paras);
    setState(
      () => _preview = {
        for (var k = a; k <= b; k++)
          if (_canPick(paras[k], spoken)) paras[k].id: _dragValue,
      },
    );
  }

  Future<void> _dragEnd() async {
    final changes = _preview;
    _dragFrom = null;
    await _pick(changes);
    if (mounted) setState(() => _preview = const {});
  }

  Future<void> _highlight(Paragraph p, TextSelection sel) async {
    if (_tool == ReaderTool.highlight && sel.baseOffset > sel.extentOffset) {
      if (!_hideInk) await _ctrl.eraseHighlightRange(p.id, sel.start, sel.end);
      return;
    }
    await _ctrl.addHighlight(
      p.id,
      sel.start,
      sel.end,
      colorIndex: _color,
      underline: _tool == ReaderTool.underline,
    );
  }

  Future<void> _newMemo(Paragraph p, TextSelection sel) async {
    if (!_ctrl.canMark(p.id, sel.start, sel.end))
      return toast(context, '대사 가리기를 먼저 해제해 주세요.');
    final r = await _duringMemo(
      () => showMemoSheet(context, quote: p.text.substring(sel.start, sel.end)),
    );
    if (r case MemoSaved(:final input)) {
      await _ctrl.addMemo(p.id, sel.start, sel.end, input.body, input.remind);
      if (ref.read(readingProvider(widget.scriptId)).value?.script.hideNotes ==
          true) {
        await _ctrl.toggleHideNotes();
      }
      refreshData(ref);
    }
  }

  Future<void> _openMemo(Memo m) async {
    final r = await _duringMemo(
      () => showMemoSheet(
        context,
        quote: m.quote,
        body: m.body,
        remind: m.remindBeforeShoot,
        existing: true,
      ),
    );
    switch (r) {
      case MemoSaved(:final input):
        await _ctrl.updateMemo(
          m.copyWith(
            body: input.body,
            remindBeforeShoot: input.remind,
            updatedAt: DateTime.now(),
          ),
        );
      case MemoDeleted():
        try {
          await _ctrl.deleteMemo(m.id);
          if (mounted) toast(context, '휴지통으로 옮겼어요.');
        } catch (_) {
          if (mounted) toast(context, '메모를 휴지통으로 옮기지 못했어요.');
          return;
        }
      case null:
        return;
    }
    refreshData(ref);
  }

  Future<T> _duringMemo<T>(Future<T> Function() show) async {
    _stopFollowingMotion();
    setState(() => _memoOpen = true);
    try {
      return await show();
    } finally {
      if (mounted) {
        setState(() => _memoOpen = false);
        _followVoice();
      }
    }
  }

  Future<void> _save(Future<void> Function() action) async {
    try {
      await action();
    } catch (_) {
      if (mounted) toast(context, '수정한 내용을 저장하지 못했어요.');
    }
  }

  void _beginPick() {
    final state = ref.read(readingProvider(widget.scriptId)).value;
    if (state == null) return;
    final generation = ++_pickGeneration;
    _draftReady = false;
    _draftPicks = {for (final p in state.paragraphs) p.id: p.picked};
    _modePicks.clear();
    ref
        .read(scriptRepositoryProvider)
        .scenePicks(state.scene.id)
        .then((mode) {
          if (!mounted ||
              !_picking ||
              _draftReady ||
              generation != _pickGeneration ||
              ref.read(readingProvider(widget.scriptId)).value?.scene.id !=
                  state.scene.id)
            return;
          setState(() {
            _solo = mode.solo;
            _modePicks[_solo] = Map.of(_draftPicks);
            final ids = mode.other;
            if (ids != null) {
              _modePicks[!_solo] = {
                for (final p in state.paragraphs) p.id: ids.contains(p.id),
              };
            }
            _draftReady = true;
          });
        })
        .catchError((Object error) {
          if (!mounted || generation != _pickGeneration) return;
          setState(() => _picking = false);
          toast(context, '내 대사를 불러오지 못했어요.');
        });
    _stopVoice();
    setState(() {
      _solo = false;
      _picking = true;
      _range = null;
      _tool = null;
      _toolsOpen = false;
      _transform.value = Matrix4.identity();
    });
  }

  void _switchMode(
    bool solo,
    List<Paragraph> paras,
    Map<String, String> spoken,
  ) {
    if (solo == _solo || !_draftReady || _savingPicks) return;
    setState(() {
      _modePicks[_solo] = Map.of(_draftPicks);
      _solo = solo;
      _draftPicks = Map.of(
        _modePicks[solo] ??
            {for (final p in paras) p.id: solo && _canPick(p, spoken)},
      );
    });
  }

  Future<void> _finishPick(ReadingState s) async {
    if (!_draftReady || _savingPicks) return;
    setState(() => _savingPicks = true);
    try {
      final other = _modePicks[!_solo];
      await _ctrl.setPicked(
        _draftPicks,
        solo: _solo,
        other: other == null
            ? null
            : {
                for (final entry in other.entries)
                  if (entry.value) entry.key,
              },
      );
      if (!mounted) return;
      refreshData(ref);
      setState(() => _picking = false);
    } finally {
      if (mounted) setState(() => _savingPicks = false);
    }
  }

  Future<void> _chooseTool(ReaderTool tool) async {
    if (_tool != tool) _stopFollowingMotion();
    setState(() {
      _toolChosen = true;
      _lastTool = tool;
      _tool = _tool == tool ? null : tool;
      if (_tool != null) _hideInk = false;
    });
    if (!_suspendVoiceFollow) _followVoice();
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_toolKey, _lastTool.name);
    } catch (_) {
      // Keep the choice for this session.
    }
  }

  Future<void> _practice(ReadingState s) async {
    _stopVoice();
    final spoken = _speakers(s);
    final count = s.paragraphs
        .where((p) => p.picked && _canPick(p, spoken))
        .length;
    if (count == 0) return _beginPick();
    await showCueSheet<void>(
      context,
      (c) => Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SheetTitle('내 대사 $count줄'),
          SheetOption(
            '대사 다시 고르기',
            icon: 'edit',
            onTap: () {
              Navigator.pop(c);
              _beginPick();
            },
          ),
          Padding(
            padding: const EdgeInsets.only(top: 18, bottom: 8),
            child: Text('대사 표시', style: cue(14, color: CueColors.muted)),
          ),
          for (final mode in [
            DialogueDisplay.visible,
            DialogueDisplay.hint,
            DialogueDisplay.hidden,
          ])
            SheetOption(
              _displayLabel(mode),
              trailing: s.displayMode == mode
                  ? const CueIcon('check', size: 18)
                  : null,
              onTap: () {
                Navigator.pop(c);
                _save(() => _ctrl.setDisplayMode(mode));
              },
            ),
          SheetOption(
            _range == null ? '구간 연습' : '구간 해제',
            icon: 'restart',
            last: true,
            onTap: () {
              Navigator.pop(c);
              if (_range == null) {
                _editRange();
              } else {
                _clearRange();
              }
            },
          ),
        ],
      ),
    );
  }

  Future<void> _settings(ReadingState s) => showCueSheet<void>(
    context,
    (c) => Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SheetTitle('리딩 메뉴'),
        // Lines only between the groups: view, edit, practice, elsewhere.
        // Switches, so the sheet stays open to turn off both.
        _SheetSwitch(
          '메모 표시',
          icon: 'comment',
          value: !s.script.hideNotes,
          last: true,
          onChanged: (on) async {
            try {
              await _ctrl.setHideNotes(!on);
              return true;
            } catch (_) {
              if (mounted) toast(context, '수정한 내용을 저장하지 못했어요.');
              return false;
            }
          },
        ),
        _SheetSwitch(
          '필기 표시',
          icon: 'highlight',
          value: !_hideInk,
          onChanged: (on) async {
            setState(() => _hideInk = !on);
            return true;
          },
        ),
        SheetOption(
          '배역 수정',
          icon: 'edit',
          last: true,
          onTap: () {
            Navigator.pop(c);
            _stopVoice();
            Navigator.of(context).push(
              MaterialPageRoute<void>(
                builder: (_) => SpeakerEditor(scriptId: widget.scriptId),
              ),
            );
          },
        ),
        SheetOption(
          '대본 수정',
          icon: 'edit',
          onTap: () {
            Navigator.pop(c);
            _stopVoice();
            Navigator.of(context).push(
              MaterialPageRoute<void>(
                builder: (_) => ScriptTextEditor(scriptId: widget.scriptId),
              ),
            );
          },
        ),
        SheetOption(
          '음성 설정',
          icon: 'microphone',
          last: true,
          onTap: () {
            Navigator.pop(c);
            _save(() => _toggleVoice(s, settings: true));
          },
        ),
        SheetOption(
          _range == null ? '구간 연습' : '구간 해제',
          icon: 'restart',
          onTap: () {
            Navigator.pop(c);
            if (_range == null) {
              _editRange();
            } else {
              _clearRange();
            }
          },
        ),
        SheetOption(
          '테이크 목록',
          icon: 'play',
          last: true,
          onTap: () {
            Navigator.pop(c);
            _stopVoice();
            context.push('/script/${widget.scriptId}/takes/${s.sceneIndex}');
          },
        ),
        SheetOption(
          '대본 정보',
          icon: 'book',
          last: true,
          onTap: () {
            Navigator.pop(c);
            _stopVoice();
            context.push('/script/${widget.scriptId}');
          },
        ),
      ],
    ),
  );

  static String _displayLabel(DialogueDisplay mode) => switch (mode) {
    DialogueDisplay.visible => '전체 보기',
    DialogueDisplay.hint => '첫 어절만 보기',
    DialogueDisplay.hidden => '모두 가리기',
  };

  Future<void> _tap(ReadingState s, Paragraph p, int offset) async {
    if (_tool == ReaderTool.pen) return;
    if (_tool == ReaderTool.eraser) {
      if (_hideInk) return;
      final h = s.highlights
          .where(
            (h) => h.paragraphId == p.id && h.start <= offset && offset < h.end,
          )
          .lastOrNull;
      if (h != null) await _ctrl.removeHighlight(h.id);
      return;
    }
    if (_tool == ReaderTool.highlight || _tool == ReaderTool.underline) {
      if (!_ctrl.canMark(p.id, 0, p.text.length)) return;
      final underline = _tool == ReaderTool.underline;
      // Whole-line toggling leaves individually selected ranges intact.
      final whole = s.highlights
          .where(
            (h) =>
                h.paragraphId == p.id &&
                h.start == 0 &&
                h.end == p.text.length &&
                h.underline == underline &&
                (underline || h.colorIndex == _color),
          )
          .lastOrNull;
      if (whole != null) {
        await _ctrl.removeHighlight(whole.id);
      } else {
        await _ctrl.addHighlight(
          p.id,
          0,
          p.text.length,
          colorIndex: _color,
          underline: underline,
        );
      }
      return;
    }
    if (_tool == ReaderTool.memo) {
      return _newMemo(
        p,
        TextSelection(baseOffset: 0, extentOffset: p.text.length),
      );
    }
    if (!s.script.hideNotes) {
      final m = s.memos
          .where(
            (m) => m.paragraphId == p.id && m.start <= offset && offset < m.end,
          )
          .firstOrNull;
      if (m != null) return _openMemo(m);
    }
    if (s.revealed.contains(p.id)) _ctrl.toggleReveal(p.id);
  }

  Widget _paragraph(
    Paragraph p,
    int index,
    ReadingState s,
    double canvasWidth,
  ) {
    final selected =
        _choosingRange &&
        _draftRange != null &&
        index >= _draftRange!.$1 &&
        index <= _draftRange!.$2;
    final memos =
        s.script.hideNotes || s.isMasked(p) || _picking || _choosingRange
        ? const <Memo>[]
        : s.memos.where((m) => m.paragraphId == p.id).toList();
    final markedState = _hideInk ? s.copyWith(highlights: const []) : s;
    Widget child = _Para(
      key: _keys.putIfAbsent(p.id, GlobalKey.new),
      paragraph: p,
      state: markedState,
      spoken: _canPick(p, _speakers(s)) || p.isSpeakerLabel,
      label: p.isSpeakerLabel && !_speakers(s).containsKey(p.id),
      split: p.isSpeakerLabel && _speakers(s).containsKey(p.id)
          ? 0
          : p.spokenFrom(_speakers(s)[p.id]),
      picked: _picked(p),
      picking: _picking,
      solo: _solo,
      choosingRange: _choosingRange,
      rangeSelected: selected,
      tool: !_picking && !_choosingRange ? _tool : null,
      fontSize: _fontSize,
      lineSpacing: _lineSpacing,
      onRangePick: () => _selectRange(index),
      onPick: () => _save(() => _pick({p.id: !_picked(p)})),
      onReveal: () => _ctrl.toggleReveal(p.id),
      onTap: (offset) => _save(() => _tap(s, p, offset)),
      onHighlight: (sel) => _save(() => _highlight(p, sel)),
      onMemo: (sel) => _save(() => _newMemo(p, sel)),
    );
    child = InkCanvas(
      scriptId: widget.scriptId,
      paragraphId: p.id,
      strokes: _hideInk
          ? const []
          : s.inks.where((ink) => ink.paragraphId == p.id).toList(),
      canvasWidth: canvasWidth,
      touchCount: _touchCount,
      enabled:
          !_picking &&
          !_choosingRange &&
          (_tool == ReaderTool.pen || _tool == ReaderTool.eraser),
      erasing: _tool == ReaderTool.eraser,
      color: readerPenColors[_penColor],
      strokeWidth: _penWidth,
      fontSize: _fontSize,
      lineSpacing: _lineSpacing,
      onAdd: (ink) => _save(() => _ctrl.addInk(ink)),
      onErase: (ink) => _save(() => _ctrl.deleteInk(ink.id)),
      child: child,
    );
    if (p.speakerOverride case final String role) {
      child = Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Text(
              role.isEmpty ? '지문' : '배역  $role',
              style: cue(
                12,
                color: CueColors.deepGreen,
                weight: FontWeight.w600,
              ),
            ),
          ),
          child,
        ],
      );
    }
    child = ColoredBox(
      color: _voice.current == p.id ? CueColors.green : Colors.transparent,
      child: child,
    );
    return KeyedSubtree(
      key: p.id == widget.focusParagraphId ? _focusKey : ValueKey(p.id),
      child: Stack(
        fit: StackFit.passthrough,
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 22),
            child: CustomPaint(
              painter: selected
                  ? _RangeBracket(
                      first: index == _draftRange!.$1,
                      last: index == _draftRange!.$2,
                    )
                  : null,
              child: child,
            ),
          ),
          if (memos.isNotEmpty)
            Positioned(
              right: 0,
              top: 2,
              width: 48,
              height: 48,
              child: _memoButton(memos),
            ),
        ],
      ),
    );
  }

  Widget _memoButton(List<Memo> memos) {
    void open(Memo memo) => _save(() => _openMemo(memo));
    final marked = memos.any((m) => m.remindBeforeShoot);
    final icon = Padding(
      padding: EdgeInsets.only(left: 6, right: 6),
      child: Center(
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: marked ? CueColors.blue : Colors.transparent,
            shape: BoxShape.circle,
          ),
          child: Padding(
            padding: EdgeInsets.all(4),
            child: CueIcon('comment', size: 18),
          ),
        ),
      ),
    );
    if (memos.length == 1) {
      return Tooltip(
        message: '메모 보기',
        child: InkWell(onTap: () => open(memos.single), child: icon),
      );
    }
    return PopupMenuButton<Memo>(
      tooltip: '메모 ${memos.length}개 보기',
      padding: EdgeInsets.zero,
      onSelected: open,
      itemBuilder: (_) => [
        for (final memo in memos)
          PopupMenuItem(
            value: memo,
            child: Row(
              children: [
                Container(
                  padding: const EdgeInsets.all(2),
                  decoration: BoxDecoration(
                    color: memo.remindBeforeShoot
                        ? CueColors.blue
                        : Colors.transparent,
                    shape: BoxShape.circle,
                  ),
                  child: const CueIcon('comment', size: 16),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    memo.body.isEmpty ? memo.quote : memo.body,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: cue(14),
                  ),
                ),
              ],
            ),
          ),
      ],
      child: icon,
    );
  }

  Widget _tools(bool tablet) => ReaderTools(
    coach: _coach,
    tool: _tool,
    colorIndex: _color,
    penColorIndex: _penColor,
    penWidth: _penWidth,
    tablet: tablet,
    onTool: _chooseTool,
    onColor: (color) => setState(() => _color = color),
    onPenColor: (color) => setState(() => _penColor = color),
    onPenWidth: (width) => setState(() => _penWidth = width),
    onUndo: _ctrl.canUndo ? () => _save(_ctrl.undo) : null,
    onRedo: _ctrl.canRedo ? () => _save(_ctrl.redo) : null,
  );

  @override
  Widget build(BuildContext context) {
    final async = ref.watch(readingProvider(widget.scriptId));
    final s = async.value;
    if (s == null) {
      return Scaffold(
        appBar: const CueBar(title: '리딩'),
        body: Center(
          child: async.hasError
              ? Text('대본을 찾을 수 없어요.', style: cue(14, color: CueColors.muted))
              : const SizedBox.shrink(),
        ),
      );
    }
    if (!_opened) _open();
    final tablet = MediaQuery.sizeOf(context).width >= 700;
    final i = s.sceneIndex;
    final paras = s.paragraphs;
    final spoken = _speakers(s);
    final pickable = paras.where((p) => _canPick(p, spoken)).toList();
    final count = pickable.where(_picked).length;
    final allPicked = pickable.isNotEmpty && pickable.every(_picked);
    final texts = [for (final p in paras) p.text];
    final groups = <(String, List<Paragraph>)>[];
    if (_picking && !_solo) {
      final roles = Map.of(spoken);
      // Keep the existing plain-space heuristic for unassigned lines.
      for (final name in speakerNames(texts)) {
        for (final k in linesOf(texts, name)) {
          final p = paras[k];
          if (_canPick(p, spoken)) roles.putIfAbsent(p.id, () => name);
        }
      }
      final byName = <String, List<Paragraph>>{};
      for (final p in paras) {
        final name = roles[p.id];
        if (name != null) (byName[name] ??= []).add(p);
      }
      for (final e in byName.entries) {
        if (e.value.isNotEmpty) groups.add((e.key, e.value));
      }
      groups.sort((a, b) => b.$2.length.compareTo(a.$2.length));
    }
    void toScenes() => context.canPop()
        ? context.pop()
        : context.go('/script/${widget.scriptId}');
    void stopPicking() {
      if (_savingPicks) return;
      _pickGeneration++;
      _preview = const {};
      _dragFrom = null;
      setState(() => _picking = false);
    }

    // Text marks stay attached to UTF-16 ranges. Only freehand ink needs a
    // canonical page: ink in a different scene must not freeze this one.
    final paragraphIds = paras.map((p) => p.id).toSet();
    final savedLayout = s.inks
        .where((ink) => paragraphIds.contains(ink.paragraphId))
        .firstOrNull;
    // Selecting the pen alone must not change wrapping, scaling or scroll position.
    _fontSize = savedLayout?.fontSize ?? (tablet ? 20 : 16.5);
    _lineSpacing = savedLayout?.lineSpacing ?? 1.85;
    final list = LayoutBuilder(
      builder: (context, constraints) {
        final viewport = constraints.maxWidth.clamp(0, 1000).toDouble();
        final outerWidth = savedLayout == null
            ? viewport
            : savedLayout.canvasWidth + 44;
        final displayWidth = savedLayout == null
            ? viewport
            : viewport *
                  MediaQuery.textScalerOf(context).scale(_fontSize) /
                  _fontSize;
        Widget document = SizedBox(
          width: outerWidth,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(0, 18, 0, 24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (var n = 0; n < paras.length; n++)
                  if (_picking ||
                      _choosingRange ||
                      _range == null ||
                      (n >= _range!.$1 && n <= _range!.$2))
                    _paragraph(paras[n], n, s, outerWidth - 44),
              ],
            ),
          ),
        );
        if (savedLayout != null) {
          document = MediaQuery.withNoTextScaling(child: document);
        }
        Widget scroll = SingleChildScrollView(
          key: _viewportKey,
          controller: _scroll,
          physics:
              !_picking &&
                  !_choosingRange &&
                  (_tool == ReaderTool.pen || _tool == ReaderTool.eraser)
              ? const NeverScrollableScrollPhysics()
              : null,
          child: Align(
            alignment: Alignment.topCenter,
            child: SizedBox(
              width: displayWidth,
              child: FittedBox(
                fit: BoxFit.fitWidth,
                alignment: Alignment.topCenter,
                child: document,
              ),
            ),
          ),
        );
        if (savedLayout != null) {
          // A larger page can extend past the viewport; let the reader reach
          // the right edge without reflowing text underneath existing ink.
          scroll = SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            physics:
                !_picking &&
                    !_choosingRange &&
                    (_tool == ReaderTool.pen || _tool == ReaderTool.eraser)
                ? const NeverScrollableScrollPhysics()
                : null,
            child: SizedBox(
              width: displayWidth
                  .clamp(constraints.maxWidth, double.infinity)
                  .toDouble(),
              height: constraints.maxHeight,
              child: scroll,
            ),
          );
        }
        if (_picking) {
          scroll = GestureDetector(
            onLongPressStart: (d) {
              final k = _indexAt(paras, d.globalPosition);
              if (k == null) return;
              _dragFrom = k;
              _dragValue = !_picked(paras[k]);
              _dragTo(paras, d.globalPosition);
            },
            onLongPressMoveUpdate: (d) => _dragTo(paras, d.globalPosition),
            onLongPressEnd: (_) => _save(_dragEnd),
            onLongPressCancel: () => setState(() {
              _dragFrom = null;
              _preview = const {};
            }),
            child: scroll,
          );
        }
        if (savedLayout != null && !_picking && !_choosingRange) {
          final writing = _tool == ReaderTool.pen || _tool == ReaderTool.eraser;
          scroll = InteractiveViewer(
            transformationController: _transform,
            minScale: 1,
            maxScale: 3,
            panEnabled: !writing,
            scaleEnabled: !writing,
            child: scroll,
          );
        }
        if (!_picking &&
            !_choosingRange &&
            (_tool == ReaderTool.pen || _tool == ReaderTool.eraser)) {
          scroll = Listener(
            onPointerDown: (event) {
              if (event.kind == PointerDeviceKind.touch) {
                _touchPointers.add(event.pointer);
                _touchCount.value = _touchPointers.length;
              }
            },
            onPointerMove: (event) {
              if (_touchPointers.length < 2 ||
                  !_touchPointers.contains(event.pointer) ||
                  !_scroll.hasClients)
                return;
              final position = _scroll.position;
              _scroll.jumpTo(
                (position.pixels - event.delta.dy / 2).clamp(
                  position.minScrollExtent,
                  position.maxScrollExtent,
                ),
              );
            },
            onPointerUp: (event) {
              _touchPointers.remove(event.pointer);
              _touchCount.value = _touchPointers.length;
            },
            onPointerCancel: (event) {
              _touchPointers.remove(event.pointer);
              _touchCount.value = _touchPointers.length;
            },
            child: scroll,
          );
        }
        return scroll;
      },
    );

    final busy =
        _picking ||
        _choosingRange ||
        _changingScene ||
        _voice.active ||
        _voiceOpening ||
        _memoOpen;
    return CoachMarks(
      targets: _coach,
      picked: count,
      guide: busy
          ? null
          : _tool == ReaderTool.pen && (_toolsOpen || tablet)
          ? CoachGuide.ink
          : _toolsOpen || (tablet && _tool != null)
          ? CoachGuide.tools
          : CoachGuide.reading,
      onBack: !_picking && !_choosingRange && !_toolsOpen
          ? null
          : () {
              if (_choosingRange) {
                _cancelRange();
              } else if (_picking) {
                stopPicking();
              } else {
                setState(() {
                  _toolsOpen = false;
                  _tool = null;
                });
                _followVoice();
              }
            },
      child: Scaffold(
        appBar: _choosingRange
            ? CueBar(
                title: '연습 구간 고르기',
                height: 64,
                onBack: _cancelRange,
                actions: [
                  BarTextButton(
                    '완료',
                    onPressed: _draftRange == null ? null : _applyRange,
                  ),
                ],
              )
            : _picking
            ? CueBar(
                title: '내 대사 선택',
                height: 64,
                onBack: stopPicking,
                actions: [
                  BarTextButton(
                    allPicked ? '전체 해제' : '전체 선택',
                    onPressed: pickable.isEmpty
                        ? null
                        : () => _save(
                            () => _pick({
                              for (final p in pickable) p.id: !allPicked,
                            }),
                          ),
                  ),
                ],
              )
            : CueBar(
                title: '씬 ${two(i + 1)} ${s.scene.name}',
                height: 64,
                onBack: toScenes,
                actions: [
                  Tooltip(
                    key: _coach[CoachPoint.mic],
                    message: _voice.active ? '음성 끄기' : '음성 켜기',
                    child: Material(
                      color: Colors.transparent,
                      shape: const CircleBorder(),
                      child: InkWell(
                        onTap: () => _save(() => _toggleVoice(s)),
                        onLongPress: () =>
                            _save(() => _toggleVoice(s, settings: true)),
                        customBorder: const CircleBorder(),
                        child: SizedBox.square(
                          dimension: 48,
                          child: Center(
                            child: CueIcon(
                              _voice.active ? 'microphoneOn' : 'microphoneOff',
                              size: 23,
                              color: CueColors.ink,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                  CueIconButton(
                    _lastTool.icon,
                    key: _coach[CoachPoint.tools],
                    tooltip: _toolsOpen ? '필기 도구 닫기' : '필기 도구',
                    semanticLabel: '필기 도구, ${_lastTool.label}',
                    filled: _tool == ReaderTool.highlight,
                    color: _tool == ReaderTool.highlight
                        ? readerHighlightColors[_color]
                        : CueColors.ink,
                    background: _toolsOpen ? CueColors.green : null,
                    onPressed: () {
                      if (!_toolsOpen) _stopFollowingMotion();
                      setState(() {
                        _toolsOpen = !_toolsOpen;
                        _toolChosen = true;
                        _tool = _toolsOpen ? _lastTool : null;
                        if (_toolsOpen) _hideInk = false;
                      });
                      if (!_suspendVoiceFollow) _followVoice();
                    },
                  ),
                  CueIconButton(
                    'more',
                    tooltip: '리딩 메뉴',
                    onPressed: () => _settings(s),
                  ),
                ],
              ),
        body: Column(
          children: [
            if (_picking)
              Padding(
                padding: const EdgeInsets.fromLTRB(22, 8, 22, 12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: InkWell(
                            onTap: _savingPicks
                                ? null
                                : () async {
                                    final index = await showCueSheet<int>(
                                      context,
                                      (c) => Column(
                                        mainAxisSize: MainAxisSize.min,
                                        crossAxisAlignment:
                                            CrossAxisAlignment.stretch,
                                        children: [
                                          const SheetTitle('씬 선택'),
                                          Flexible(
                                            child: ListView.builder(
                                              shrinkWrap: true,
                                              itemCount: s.script.scenes.length,
                                              itemBuilder: (_, n) => SheetOption(
                                                '씬 ${two(n + 1)}  ${s.script.scenes[n].name}',
                                                onTap: () =>
                                                    Navigator.pop(c, n),
                                              ),
                                            ),
                                          ),
                                        ],
                                      ),
                                    );
                                    if (!mounted ||
                                        !context.mounted ||
                                        index == null ||
                                        index == i)
                                      return;
                                    final leave = await showDialog<bool>(
                                      context: context,
                                      builder: (c) => AlertDialog(
                                        title: const Text('선택을 취소하고 이동할까요?'),
                                        actions: [
                                          TextButton(
                                            onPressed: () =>
                                                Navigator.pop(c, false),
                                            child: const Text('계속 선택'),
                                          ),
                                          TextButton(
                                            onPressed: () =>
                                                Navigator.pop(c, true),
                                            child: const Text('이동'),
                                          ),
                                        ],
                                      ),
                                    );
                                    if (!mounted || leave != true) return;
                                    _pickGeneration++;
                                    setState(() => _picking = false);
                                    await _go(index);
                                    if (mounted) _beginPick();
                                  },
                            child: Padding(
                              padding: const EdgeInsets.symmetric(vertical: 10),
                              child: Row(
                                children: [
                                  Expanded(
                                    child: Text(
                                      '씬 ${two(i + 1)}  ${s.scene.name}',
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: cue(14, weight: FontWeight.w600),
                                    ),
                                  ),
                                  const Icon(
                                    Icons.keyboard_arrow_down,
                                    size: 20,
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                        if (!_solo && groups.isNotEmpty)
                          Align(
                            alignment: Alignment.centerRight,
                            child: PopupMenuButton<int>(
                              tooltip: '배역 선택',
                              position: PopupMenuPosition.under,
                              onSelected: (index) {
                                final ids = groups[index].$2
                                    .map((p) => p.id)
                                    .toSet();
                                _save(
                                  () => _pick({
                                    for (final p in pickable)
                                      p.id: ids.contains(p.id),
                                  }),
                                );
                              },
                              itemBuilder: (_) => [
                                for (var n = 0; n < groups.length; n++)
                                  PopupMenuItem(
                                    value: n,
                                    child: Text(
                                      '${groups[n].$1}  ${groups[n].$2.length}줄',
                                    ),
                                  ),
                              ],
                              child: Padding(
                                padding: const EdgeInsets.all(10),
                                child: Text(
                                  '배역 선택 ▾',
                                  style: cue(14, color: CueColors.deepGreen),
                                ),
                              ),
                            ),
                          ),
                        if (_solo)
                          Padding(
                            padding: const EdgeInsets.all(10),
                            child: Text(
                              '뺄 대사를 눌러 주세요.',
                              style: cue(14, color: CueColors.ink),
                            ),
                          ),
                      ],
                    ),
                    const SizedBox(height: 10),
                    SegmentedButton<bool>(
                      segments: const [
                        ButtonSegment(value: false, label: Text('대화')),
                        ButtonSegment(value: true, label: Text('독백')),
                      ],
                      selected: {_solo},
                      onSelectionChanged: (v) =>
                          _switchMode(v.first, paras, spoken),
                    ),
                  ],
                ),
              ),
            if (tablet && !_picking && !_choosingRange) _tools(true),
            Expanded(child: list),
            if (_voice.status.isNotEmpty)
              IgnorePointer(ignoring: _voiceOpening, child: VoicePanel(_voice)),
            if (!_picking && !_choosingRange)
              _SceneSteps(
                onPrev: i > 0 ? () => _go(i - 1) : null,
                onNext: i < s.script.scenes.length - 1
                    ? () => _go(i + 1)
                    : null,
              ),
          ],
        ),
        bottomNavigationBar: _picking
            ? SafeArea(
                top: false,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(22, 8, 22, 12),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          '내 대사 $count줄${_solo ? '' : '  상대역 ${pickable.length - count}줄'}',
                          style: cue(14),
                        ),
                      ),
                      CueButton.primary(
                        '완료',
                        height: 44,
                        onPressed: _draftReady && !_savingPicks
                            ? () => _save(() => _finishPick(s))
                            : null,
                      ),
                    ],
                  ),
                ),
              )
            : SafeArea(
                top: false,
                child: _choosingRange
                    ? _bottomActions(
                        CueButton('취소', height: 44, onPressed: _cancelRange),
                        CueButton.primary(
                          '완료',
                          height: 44,
                          onPressed: _draftRange == null ? null : _applyRange,
                        ),
                      )
                    : _toolsOpen && !tablet
                    ? _tools(false)
                    : _bottomActions(
                        CueButton(
                          count == 0 ? '내 대사 선택' : '내 대사 $count줄',
                          key: _coach[CoachPoint.pick],
                          height: 44,
                          fontSize: 14,
                          onPressed: () => _practice(s),
                        ),
                        CueButton.primary(
                          '촬영',
                          icon: 'camera',
                          height: 44,
                          fontSize: 14,
                          onPressed: () async {
                            if (_changingScene) return;
                            final range = _range;
                            final request = ++_voiceContext;
                            try {
                              await _voice.stopAndWait();
                            } catch (_) {
                              if (context.mounted && request == _voiceContext) {
                                toast(context, '상대역 음성을 불러오지 못했어요.');
                              }
                              return;
                            }
                            if (!context.mounted ||
                                request != _voiceContext ||
                                ModalRoute.of(context)?.isCurrent != true) {
                              return;
                            }
                            final location = Uri(
                              path: '/script/${widget.scriptId}/shoot/$i',
                              queryParameters: range == null
                                  ? null
                                  : {
                                      'start': '${range.$1}',
                                      'end': '${range.$2}',
                                    },
                            );
                            context.push(location.toString());
                          },
                        ),
                      ),
              ),
      ),
    );
  }

  Widget _bottomActions(Widget first, Widget second) => Container(
    height: 68,
    decoration: BoxDecoration(
      color: CueColors.paper,
      border: Border(top: BorderSide(color: CueColors.line)),
    ),
    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
    child: Row(
      children: [
        Expanded(child: first),
        const SizedBox(width: 8),
        Expanded(child: second),
      ],
    ),
  );
}

/// A continuous 1dp rule outside the text inset; caps only mark the two edges.
class _RangeBracket extends CustomPainter {
  const _RangeBracket({required this.first, required this.last});
  final bool first;
  final bool last;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = const Color(0xFF7B8C6D)
      ..strokeWidth = 1;
    canvas.drawLine(const Offset(-12, 0), Offset(-12, size.height), paint);
    if (first)
      canvas.drawLine(const Offset(-12, .5), const Offset(-6, .5), paint);
    if (last)
      canvas.drawLine(
        Offset(-12, size.height - .5),
        Offset(-6, size.height - .5),
        paint,
      );
  }

  @override
  bool shouldRepaint(_RangeBracket oldDelegate) =>
      oldDelegate.first != first || oldDelegate.last != last;
}

/// A sheet row with a sliding switch. [onChanged] returns false to slide back.
class _SheetSwitch extends StatefulWidget {
  const _SheetSwitch(
    this.label, {
    required this.icon,
    required this.value,
    required this.onChanged,
    this.last = false,
  });
  final String label, icon;
  final bool value, last;
  final Future<bool> Function(bool) onChanged;
  @override
  State<_SheetSwitch> createState() => _SheetSwitchState();
}

class _SheetSwitchState extends State<_SheetSwitch> {
  late bool _on = widget.value;

  Future<void> _toggle() async {
    final on = !_on;
    setState(() => _on = on);
    if (!await widget.onChanged(on) && mounted && _on == on)
      setState(() => _on = !on);
  }

  @override
  Widget build(BuildContext context) => MergeSemantics(
    child: SheetOption(
      widget.label,
      icon: widget.icon,
      last: widget.last,
      trailing: CueToggle(value: _on, onChanged: (_) => _toggle()),
      onTap: _toggle,
    ),
  );
}

/// Previous and next scene, fixed above the bottom actions.
class _SceneSteps extends StatelessWidget {
  const _SceneSteps({this.onPrev, this.onNext});
  final VoidCallback? onPrev;
  final VoidCallback? onNext;

  @override
  Widget build(BuildContext context) {
    if (onPrev == null && onNext == null) return const SizedBox.shrink();
    Widget step(String icon, String tooltip, VoidCallback? onTap) =>
        onTap == null
        ? const SizedBox(width: 44)
        : CueIconButton(
            icon,
            tooltip: tooltip,
            color: CueColors.muted,
            onPressed: onTap,
          );
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 4),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [step('back', '이전 씬', onPrev), step('arrow', '다음 씬', onNext)],
      ),
    );
  }
}

class _Para extends StatelessWidget {
  const _Para({
    super.key,
    required this.paragraph,
    required this.state,
    required this.spoken,
    required this.label,
    required this.split,
    required this.picked,
    required this.picking,
    required this.solo,
    required this.choosingRange,
    required this.rangeSelected,
    required this.tool,
    required this.fontSize,
    required this.lineSpacing,
    required this.onRangePick,
    required this.onPick,
    required this.onReveal,
    required this.onTap,
    required this.onHighlight,
    required this.onMemo,
  });
  final Paragraph paragraph;
  final ReadingState state;
  // [label]: a name over dialogue. A line that only looks like one is spoken.
  final bool spoken, label, picked, picking, solo, choosingRange, rangeSelected;
  // Where what is said starts, after the name.
  final int split;
  final ReaderTool? tool;
  final double fontSize, lineSpacing;
  final VoidCallback onRangePick, onPick, onReveal;
  final ValueChanged<int> onTap;
  final ValueChanged<TextSelection> onHighlight, onMemo;

  @override
  Widget build(BuildContext context) {
    final p = paragraph;
    final s = state;
    final direction = !spoken;
    final base = cue(
      direction ? fontSize - 1.5 : fontSize,
      color: direction ? CueColors.muted : CueColors.ink,
      height: lineSpacing,
      spacing: -.3,
      style: direction ? FontStyle.italic : FontStyle.normal,
    );
    final span = _spans(
      p,
      s,
      split: split,
      picked: picked && !picking,
      base: base,
      rangeSelected: rangeSelected,
    );
    Widget text;
    if (picking || choosingRange) {
      text = Text.rich(span);
      if (picking) {
        text = SizedBox(width: double.infinity, child: text);
      }
      if (spoken && !label) {
        text = GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: choosingRange ? onRangePick : onPick,
          child: Semantics(
            label: p.text,
            selected: choosingRange ? rangeSelected : picked,
            button: true,
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: picking && picked
                    ? CueColors.lime.withValues(alpha: .20)
                    : Colors.transparent,
              ),
              child: ExcludeSemantics(
                child: Opacity(
                  opacity: picking && solo && !picked ? .68 : 1,
                  child: text,
                ),
              ),
            ),
          ),
        );
      }
    } else if (s.isMasked(p)) {
      final from = s.maskedFrom(p);
      text = Semantics(
        button: tool == null,
        onTap: tool == null ? onReveal : null,
        label: '${p.text.substring(0, from)} 가린 대사',
        child: ExcludeSemantics(
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: tool == null ? onReveal : null,
            child: Text.rich(
              TextSpan(
                style: base,
                children: [
                  if (split > 0)
                    TextSpan(
                      text: p.text.substring(0, split),
                      style: const TextStyle(fontWeight: FontWeight.w600),
                    ),
                  if (from > split)
                    TextSpan(
                      text: p.text.substring(split, from),
                      style: TextStyle(
                        decoration: TextDecoration.underline,
                        decorationColor: CueColors.pickLine,
                        decorationThickness: 3,
                      ),
                    ),
                  TextSpan(
                    text: p.text.substring(from),
                    style: TextStyle(
                      color: Colors.transparent,
                      background: Paint()..color = CueColors.mask,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
    } else {
      text = Container(
        decoration: s.revealed.contains(p.id)
            ? BoxDecoration(
                color: CueColors.revealed,
                borderRadius: BorderRadius.circular(5),
              )
            : null,
        child: _Body(
          text: span,
          onTap: onTap,
          onHighlight: onHighlight,
          tool: tool,
          onMemo: onMemo,
          drawing: tool == ReaderTool.pen,
          erasing: tool == ReaderTool.eraser,
        ),
      );
    }
    return ConstrainedBox(
      constraints: const BoxConstraints(minHeight: 48),
      child: Padding(
        padding: EdgeInsets.symmetric(vertical: direction ? 9 : 7),
        child: text,
      ),
    );
  }
}

TextSpan _spans(
  Paragraph p,
  ReadingState s, {
  required int split,
  required bool picked,
  required TextStyle base,
  bool rangeSelected = false,
}) {
  final underlineFrom = split < p.text.length ? split : 0;
  final spans = <TextSpan>[];
  final segments = paragraphSegments(
    p,
    highlights: s.highlights,
    memos: s.script.hideNotes ? const [] : s.memos,
    hideNotes: rangeSelected,
    split: split,
  );
  for (final segment in segments) {
    final marks = s.highlights.where(
      (h) => segment.highlightIds.contains(h.id),
    );
    final color = marks.where((h) => !h.underline).lastOrNull;
    final underline = marks.any((h) => h.underline);
    final memo = segment.memoIds.isNotEmpty;
    spans.add(
      TextSpan(
        text: segment.text,
        style: TextStyle(
          // Gray directions fade into a mark at night.
          color:
              color != null && CueColors.night && base.color == CueColors.muted
              ? CueColors.ink
              : null,
          fontWeight: segment.start < split ? FontWeight.w600 : null,
          backgroundColor: rangeSelected
              ? CueColors.green
              : color == null
              ? null
              : readerHighlight(color.colorIndex),
          decoration:
              underline || memo || (picked && segment.start >= underlineFrom)
              ? TextDecoration.underline
              : null,
          decorationStyle: memo && !underline
              ? TextDecorationStyle.dotted
              : TextDecorationStyle.solid,
          decorationColor: underline
              ? CueColors.ink
              : memo
              ? CueColors.deepGreen
              : CueColors.pickLine,
          decorationThickness: underline || memo ? 2 : 3,
        ),
      ),
    );
  }
  return TextSpan(style: base, children: spans);
}

class _Body extends StatefulWidget {
  const _Body({
    required this.text,
    required this.onTap,
    required this.onHighlight,
    required this.tool,
    required this.onMemo,
    required this.drawing,
    required this.erasing,
  });
  final TextSpan text;
  final ValueChanged<int> onTap;
  final ReaderTool? tool;
  final ValueChanged<TextSelection> onHighlight, onMemo;
  final bool drawing, erasing;
  @override
  State<_Body> createState() => _BodyState();
}

class _BodyState extends State<_Body> {
  Offset? _down;
  TextSelection? _selection;
  List<Rect> _preview = const [];

  TextPainter _measure() {
    final box = context.findRenderObject()! as RenderBox;
    return TextPainter(
      text: widget.text,
      textDirection: Directionality.of(context),
      textScaler: MediaQuery.textScalerOf(context),
    )..layout(maxWidth: box.size.width);
  }

  void _tap() {
    if (widget.tool != null && !widget.erasing) {
      // A single tap applies to the whole paragraph, including its whitespace.
      widget.onTap(0);
      return;
    }
    final point = _down;
    if (point == null) return;
    final painter = _measure();
    final glyph = painter.getClosestGlyphForOffset(point);
    painter.dispose();
    if (glyph == null ||
        !glyph.graphemeClusterLayoutBounds.inflate(2).contains(point))
      return;
    final range = glyph.graphemeClusterCodeUnitRange;
    if (range.textInside(widget.text.toPlainText()).trim().isNotEmpty) {
      widget.onTap(range.start);
    }
  }

  void _drag(Offset point) {
    if (_down == null) return;
    final painter = _measure();
    final selection = TextSelection(
      baseOffset: painter.getPositionForOffset(_down!).offset,
      extentOffset: painter.getPositionForOffset(point).offset,
    );
    if (selection != _selection) {
      final boxes = painter.getBoxesForSelection(selection);
      setState(() {
        _selection = selection;
        _preview = [for (final box in boxes) box.toRect()];
      });
    }
    painter.dispose();
  }

  void _endDrag({bool cancel = false}) {
    final selection = _selection;
    setState(() {
      _selection = null;
      _preview = const [];
    });
    if (cancel ||
        selection == null ||
        selection.isCollapsed ||
        selection.textInside(widget.text.toPlainText()).trim().isEmpty) {
      return;
    }
    if (widget.tool == ReaderTool.memo) {
      widget.onMemo(selection);
    } else if (widget.tool == ReaderTool.highlight ||
        widget.tool == ReaderTool.underline) {
      widget.onHighlight(selection);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (widget.drawing) return IgnorePointer(child: Text.rich(widget.text));
    if (widget.erasing)
      return GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTapDown: (details) => _down = details.localPosition,
        onTap: _tap,
        child: Text.rich(widget.text),
      );
    final selectable = Listener(
      onPointerDown: (event) => _down = event.localPosition,
      child: SelectableText.rich(widget.text, onTap: _tap),
    );
    if (widget.tool == null) return selectable;
    return GestureDetector(
      onHorizontalDragStart: (d) => _drag(d.localPosition),
      onHorizontalDragUpdate: (d) => _drag(d.localPosition),
      onHorizontalDragCancel: () {
        if (_selection != null) _endDrag(cancel: true);
      },
      onHorizontalDragEnd: (_) => _endDrag(),
      child: Stack(
        fit: StackFit.passthrough,
        children: [
          selectable,
          for (final rect in _preview)
            Positioned.fromRect(
              rect: rect,
              child: const IgnorePointer(
                child: ColoredBox(color: Color(0x553F99F0)),
              ),
            ),
        ],
      ),
    );
  }
}
