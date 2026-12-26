import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';

import '../../app/theme.dart';
import '../../scenes/boundaries.dart';
import 'coach_marks.dart';
import 'marker.dart';
import 'widgets.dart';

/// Dashed scene boundaries between paragraphs (design 5.3). Used by import and
/// by "씬 다시 나누기".
class SceneEditor extends StatefulWidget {
  const SceneEditor({super.key, required this.paragraphs, required this.boundaries, required this.onChanged, this.header, this.paragraph, this.keys, this.coach});
  final CoachTargets? coach;
  final List<String> paragraphs;
  final List<Boundary> boundaries;
  final ValueChanged<List<Boundary>> onChanged;
  final Widget? header;
  /// Import only: an editable field in place of each paragraph's text.
  final Widget Function(int i)? paragraph;
  /// One per paragraph, so rows (and their focus) follow inserts and deletes.
  final List<Key>? keys;

  static TextStyle get textStyle => cue(13.5, height: 1.65, color: CueColors.flip(const Color(0xFF3B3E39)));

  @override
  State<SceneEditor> createState() => SceneEditorState();
}

class SceneEditorState extends State<SceneEditor> {
  CoachTargets? get coach => widget.coach;
  List<String> get paragraphs => widget.paragraphs;
  List<Boundary> get boundaries => widget.boundaries;
  Widget Function(int i)? get paragraph => widget.paragraph;
  List<Key>? get keys => widget.keys;

  final _scroll = ScrollController();
  final _above = GlobalKey(), _below = GlobalKey();
  static const _belowBox = ValueKey('below');

  /// The paragraph at scroll offset 0. The ones before it are laid out upwards
  /// from there, so a jump does not have to build everything in between.
  int _anchor = 0;

  /// First paragraph of the scene just jumped to, marked for a moment.
  int? _landed;
  Timer? _landedTimer;

  int _sceneAt(int paragraph) {
    final k = boundaries.lastIndexWhere((b) => b.start <= paragraph);
    return k < 0 ? 0 : k;
  }

  /// The scene at the top of the screen.
  int get _currentScene {
    if (!_scroll.hasClients) return 0;
    // A little below the edge, past the last lines of the scene before.
    final at = _scroll.offset + 40;
    final below = at >= 0;
    final list = (below ? _below : _above).currentContext?.findRenderObject();
    if (list is! RenderSliverMultiBoxAdaptor) return _sceneAt(_anchor);
    final offset = at.abs();
    var row = 0;
    for (var child = list.firstChild; child != null; child = list.childAfter(child)) {
      if (list.childScrollOffset(child)! > offset) break;
      row = list.indexOf(child);
    }
    return _sceneAt(below ? _anchor + row - (_anchor == 0 ? 1 : 0) : _anchor - 1 - row);
  }

  Future<void> pickScene() async {
    // A focused paragraph would pull the page back to itself afterwards.
    FocusManager.instance.primaryFocus?.unfocus();
    final current = _currentScene;
    final k = await showCueSheet<int>(context, (_) => _ScenePicker([for (final b in boundaries) b.name], current));
    if (k == null || !mounted || k >= boundaries.length) return;
    setState(() {
      _anchor = boundaries[k].start;
      _landed = _anchor;
    });
    _scroll.jumpTo(0);
    _landedTimer?.cancel();
    _landedTimer = Timer(const Duration(milliseconds: 1600), () {
      if (mounted) setState(() => _landed = null);
    });
  }

  /// The open undo toast, and the boundaries it undoes.
  ScaffoldFeatureController<SnackBar, SnackBarClosedReason>? _undo;
  List<Boundary>? _undoable;

  /// With [done], the change is announced in a toast that can undo it.
  void _apply(BuildContext context, BoundaryResult r, {String? done}) {
    switch (r) {
      case BoundaryOk(boundaries: final next):
        final before = boundaries;
        _undoable = done == null ? null : next;
        widget.onChanged(next);
        if (done == null) return;
        final bar = actionToast(context, done, '실행 취소', () {
          if (mounted && identical(_undoable, next)) widget.onChanged(before);
        });
        _undo = bar;
        bar.closed.then((_) {
          if (identical(_undo, bar)) _undo = null;
        });
      case BoundaryFail(:final error):
        toast(context, error.message);
    }
  }

  void _closeUndo() {
    final bar = _undo;
    _undo = null;
    _undoable = null;
    // Not during a build or a dispose.
    if (bar != null) WidgetsBinding.instance.addPostFrameCallback((_) => bar.close());
  }

  @override
  void didUpdateWidget(SceneEditor old) {
    super.didUpdateWidget(old);
    // Anything changed since, typing included, would be lost by an undo.
    if (_undo != null && !identical(boundaries, _undoable)) _closeUndo();
    // Stay on the same paragraph when ones above it are split or joined.
    // A split paragraph's key goes to its last part, so the anchor follows the
    // key before it: its own first part has to stay at the top.
    if (_anchor > 0 && old.keys != null && keys != null && _anchor < old.keys!.length) {
      final before = keys!.indexOf(old.keys![_anchor - 1]), own = keys!.indexOf(old.keys![_anchor]);
      if (before >= 0) {
        _anchor = before + 1;
      } else if (own > 0) {
        _anchor = own;
      }
    }
    if (_anchor >= paragraphs.length) _anchor = paragraphs.isEmpty ? 0 : paragraphs.length - 1;
  }

  @override
  void dispose() {
    _closeUndo();
    _landedTimer?.cancel();
    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final starts = {for (var k = 0; k < boundaries.length; k++) boundaries[k].start: k};
    var firstGap = 1;
    while (starts.containsKey(firstGap)) {
      firstGap++;
    }
    Widget row(BuildContext context, int i) {
      if (i < 0) return widget.header ?? const SizedBox.shrink();
      final k = starts[i];
      return Column(key: keys?[i], crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        if (k != null) _boundaryRow(context, k) else if (i > 0) _gap(context, i, i == firstGap),
        Padding(
          key: i == 0 && paragraph != null ? (coach?[CoachPoint.edit]) : null,
          padding: const EdgeInsets.symmetric(vertical: 3),
          child: paragraph?.call(i) ?? Text(paragraphs[i], style: SceneEditor.textStyle),
        ),
      ]);
    }

    // The header counts as paragraph -1 and goes with whatever is at the top.
    final first = _anchor == 0 ? -1 : _anchor;
    return CustomScrollView(
      controller: _scroll,
      center: _belowBox,
      slivers: [
        SliverPadding(
          padding: EdgeInsets.fromLTRB(22, first < 0 ? 0 : 8, 22, 0),
          sliver: SliverList.builder(
            key: _above,
            itemCount: first < 0 ? 0 : first + 1,
            findChildIndexCallback: keys == null ? null : (key) {
              final i = keys!.indexOf(key);
              return i < 0 || i >= first ? null : first - 1 - i;
            },
            itemBuilder: (context, n) => row(context, first - 1 - n),
          ),
        ),
        SliverPadding(
          key: _belowBox,
          padding: EdgeInsets.fromLTRB(22, first < 0 ? 8 : 0, 22, 24),
          sliver: SliverList.builder(
            key: _below,
            itemCount: paragraphs.length - first,
            findChildIndexCallback: keys == null ? null : (key) {
              final i = keys!.indexOf(key);
              return i < first || i < 0 ? null : i - first;
            },
            itemBuilder: (context, n) => row(context, first + n),
          ),
        ),
      ],
    );
  }

  // .boundary: dashed rule, scene number badge, name, move/delete.
  Widget _boundaryRow(BuildContext context, int k) {
    final b = boundaries[k];
    final n = paragraphs.length;
    final landed = b.start == _landed;
    final canUp = k > 0 && b.start - 1 > boundaries[k - 1].start;
    final canDown = k > 0 && b.start + 1 < (k + 1 < boundaries.length ? boundaries[k + 1].start : n);
    return Padding(
      padding: EdgeInsets.only(top: k == 0 ? 4 : 10, bottom: 6),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        if (k > 0) const Padding(padding: EdgeInsets.only(bottom: 10), child: DashedRule()),
        Row(children: [
          AnimatedContainer(
            duration: _fade,
            padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 4),
            decoration: BoxDecoration(color: landed ? CueColors.lime : CueColors.green, borderRadius: BorderRadius.circular(6)),
            child: Text(
              '씬 ${_two(k + 1)}',
              style: cue(12, weight: FontWeight.w600, color: landed ? CueColors.onLime : CueColors.deepGreen),
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: InkWell(
              onTap: () async {
                final v = await promptText(context, title: '씬 이름', initial: b.name);
                if (v != null && context.mounted) _apply(context, BoundaryOps.rename(boundaries, k, v));
              },
              child: ConstrainedBox(
                constraints: const BoxConstraints(minHeight: 36),
                child: Row(children: [
                  Flexible(
                    child: TweenAnimationBuilder<Color?>(
                      tween: ColorTween(end: CueColors.limeSoft.withValues(alpha: landed ? 1 : 0)),
                      duration: _fade,
                      builder: (_, color, child) => MarkedLine(color: color, child: child!),
                      child: Text(b.name, overflow: TextOverflow.ellipsis, style: cue(15, weight: FontWeight.w600)),
                    ),
                  ),
                  const SizedBox(width: 5),
                  CueIcon('edit', size: 14, color: CueColors.muted),
                ]),
              ),
            ),
          ),
          if (k > 0) ...[
            CueIconButton('up', tooltip: '시작 위치 위로', size: 17, extent: 48, onPressed: canUp ? () => _apply(context, BoundaryOps.move(boundaries, k, -1, n)) : null),
            CueIconButton('down', tooltip: '시작 위치 아래로', size: 17, extent: 48, onPressed: canDown ? () => _apply(context, BoundaryOps.move(boundaries, k, 1, n)) : null),
            CueIconButton('close', key: k == 1 ? (coach?[CoachPoint.merge]) : null, tooltip: '위 씬과 합치기', size: 17, extent: 48, onPressed: () => _apply(context, BoundaryOps.remove(boundaries, k), done: '씬을 합쳤어요.')),
          ],
        ]),
      ]),
    );
  }

  // .gap: tap between paragraphs to start a new scene there.
  Widget _gap(BuildContext context, int i, bool first) => Semantics(
        key: first ? (coach?[CoachPoint.split]) : null,
        button: true,
        label: '여기서 씬 나누기',
        child: _Gap(onTap: () => _apply(context, BoundaryOps.add(boundaries, i, paragraphs.length), done: '씬을 나눴어요.')),
      );
}

const _fade = Duration(milliseconds: 300);
String _two(int n) => n.toString().padLeft(2, '0');

/// "씬 32개" in the bar. Opens the scene list of [editor].
class SceneCountButton extends StatelessWidget {
  const SceneCountButton(this.count, {super.key, required this.editor, this.enabled = true});
  final int count;
  final GlobalKey<SceneEditorState> editor;
  final bool enabled;
  @override
  Widget build(BuildContext context) {
    final label = Text('씬 $count개', style: cue(14, weight: FontWeight.w500));
    if (count < 2) return Padding(padding: const EdgeInsets.symmetric(horizontal: 10), child: label);
    return Semantics(
      button: true,
      hint: '씬 선택',
      child: InkWell(
        onTap: enabled ? () => editor.currentState?.pickScene() : null,
        borderRadius: BorderRadius.circular(CueRadius.sm),
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 48),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10),
            child: Row(mainAxisSize: MainAxisSize.min, children: [label, const SizedBox(width: 4), const CueIcon('down', size: 16)]),
          ),
        ),
      ),
    );
  }
}

/// Pops with the index of the picked scene.
class _ScenePicker extends StatefulWidget {
  const _ScenePicker(this.names, this.current);
  final List<String> names;
  final int current;
  @override
  State<_ScenePicker> createState() => _ScenePickerState();
}

class _ScenePickerState extends State<_ScenePicker> {
  static const _row = 52.0;
  final _search = TextEditingController();
  // Two scenes of context above the current one.
  late final _scroll = ScrollController(initialScrollOffset: (widget.current - 2).clamp(0, widget.names.length) * _row);

  @override
  void dispose() {
    _search.dispose();
    _scroll.dispose();
    super.dispose();
  }

  List<int> get _found {
    final text = _search.text.trim().toLowerCase();
    final number = int.tryParse(RegExp(r'^(?:씬\s*)?(\d+)$').firstMatch(text)?.group(1) ?? '');
    return [
      for (final (i, name) in widget.names.indexed)
        if (text.isEmpty || i + 1 == number || name.toLowerCase().contains(text)) i,
    ];
  }

  @override
  Widget build(BuildContext context) {
    final found = _found;
    final searchable = widget.names.length >= 10;
    final media = MediaQuery.of(context);
    // Searching keeps the height, so the field stays under the finger.
    final room = (media.size.height - media.viewInsets.bottom - media.padding.vertical) * .85 - 130;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        const SheetTitle('씬 선택'),
        if (searchable)
          CueSearchField(
            controller: _search,
            hint: '씬 이름이나 번호 검색',
            onChanged: (_) => setState(() {
              if (_scroll.hasClients) _scroll.jumpTo(0);
            }),
          ),
        SizedBox(
          height: (widget.names.length * _row).clamp(_row, room < _row * 2 ? _row * 2 : room),
          child: Stack(alignment: Alignment.topCenter, children: [
            ListView.builder(
              controller: _scroll,
              padding: EdgeInsets.zero,
              keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
              itemExtent: _row,
              itemCount: found.length,
              itemBuilder: (context, n) => _option(context, found[n]),
            ),
            if (found.isEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 40),
                child: Text('검색 결과가 없어요.', style: cue(14, color: CueColors.muted)),
              ),
          ]),
        ),
      ],
    );
  }

  Widget _option(BuildContext context, int i) {
    final on = i == widget.current;
    final name = Text(
      widget.names[i],
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: cue(15, weight: on ? FontWeight.w600 : FontWeight.w500),
    );
    return Semantics(
      button: true,
      selected: on,
      child: InkWell(
        onTap: () => Navigator.pop(context, i),
        child: DecoratedBox(
          decoration: BoxDecoration(border: Border(bottom: BorderSide(color: CueColors.line))),
          child: Row(children: [
            SizedBox(width: 38, child: Text(_two(i + 1), style: cue(14, color: CueColors.muted))),
            Flexible(child: on ? MarkedLine(child: name) : name),
          ]),
        ),
      ),
    );
  }
}

class _Gap extends StatefulWidget {
  const _Gap({required this.onTap});
  final VoidCallback onTap;
  @override
  State<_Gap> createState() => _GapState();
}

class _GapState extends State<_Gap> {
  bool _pressed = false;
  @override
  Widget build(BuildContext context) => InkWell(
        onTap: widget.onTap,
        highlightColor: Colors.transparent,
        splashColor: Colors.transparent,
        onHighlightChanged: (v) => setState(() => _pressed = v),
        child: SizedBox(
          height: 36,
          child: Center(child: Container(height: _pressed ? 3 : 1, color: _pressed ? CueColors.lime : CueColors.line)),
        ),
      );
}
