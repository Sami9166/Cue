import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../app/theme.dart';
import '../../data/queries.dart';
import '../../domain/annotation.dart';
import '../../domain/script.dart';
import '../../parse/script_parser.dart';
import '../common/widgets.dart';
import '../script/script_screen.dart' show two;
import 'ink_canvas.dart';
import 'reader_tools.dart';
import 'paragraph_spans.dart';
import 'reading_controller.dart';
import 'sheets.dart';

bool _canPick(Paragraph p) =>
    !readsAsDirection(p.text) && speakerMark(p.text)?.end != p.text.length;

/// Reading a scene, with manual own-line picks and temporary focused practice.
class ReadingScreen extends ConsumerStatefulWidget {
  const ReadingScreen({
    super.key,
    required this.scriptId,
    required this.sceneIndex,
    this.focusParagraphId,
    this.pick = false,
  });
  final String scriptId;
  final int sceneIndex;
  final String? focusParagraphId;
  final bool pick;
  @override
  ConsumerState<ReadingScreen> createState() => _ReadingScreenState();
}

class _ReadingScreenState extends ConsumerState<ReadingScreen> {
  bool _opened = false;
  bool _toolsOpen = false;
  bool _hideInk = false;
  ReaderTool? _tool;
  int _color = 0;
  int _penColor = 0;
  double _penWidth = 2.1;
  double? _canvasWidth;
  String? _layoutSceneId;
  double _fontSize = 16.5;
  double _lineSpacing = 1.85;
  final _transform = TransformationController();
  late bool _picking = widget.pick;
  final _scroll = ScrollController();
  bool _choosingRange = false;
  bool _awaitingSecond = false;
  (int, int)? _range;
  (int, int)? _draftRange;
  final _focusKey = GlobalKey();
  final _keys = <String, GlobalKey>{};

  /// Range being dragged in pick mode, shown before it is saved.
  Map<String, bool> _preview = const {};
  int? _dragFrom;
  bool _dragValue = true;

  ReadingController get _ctrl =>
      ref.read(readingProvider(widget.scriptId).notifier);

  Future<void> _open() async {
    _opened = true;
    await _ctrl.goToScene(
      widget.sceneIndex,
    ); // also remembers it as the last scene
    if (!mounted) return;
    refreshData(ref);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final c = _focusKey.currentContext;
      if (c != null && c.mounted) Scrollable.ensureVisible(c, alignment: 0.3);
    });
  }

  Future<void> _go(int index) async {
    setState(() {
      _range = null;
      _draftRange = null;
      _choosingRange = false;
    });
    await _ctrl.goToScene(index);
    if (!mounted) return;
    refreshData(ref);
    _transform.value = Matrix4.identity();
    _scrollToTop();
  }

  @override
  void dispose() {
    _scroll.dispose();
    _transform.dispose();
    super.dispose();
  }

  void _scrollToTop() => WidgetsBinding.instance.addPostFrameCallback((_) {
    if (mounted && _scroll.hasClients) _scroll.jumpTo(0);
  });

  void _editRange() {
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
    _ctrl.clearRevealed();
    setState(() {
      _range = _draftRange;
      _choosingRange = false;
    });
    _scrollToTop();
  }

  void _clearRange() {
    _ctrl.clearRevealed();
    setState(() => _range = null);
    _scrollToTop();
  }

  Future<void> _pick(Map<String, bool> changes) async {
    await _ctrl.setPicked(changes);
    refreshData(ref);
  }

  bool _picked(Paragraph p) => _preview[p.id] ?? p.picked;

  int? _indexAt(List<Paragraph> paras, Offset global) {
    for (var k = 0; k < paras.length; k++) {
      if (!_canPick(paras[k])) continue;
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
    setState(
      () => _preview = {
        for (var k = a; k <= b; k++)
          if (_canPick(paras[k])) paras[k].id: _dragValue,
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
      return toast(context, '가린 대사는 고를 수 없어요.');
    final r = await showMemoSheet(
      context,
      quote: p.text.substring(sel.start, sel.end),
    );
    if (r case MemoSaved(:final input)) {
      await _ctrl.addMemo(p.id, sel.start, sel.end, input.body, input.remind);
      refreshData(ref);
      if (mounted) toast(context, '메모를 남겼어요.');
    }
  }

  Future<void> _openMemo(Memo m) async {
    final r = await showMemoSheet(
      context,
      quote: m.quote,
      body: m.body,
      remind: m.remindBeforeShoot,
      existing: true,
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
        await _ctrl.deleteMemo(m.id);
        if (mounted) toast(context, '메모를 지웠어요.');
      case null:
        return;
    }
    refreshData(ref);
  }

  Future<void> _save(Future<void> Function() action) async {
    try {
      await action();
    } catch (_) {
      if (mounted) toast(context, '저장하지 못했어요. 다시 시도해 주세요.');
    }
  }

  void _beginPick() => setState(() {
    _picking = true;
    _range = null;
    _tool = null;
    _toolsOpen = false;
    _transform.value = Matrix4.identity();
  });

  void _chooseTool(ReaderTool tool) => setState(() {
    _tool = _tool == tool ? null : tool;
    if (_tool != null) _hideInk = false;
  });

  Future<void> _practice(ReadingState s) async {
    final count = s.paragraphs.where((p) => p.picked && _canPick(p)).length;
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
        const SheetTitle('보기 설정'),
        SheetOption(
          s.script.hideNotes ? '메모 보이기' : '메모 가리기',
          icon: 'comment',
          onTap: () {
            Navigator.pop(c);
            _save(_ctrl.toggleHideNotes);
          },
        ),
        SheetOption(
          _hideInk ? '필기 보이기' : '필기 가리기',
          icon: 'highlight',
          onTap: () {
            Navigator.pop(c);
            setState(() => _hideInk = !_hideInk);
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
          onTap: () {
            Navigator.pop(c);
            context.push('/script/${widget.scriptId}/takes/${s.sceneIndex}');
          },
        ),
        SheetOption(
          '대본 정보',
          icon: 'book',
          last: true,
          onTap: () {
            Navigator.pop(c);
            context.push('/script/${widget.scriptId}');
          },
        ),
      ],
    ),
  );

  static String _displayLabel(DialogueDisplay mode) => switch (mode) {
    DialogueDisplay.visible => '그대로 보기',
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

  Widget _paragraph(Paragraph p, int index, ReadingState s) {
    final selected =
        _choosingRange &&
        _draftRange != null &&
        index >= _draftRange!.$1 &&
        index <= _draftRange!.$2;
    final fixed = _canvasWidth != null;
    final markedState = _hideInk ? s.copyWith(highlights: const []) : s;
    Widget child = _Para(
      key: _keys.putIfAbsent(p.id, GlobalKey.new),
      paragraph: p,
      state: markedState,
      picked: _picked(p),
      picking: _picking,
      choosingRange: _choosingRange,
      rangeSelected: selected,
      tool: !_picking && !_choosingRange ? _tool : null,
      fixedLayout: fixed,
      fontSize: _fontSize,
      lineSpacing: _lineSpacing,
      onRangePick: () => _selectRange(index),
      onPick: () => _save(() => _pick({p.id: !p.picked})),
      onReveal: () => _ctrl.toggleReveal(p.id),
      onTap: (offset) => _save(() => _tap(s, p, offset)),
      onHighlight: (sel) => _save(() => _highlight(p, sel)),
      onUnderline: (sel) => _save(() async {
        await _ctrl.addHighlight(p.id, sel.start, sel.end, underline: true);
      }),
      onMemo: (sel) => _save(() => _newMemo(p, sel)),
      onOpenMemo: (memo) => _save(() => _openMemo(memo)),
    );
    child = InkCanvas(
      scriptId: widget.scriptId,
      paragraphId: p.id,
      strokes: _hideInk
          ? const []
          : s.inks.where((ink) => ink.paragraphId == p.id).toList(),
      canvasWidth: _canvasWidth ?? 346,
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
    return KeyedSubtree(
      key: p.id == widget.focusParagraphId ? _focusKey : ValueKey(p.id),
      child: CustomPaint(
        painter: selected
            ? _RangeBracket(
                first: index == _draftRange!.$1,
                last: index == _draftRange!.$2,
              )
            : null,
        child: child,
      ),
    );
  }

  Widget _tools(bool tablet) => ReaderTools(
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
    final pickable = paras.where(_canPick).toList();
    final count = pickable.where(_picked).length;
    final allPicked = pickable.isNotEmpty && pickable.every(_picked);
    final texts = [for (final p in paras) p.text];
    final groups = <(String, List<Paragraph>)>[
      for (final name in _picking ? speakerNames(texts) : const <String>[])
        (
          name,
          [
            for (final k in linesOf(texts, name))
              if (_canPick(paras[k])) paras[k],
          ],
        ),
    ]..removeWhere((group) => group.$2.length < 2);
    void toScenes() => context.canPop()
        ? context.pop()
        : context.go('/script/${widget.scriptId}');
    void stopPicking() => setState(() => _picking = false);
    // Text marks stay attached to UTF-16 ranges. Only freehand ink needs a
    // canonical page: ink in a different scene must not freeze this one.
    final paragraphIds = paras.map((p) => p.id).toSet();
    final savedLayout = s.inks
        .where((ink) => paragraphIds.contains(ink.paragraphId))
        .firstOrNull;
    if (_layoutSceneId != s.scene.id) {
      _layoutSceneId = s.scene.id;
      _canvasWidth = null;
    }
    if (savedLayout != null) {
      _canvasWidth = savedLayout.canvasWidth;
      _fontSize = savedLayout.fontSize;
      _lineSpacing = savedLayout.lineSpacing;
    } else {
      // Leaving the pen without drawing, erasing the last stroke, or undoing
      // it releases the page. Highlighting/underlining never locks the layout.
      if (_tool != ReaderTool.pen) _canvasWidth = null;
      if (_canvasWidth == null) {
        _fontSize = tablet ? 20 : 16.5;
        _lineSpacing = 1.85;
      }
    }

    final list = LayoutBuilder(
      builder: (context, constraints) {
        if (_canvasWidth == null && _tool == ReaderTool.pen) {
          _canvasWidth = (constraints.maxWidth.clamp(0, 1000) - 44)
              .clamp(100, 956)
              .toDouble();
        }
        final outerWidth = _canvasWidth == null
            ? constraints.maxWidth.clamp(0, 1000).toDouble()
            : _canvasWidth! + 44;
        // Keep line breaks and ink coordinates together on the canonical page.
        // Accessibility size scales that entire page instead of freezing it.
        final pageScale = _canvasWidth == null
            ? 1.0
            : MediaQuery.textScalerOf(context).scale(_fontSize) / _fontSize;
        final displayWidth = _canvasWidth == null
            ? outerWidth
            : constraints.maxWidth * pageScale;
        Widget document = SizedBox(
          width: outerWidth,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(22, 18, 22, 24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (var n = 0; n < paras.length; n++)
                  if (_picking ||
                      _choosingRange ||
                      _range == null ||
                      (n >= _range!.$1 && n <= _range!.$2))
                    _paragraph(paras[n], n, s),
                if (!_picking && !_choosingRange)
                  _SceneSteps(
                    onPrev: i > 0 ? () => _go(i - 1) : null,
                    onNext: i < s.script.scenes.length - 1
                        ? () => _go(i + 1)
                        : null,
                  ),
              ],
            ),
          ),
        );
        if (_canvasWidth != null) {
          document = MediaQuery.withNoTextScaling(child: document);
        }
        Widget scroll = SingleChildScrollView(
          controller: _scroll,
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
        if (_canvasWidth != null) {
          // A larger page can extend past the viewport; let the reader reach
          // the right edge without reflowing text underneath existing ink.
          scroll = SingleChildScrollView(
            scrollDirection: Axis.horizontal,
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
              _dragValue = !paras[k].picked;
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
        if (_canvasWidth != null && !_picking && !_choosingRange) {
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
        return scroll;
      },
    );

    return PopScope(
      canPop: !_picking && !_choosingRange && !_toolsOpen,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) return;
        if (_choosingRange) {
          _cancelRange();
        } else if (_picking) {
          stopPicking();
        } else {
          setState(() {
            _toolsOpen = false;
            _tool = null;
          });
        }
      },
      child: Scaffold(
        appBar: _choosingRange
            ? CueBar(
                title: '구간 고르기',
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
                title: '대사 고르기',
                sub: '$count줄',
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
                  if (groups.isNotEmpty)
                    PopupMenuButton<int>(
                      tooltip: '이름으로 선택',
                      position: PopupMenuPosition.under,
                      onSelected: (index) {
                        final lines = groups[index].$2;
                        final all = lines.every(_picked);
                        _save(() => _pick({for (final p in lines) p.id: !all}));
                      },
                      itemBuilder: (_) => [
                        for (var n = 0; n < groups.length; n++)
                          PopupMenuItem(
                            value: n,
                            height: 50,
                            child: Text(
                              '${groups[n].$1} 대사 전부',
                              style: cue(14),
                            ),
                          ),
                      ],
                      child: const SizedBox(
                        width: 44,
                        height: 48,
                        child: Center(child: CueIcon('more', size: 20)),
                      ),
                    ),
                  BarTextButton('완료', onPressed: stopPicking),
                ],
              )
            : CueBar(
                title: '씬 ${two(i + 1)} ${s.scene.name}',
                height: 64,
                onBack: toScenes,
                actions: [
                  CueIconButton(
                    'highlight',
                    tooltip: _toolsOpen ? '필기 도구 닫기' : '필기 도구',
                    filled: _toolsOpen || _tool != null,
                    color: _toolsOpen || _tool != null
                        ? readerHighlightColors[_color]
                        : CueColors.ink,
                    background: _toolsOpen ? CueColors.green : null,
                    onPressed: () => setState(() {
                      _toolsOpen = !_toolsOpen;
                      _tool = _toolsOpen ? ReaderTool.highlight : null;
                      if (_toolsOpen) _hideInk = false;
                    }),
                  ),
                  CueIconButton(
                    'more',
                    tooltip: '보기 설정',
                    onPressed: () => _settings(s),
                  ),
                ],
              ),
        body: Column(
          children: [
            if (tablet && !_picking && !_choosingRange) _tools(true),
            Expanded(child: list),
          ],
        ),
        bottomNavigationBar: _picking
            ? null
            : SafeArea(
                top: false,
                child: _choosingRange
                    ? _bottomActions(
                        CueButton('취소', height: 44, onPressed: _cancelRange),
                        CueButton.primary(
                          '구간 설정',
                          height: 44,
                          onPressed: _draftRange == null ? null : _applyRange,
                        ),
                      )
                    : _toolsOpen && !tablet
                    ? _tools(false)
                    : _bottomActions(
                        CueButton(
                          count == 0 ? '대사 고르기' : '내 대사 $count줄',
                          height: 44,
                          fontSize: 14,
                          onPressed: () => _practice(s),
                        ),
                        CueButton.primary(
                          '촬영',
                          icon: 'camera',
                          height: 44,
                          fontSize: 14,
                          onPressed: () => context.push(
                            '/script/${widget.scriptId}/shoot/$i',
                          ),
                        ),
                      ),
              ),
      ),
    );
  }

  Widget _bottomActions(Widget first, Widget second) => Container(
    height: 68,
    decoration: const BoxDecoration(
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
    required this.picked,
    required this.picking,
    required this.choosingRange,
    required this.rangeSelected,
    required this.tool,
    required this.fixedLayout,
    required this.fontSize,
    required this.lineSpacing,
    required this.onRangePick,
    required this.onPick,
    required this.onReveal,
    required this.onTap,
    required this.onHighlight,
    required this.onUnderline,
    required this.onMemo,
    required this.onOpenMemo,
  });
  final Paragraph paragraph;
  final ReadingState state;
  final bool picked, picking, choosingRange, rangeSelected, fixedLayout;
  final ReaderTool? tool;
  final double fontSize, lineSpacing;
  final VoidCallback onRangePick, onPick, onReveal;
  final ValueChanged<int> onTap;
  final ValueChanged<TextSelection> onHighlight, onUnderline, onMemo;
  final ValueChanged<Memo> onOpenMemo;

  @override
  Widget build(BuildContext context) {
    final p = paragraph;
    final s = state;
    final direction = readsAsDirection(p.text);
    final split = speakerMark(p.text)?.end ?? 0;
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
      picked: picked,
      base: base,
      rangeSelected: rangeSelected,
    );
    Widget text;
    if (picking || choosingRange) {
      text = Text.rich(span);
      if (_canPick(p)) {
        text = GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: choosingRange ? onRangePick : onPick,
          child: Semantics(
            label: p.text,
            selected: choosingRange ? rangeSelected : picked,
            button: true,
            child: Stack(
              clipBehavior: Clip.none,
              children: [
                ExcludeSemantics(child: text),
                if (picking)
                  Positioned(
                    right: -20,
                    top: 4,
                    child: SizedBox(
                      width: 18,
                      height: 18,
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          color: picked ? CueColors.lime : null,
                          border: Border.all(
                            color: picked ? CueColors.lime : CueColors.border,
                          ),
                          borderRadius: BorderRadius.circular(5),
                        ),
                        child: picked
                            ? const Center(child: CueIcon('check', size: 14))
                            : null,
                      ),
                    ),
                  ),
              ],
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
                      style: const TextStyle(
                        decoration: TextDecoration.underline,
                        decorationColor: CueColors.limeSoft,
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
          onUnderline: onUnderline,
          onMemo: onMemo,
          drawing: tool == ReaderTool.pen,
          erasing: tool == ReaderTool.eraser,
        ),
      );
    }
    final memos =
        s.script.hideNotes || s.isMasked(p) || picking || choosingRange
        ? const <Memo>[]
        : s.memos.where((memo) => memo.paragraphId == p.id).toList();
    final memoRow = InkDrawingExcluded(
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Row(
          children: [
            for (final memo in memos)
              CueIconButton(
                'comment',
                tooltip: '메모 보기',
                size: 15,
                extent: 28,
                background: CueColors.blue,
                onPressed: () => onOpenMemo(memo),
              ),
          ],
        ),
      ),
    );
    return ConstrainedBox(
      constraints: const BoxConstraints(minHeight: 48),
      child: Padding(
        padding: EdgeInsets.symmetric(vertical: direction ? 9 : 7),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            text,
            if (fixedLayout)
              SizedBox(height: 30, child: memoRow)
            else if (memos.isNotEmpty)
              Padding(padding: const EdgeInsets.only(top: 2), child: memoRow),
          ],
        ),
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
          fontWeight: segment.start < split ? FontWeight.w600 : null,
          backgroundColor: rangeSelected
              ? CueColors.green
              : color == null
              ? null
              : readerHighlightColors[color.colorIndex],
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
              : CueColors.limeSoft,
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
    required this.onUnderline,
    required this.onMemo,
    required this.drawing,
    required this.erasing,
  });
  final TextSpan text;
  final ValueChanged<int> onTap;
  final ValueChanged<TextSelection> onHighlight, onUnderline, onMemo;
  final bool drawing, erasing;
  @override
  State<_Body> createState() => _BodyState();
}

class _BodyState extends State<_Body> {
  Offset? _down;

  void _tap() {
    final point = _down;
    if (point == null) return;
    final box = context.findRenderObject()! as RenderBox;
    final painter = TextPainter(
      text: widget.text,
      textDirection: Directionality.of(context),
      textScaler: MediaQuery.textScalerOf(context),
    )..layout(maxWidth: box.size.width);
    final position = painter.getPositionForOffset(point);
    final plain = widget.text.toPlainText();
    final index = position.offset;
    // A text eraser acts only on the glyph touched, never on trailing space.
    if (index >= plain.length ||
        plain.substring(index, index + 1).trim().isEmpty) {
      painter.dispose();
      return;
    }
    final boxes = painter.getBoxesForSelection(
      TextSelection(baseOffset: index, extentOffset: index + 1),
    );
    final hit = boxes.any((rect) => rect.toRect().inflate(2).contains(point));
    painter.dispose();
    if (hit) widget.onTap(index);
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
    return Listener(
      onPointerDown: (event) => _down = event.localPosition,
      child: SelectableText.rich(
        widget.text,
        onTap: _tap,
        contextMenuBuilder: (context, editable) {
          final sel = editable.textEditingValue.selection;
          void run(void Function() f) {
            editable.hideToolbar();
            editable.userUpdateTextEditingValue(
              editable.textEditingValue.copyWith(
                selection: TextSelection.collapsed(offset: sel.start),
              ),
              SelectionChangedCause.toolbar,
            );
            f();
          }

          return _SelectionBar(
            anchors: editable.contextMenuAnchors,
            items: [
              if (!sel.isCollapsed) ...[
                ('highlight', '형광펜', () => run(() => widget.onHighlight(sel))),
                ('edit', '밑줄', () => run(() => widget.onUnderline(sel))),
                ('comment', '메모', () => run(() => widget.onMemo(sel))),
              ],
              ('close', '취소', () => run(() {})),
            ],
          );
        },
      ),
    );
  }
}

/// `.sel-bar`: dark toolbar above the selection.
class _SelectionBar extends StatelessWidget {
  const _SelectionBar({required this.anchors, required this.items});
  final TextSelectionToolbarAnchors anchors;
  final List<(String, String, VoidCallback)> items;

  @override
  Widget build(BuildContext context) => TextSelectionToolbar(
    anchorAbove: anchors.primaryAnchor,
    anchorBelow: anchors.secondaryAnchor ?? anchors.primaryAnchor,
    toolbarBuilder: (context, child) => Material(
      color: CueColors.ink,
      elevation: 6,
      shadowColor: const Color(0x2E000000),
      borderRadius: BorderRadius.circular(10),
      child: Padding(padding: const EdgeInsets.all(3), child: child),
    ),
    children: [
      for (final (icon, label, onTap) in items)
        InkWell(
          borderRadius: BorderRadius.circular(8),
          onTap: onTap,
          child: Container(
            constraints: const BoxConstraints(minHeight: 38),
            padding: const EdgeInsets.symmetric(horizontal: 11),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                CueIcon(icon, size: 16, color: Colors.white),
                const SizedBox(width: 5),
                Text(label, style: cue(13.5, color: Colors.white)),
              ],
            ),
          ),
        ),
    ],
  );
}
