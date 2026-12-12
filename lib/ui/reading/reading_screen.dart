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
import 'paragraph_spans.dart';
import 'reading_controller.dart';
import 'sheets.dart';

bool _canPick(Paragraph p) => !readsAsDirection(p.text) && speakerMark(p.text)?.end != p.text.length;

/// Reading a scene, with manual own-line picks and temporary focused practice.
class ReadingScreen extends ConsumerStatefulWidget {
  const ReadingScreen({super.key, required this.scriptId, required this.sceneIndex, this.focusParagraphId, this.pick = false});
  final String scriptId;
  final int sceneIndex;
  final String? focusParagraphId;
  final bool pick;
  @override
  ConsumerState<ReadingScreen> createState() => _ReadingScreenState();
}

class _ReadingScreenState extends ConsumerState<ReadingScreen> {
  bool _opened = false;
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

  ReadingController get _ctrl => ref.read(readingProvider(widget.scriptId).notifier);

  Future<void> _open() async {
    _opened = true;
    await _ctrl.goToScene(widget.sceneIndex); // also remembers it as the last scene
    refreshData(ref);
    _pickIfEmpty();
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
    refreshData(ref);
    _pickIfEmpty();
    _scrollToTop();
  }

  /// A scene with no picked lines opens in pick mode.
  void _pickIfEmpty() {
    final st = ref.read(readingProvider(widget.scriptId)).value;
    if (mounted && st != null && !st.paragraphs.any((p) => p.picked)) setState(() => _picking = true);
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  void _scrollToTop() => WidgetsBinding.instance.addPostFrameCallback((_) {
    if (mounted && _scroll.hasClients) _scroll.jumpTo(0);
  });

  void _editRange() {
    setState(() {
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
      final box = _keys[paras[k].id]?.currentContext?.findRenderObject() as RenderBox?;
      if (box == null || !box.hasSize) continue;
      final top = box.localToGlobal(Offset.zero).dy;
      if (global.dy >= top && global.dy < top + box.size.height) return k;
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
    if (!await _ctrl.addHighlight(p.id, sel.start, sel.end) && mounted) toast(context, '가린 대사는 고를 수 없어요.');
  }

  Future<void> _newMemo(Paragraph p, TextSelection sel) async {
    if (!_ctrl.canMark(p.id, sel.start, sel.end)) return toast(context, '가린 대사는 고를 수 없어요.');
    final r = await showMemoSheet(context, quote: p.text.substring(sel.start, sel.end));
    if (r case MemoSaved(:final input)) {
      await _ctrl.addMemo(p.id, sel.start, sel.end, input.body, input.remind);
      refreshData(ref);
      if (mounted) toast(context, '메모를 남겼어요.');
    }
  }

  Future<void> _openMemo(Memo m) async {
    final r = await showMemoSheet(context, quote: m.quote, body: m.body, remind: m.remindBeforeShoot, existing: true);
    switch (r) {
      case MemoSaved(:final input):
        await _ctrl.updateMemo(m.copyWith(body: input.body, remindBeforeShoot: input.remind, updatedAt: DateTime.now()));
      case MemoDeleted():
        await _ctrl.deleteMemo(m.id);
        if (mounted) toast(context, '메모를 지웠어요.');
      case null:
        return;
    }
    refreshData(ref);
  }

  /// A tap lands on a memo, a highlight, or an opened line (closes it again).
  Future<void> _tap(ReadingState s, Paragraph p, int offset) async {
    if (!s.script.hideNotes) {
      final m = s.memos.where((m) => m.paragraphId == p.id && m.start <= offset && offset < m.end).firstOrNull;
      if (m != null) return _openMemo(m);
      final h = s.highlights.where((h) => h.paragraphId == p.id && h.start <= offset && offset < h.end).firstOrNull;
      if (h != null) {
        if (await confirmRemoveHighlight(context)) await _ctrl.removeHighlight(h.id);
        return;
      }
    }
    if (s.revealed.contains(p.id)) _ctrl.toggleReveal(p.id);
  }

  Widget _paragraph(Paragraph p, int index, ReadingState s) {
    final selected = _choosingRange && _draftRange != null && index >= _draftRange!.$1 && index <= _draftRange!.$2;
    return KeyedSubtree(
      key: p.id == widget.focusParagraphId ? _focusKey : ValueKey(p.id),
      child: CustomPaint(
        painter: selected ? _RangeBracket(first: index == _draftRange!.$1, last: index == _draftRange!.$2) : null,
        child: _Para(
          key: _keys.putIfAbsent(p.id, GlobalKey.new),
          paragraph: p,
          state: s,
          picked: _picked(p),
          picking: _picking,
          choosingRange: _choosingRange,
          rangeSelected: selected,
          onRangePick: () => _selectRange(index),
          onPick: () => _pick({p.id: !p.picked}),
          onReveal: () => _ctrl.toggleReveal(p.id),
          onTap: (offset) => _tap(s, p, offset),
          onHighlight: (sel) => _highlight(p, sel),
          onMemo: (sel) => _newMemo(p, sel),
          onOpenMemo: _openMemo,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final async = ref.watch(readingProvider(widget.scriptId));
    final s = async.value;
    if (s == null) {
      return Scaffold(
        appBar: const CueBar(title: '리딩'),
        body: Center(
          child: async.hasError ? Text('대본을 찾을 수 없어요.', style: cue(14, color: CueColors.muted)) : const SizedBox.shrink(),
        ),
      );
    }
    if (!_opened) _open();
    final i = s.sceneIndex;
    final paras = s.paragraphs;
    final pickable = paras.where(_canPick).toList();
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
    ]..removeWhere((group) => group.$2.length < 2); // one-line names are often misread directions
    void toScenes() => context.canPop() ? context.pop() : context.go('/script/${widget.scriptId}');
    void stopPicking() => setState(() => _picking = false);

    final list = SingleChildScrollView(
      controller: _scroll,
      padding: const EdgeInsets.fromLTRB(22, 18, 22, 40),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (var n = 0; n < paras.length; n++)
            if (_picking || _choosingRange || _range == null || (n >= _range!.$1 && n <= _range!.$2)) _paragraph(paras[n], n, s),
        ],
      ),
    );

    return PopScope(
      canPop: !_picking && !_choosingRange,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) {
          if (_choosingRange) {
            _cancelRange();
          } else {
            stopPicking();
          }
        }
      },
      child: Scaffold(
        appBar: _choosingRange
            ? CueBar(
                title: '구간 고르기',
                height: 64,
                onBack: _cancelRange,
                actions: [
                  IconButton(
                    tooltip: '구간 다시 고르기',
                    constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
                    icon: const Icon(Icons.refresh_rounded, size: 21, color: CueColors.muted),
                    onPressed: _draftRange == null
                        ? null
                        : () => setState(() {
                            _draftRange = null;
                            _awaitingSecond = false;
                          }),
                  ),
                  TextButton(
                    onPressed: _draftRange == null ? null : _applyRange,
                    style: TextButton.styleFrom(
                      foregroundColor: CueColors.ink,
                      minimumSize: const Size(48, 48),
                      textStyle: cue(14, weight: FontWeight.w600),
                    ),
                    child: const Text('완료'),
                  ),
                ],
              )
            : _picking
            ? CueBar(
                title: '대사 고르기',
                sub: '${pickable.where(_picked).length}줄',
                height: 64,
                onBack: stopPicking,
                actions: [
                  TextButton(
                    onPressed: pickable.isEmpty ? null : () => _pick({for (final p in pickable) p.id: !allPicked}),
                    style: TextButton.styleFrom(
                      foregroundColor: CueColors.muted,
                      minimumSize: const Size(0, 48),
                      padding: const EdgeInsets.symmetric(horizontal: 8),
                      textStyle: cue(13),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(CueRadius.sm)),
                    ),
                    child: Text(allPicked ? '전체 해제' : '전체 선택'),
                  ),
                  if (groups.isNotEmpty)
                    PopupMenuButton<int>(
                      tooltip: '이름으로 선택',
                      position: PopupMenuPosition.under,
                      color: Colors.white,
                      elevation: 0,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(CueRadius.md),
                        side: const BorderSide(color: CueColors.border),
                      ),
                      onSelected: (index) {
                        final lines = groups[index].$2;
                        final all = lines.every(_picked);
                        _pick({for (final p in lines) p.id: !all});
                      },
                      itemBuilder: (_) => [
                        for (var n = 0; n < groups.length; n++)
                          PopupMenuItem(
                            value: n,
                            height: 50,
                            child: Text('${groups[n].$1} 대사 전부', style: cue(14)),
                          ),
                      ],
                      child: const SizedBox(width: 48, height: 48, child: Center(child: CueIcon('more', size: 20))),
                    ),
                  BarTextButton('완료', onPressed: stopPicking),
                ],
              )
            : CueBar(
                title: '씬 ${two(i + 1)} ${s.scene.name}',
                height: 64,
                titleWidget: _range == null
                    ? null
                    : InkWell(
                        onTap: _editRange,
                        child: ConstrainedBox(
                          constraints: const BoxConstraints(minHeight: 48),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              Text(
                                '씬 ${two(i + 1)} ${s.scene.name}',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: cue(16, weight: FontWeight.w600),
                              ),
                              Row(
                                children: [
                                  Text('구간 연습', style: cue(13.5, color: CueColors.muted)),
                                  const SizedBox(width: 4),
                                  const CueIcon('down', size: 12, color: CueColors.muted),
                                ],
                              ),
                            ],
                          ),
                        ),
                      ),
                onBack: toScenes,
                actions: [
                  BarTextButton(_range == null ? '구간' : '전체', onPressed: _range == null ? _editRange : _clearRange),
                  BarTextButton(
                    '고르기',
                    onPressed: () => setState(() {
                      _picking = true;
                      _range = null;
                    }),
                  ),
                ],
              ),
        body: Column(
          children: [
            if (!_picking && !_choosingRange) _ReadingTools(state: s, onDisplay: _ctrl.setDisplayMode, onNotes: _ctrl.toggleHideNotes),
            Expanded(
              child: !_picking
                  ? list
                  : GestureDetector(
                      onLongPressStart: (d) {
                        final k = _indexAt(paras, d.globalPosition);
                        if (k == null) return;
                        _dragFrom = k;
                        _dragValue = !paras[k].picked;
                        _dragTo(paras, d.globalPosition);
                      },
                      onLongPressMoveUpdate: (d) => _dragTo(paras, d.globalPosition),
                      onLongPressEnd: (_) => _dragEnd(),
                      child: list,
                    ),
            ),
            if (!_picking && !_choosingRange) _SceneSteps(onPrev: i > 0 ? () => _go(i - 1) : null, onNext: i < s.script.scenes.length - 1 ? () => _go(i + 1) : null),
          ],
        ),
        bottomNavigationBar: _picking || _choosingRange
            ? null
            : Container(
                decoration: const BoxDecoration(
                  color: CueColors.paper,
                  border: Border(top: BorderSide(color: CueColors.line)),
                ),
                child: SafeArea(
                  top: false,
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(16, 10, 16, 16),
                    child: Row(
                      children: [
                        Expanded(child: CueButton('씬 목록', height: 44, fontSize: 14, onPressed: toScenes)),
                        const SizedBox(width: 8),
                        Expanded(
                          child: CueButton.primary('이 씬 촬영', icon: 'camera', height: 44, fontSize: 14, onPressed: () => context.push('/script/${widget.scriptId}/takes/$i')),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
      ),
    );
  }
}

/// Three in-place display choices; selection stays in the platform menu lifecycle.
class _ReadingTools extends StatelessWidget {
  const _ReadingTools({required this.state, required this.onDisplay, required this.onNotes});
  final ReadingState state;
  final ValueChanged<DialogueDisplay> onDisplay;
  final VoidCallback onNotes;

  static String label(DialogueDisplay mode) => switch (mode) {
    DialogueDisplay.visible => '그대로 보기',
    DialogueDisplay.hint => '첫 어절만 보기',
    DialogueDisplay.hidden => '모두 가리기',
  };

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 3),
    decoration: const BoxDecoration(
      color: CueColors.panel,
      border: Border(bottom: BorderSide(color: CueColors.line)),
    ),
    child: Row(
      children: [
        PopupMenuButton<DialogueDisplay>(
          tooltip: '대사 보기',
          position: PopupMenuPosition.under,
          color: Colors.white,
          surfaceTintColor: Colors.transparent,
          elevation: 0,
          constraints: const BoxConstraints.tightFor(width: 196),
          menuPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(CueRadius.md),
            side: const BorderSide(color: CueColors.border),
          ),
          onSelected: onDisplay,
          itemBuilder: (_) => [
            for (final mode in DialogueDisplay.values)
              PopupMenuItem(
                value: mode,
                height: 52,
                padding: EdgeInsets.zero,
                child: Container(
                  constraints: const BoxConstraints(minHeight: 52),
                  decoration: mode == DialogueDisplay.hidden
                      ? null
                      : const BoxDecoration(
                          border: Border(bottom: BorderSide(color: CueColors.line)),
                        ),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(label(mode), style: cue(15, weight: state.displayMode == mode ? FontWeight.w600 : FontWeight.w400)),
                      ),
                      if (state.displayMode == mode) const CueIcon('check', size: 18),
                    ],
                  ),
                ),
              ),
          ],
          child: Semantics(
            button: true,
            label: '대사 보기, ${label(state.displayMode)}',
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8),
              child: ConstrainedBox(
                constraints: const BoxConstraints(minHeight: 48),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(label(state.displayMode), style: cue(14)),
                    const SizedBox(width: 8),
                    const CueIcon('down', size: 14),
                  ],
                ),
              ),
            ),
          ),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: CueSwitch(title: '메모 가리기', value: state.script.hideNotes, onChanged: (_) => onNotes()),
        ),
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
    if (first) canvas.drawLine(const Offset(-12, .5), const Offset(-6, .5), paint);
    if (last) canvas.drawLine(Offset(-12, size.height - .5), Offset(-6, size.height - .5), paint);
  }

  @override
  bool shouldRepaint(_RangeBracket oldDelegate) => oldDelegate.first != first || oldDelegate.last != last;
}

/// Previous and next scene, fixed above the bottom actions.
class _SceneSteps extends StatelessWidget {
  const _SceneSteps({this.onPrev, this.onNext});
  final VoidCallback? onPrev;
  final VoidCallback? onNext;

  @override
  Widget build(BuildContext context) {
    if (onPrev == null && onNext == null) return const SizedBox.shrink();
    Widget step(String icon, String tooltip, VoidCallback? onTap) => onTap == null ? const SizedBox(width: 44) : CueIconButton(icon, tooltip: tooltip, color: CueColors.muted, onPressed: onTap);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 4),
      child: Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [step('back', '이전 씬', onPrev), step('arrow', '다음 씬', onNext)]),
    );
  }
}

/// One paragraph, full width. The speaker label ("지아:") is bold, directions
/// are muted italics, a picked line has a lime underline under its speech.
class _Para extends StatelessWidget {
  const _Para({
    super.key,
    required this.paragraph,
    required this.state,
    required this.picked,
    required this.picking,
    required this.choosingRange,
    required this.rangeSelected,
    required this.onRangePick,
    required this.onPick,
    required this.onReveal,
    required this.onTap,
    required this.onHighlight,
    required this.onMemo,
    required this.onOpenMemo,
  });
  final Paragraph paragraph;
  final ReadingState state;
  final bool picked;
  final bool picking;
  final bool choosingRange;
  final bool rangeSelected;
  final VoidCallback onRangePick;
  final VoidCallback onPick;
  final VoidCallback onReveal;
  final ValueChanged<int> onTap;
  final ValueChanged<TextSelection> onHighlight;
  final ValueChanged<TextSelection> onMemo;
  final ValueChanged<Memo> onOpenMemo;

  @override
  Widget build(BuildContext context) {
    final p = paragraph;
    final s = state;
    final mark = speakerMark(p.text);
    final direction = readsAsDirection(p.text);
    final split = mark?.end ?? 0;
    final base = direction ? cue(15, color: CueColors.muted, height: 1.85, style: FontStyle.italic) : scriptTextStyle;
    final pad = EdgeInsets.symmetric(vertical: direction ? 9 : 7);

    if (picking || choosingRange) {
      final text = Text.rich(_spans(p, s, split: split, picked: picked, base: base, rangeSelected: rangeSelected));
      if (!_canPick(p)) return Padding(padding: pad, child: text);
      return GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: choosingRange ? onRangePick : onPick,
        child: Semantics(
          selected: choosingRange ? rangeSelected : picked,
          button: true,
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 48),
            child: Padding(padding: pad, child: text),
          ),
        ),
      );
    }

    if (s.isMasked(p)) {
      final maskFrom = s.maskedFrom(p);
      final hint = p.text.substring(split, maskFrom);
      return Semantics(
        button: true,
        onTap: onReveal,
        label: '${p.text.substring(0, maskFrom)} 가린 대사 보기',
        child: ExcludeSemantics(
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: onReveal,
            child: Padding(
              padding: pad,
              child: Text.rich(
                TextSpan(
                  style: base,
                  children: [
                    if (split > 0)
                      TextSpan(
                        text: p.text.substring(0, split),
                        style: const TextStyle(fontWeight: FontWeight.w600),
                      ),
                    if (hint.isNotEmpty)
                      TextSpan(
                        text: hint,
                        style: const TextStyle(decoration: TextDecoration.underline, decorationColor: CueColors.limeSoft, decorationThickness: 3),
                      ),
                    TextSpan(
                      text: p.text.substring(maskFrom),
                      style: TextStyle(color: Colors.transparent, background: Paint()..color = CueColors.mask, decoration: TextDecoration.underline, decorationColor: CueColors.limeSoft, decorationThickness: 3),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
    }

    final memos = s.script.hideNotes
        ? const <Memo>[]
        : [
            for (final m in s.memos)
              if (m.paragraphId == p.id) m,
          ];
    return Padding(
      padding: pad,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            decoration: s.revealed.contains(p.id) ? BoxDecoration(color: CueColors.revealed, borderRadius: BorderRadius.circular(5)) : null,
            child: _Body(
              text: _spans(p, s, split: split, picked: picked, base: base),
              onTap: onTap,
              onHighlight: onHighlight,
              onMemo: onMemo,
            ),
          ),
          if (memos.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 2),
              child: Wrap(
                spacing: 4,
                children: [for (final m in memos) CueIconButton('comment', tooltip: '메모 보기', size: 15, extent: 28, background: CueColors.blue, onPressed: () => onOpenMemo(m))],
              ),
            ),
        ],
      ),
    );
  }
}

/// Whole paragraph text as spans. The label before [split] is bold; a picked
/// line is underlined after the label (or whole, when it is only a name).
TextSpan _spans(Paragraph p, ReadingState s, {required int split, required bool picked, required TextStyle base, bool rangeSelected = false}) {
  final underlineFrom = split < p.text.length ? split : 0;
  return TextSpan(
    style: base,
    children: [
      for (final g in paragraphSegments(p, highlights: s.highlights, memos: s.memos, hideNotes: rangeSelected || s.script.hideNotes, split: split))
        TextSpan(
          text: g.text,
          style: TextStyle(
            fontWeight: g.start < split ? FontWeight.w600 : null,
            backgroundColor: rangeSelected
                ? CueColors.green
                : g.highlightIds.isEmpty
                ? null
                : CueColors.highlight,
            decoration: g.memoIds.isNotEmpty || (picked && g.start >= underlineFrom) ? TextDecoration.underline : null,
            decorationStyle: g.memoIds.isEmpty ? TextDecorationStyle.solid : TextDecorationStyle.dotted,
            decorationColor: g.memoIds.isEmpty ? CueColors.limeSoft : CueColors.deepGreen,
            decorationThickness: g.memoIds.isEmpty ? 3 : 2,
          ),
        ),
    ],
  );
}

/// Selectable paragraph. Selection offsets are offsets into the paragraph
/// text, which is what highlights and memos store.
class _Body extends StatefulWidget {
  const _Body({required this.text, required this.onTap, required this.onHighlight, required this.onMemo});
  final TextSpan text;
  final ValueChanged<int> onTap;
  final ValueChanged<TextSelection> onHighlight;
  final ValueChanged<TextSelection> onMemo;

  @override
  State<_Body> createState() => _BodyState();
}

class _BodyState extends State<_Body> {
  int? _tapOffset;

  @override
  Widget build(BuildContext context) => SelectableText.rich(
    widget.text,
    onSelectionChanged: (sel, cause) {
      if (cause == SelectionChangedCause.tap && sel.isCollapsed) _tapOffset = sel.baseOffset;
    },
    onTap: () {
      if (_tapOffset != null) widget.onTap(_tapOffset!);
    },
    contextMenuBuilder: (context, editable) {
      final sel = editable.textEditingValue.selection;
      void run(void Function() f) {
        editable.hideToolbar();
        editable.userUpdateTextEditingValue(editable.textEditingValue.copyWith(selection: TextSelection.collapsed(offset: sel.start)), SelectionChangedCause.toolbar);
        f();
      }

      return _SelectionBar(
        anchors: editable.contextMenuAnchors,
        items: [
          if (!sel.isCollapsed) ...[('highlight', '형광펜', () => run(() => widget.onHighlight(sel))), ('comment', '메모', () => run(() => widget.onMemo(sel)))],
          ('close', '취소', () => run(() {})),
        ],
      );
    },
  );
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
