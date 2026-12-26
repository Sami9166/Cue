import 'package:flutter/material.dart';

import '../../app/theme.dart';
import '../../scenes/boundaries.dart';
import 'coach_marks.dart';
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
  State<SceneEditor> createState() => _SceneEditorState();
}

class _SceneEditorState extends State<SceneEditor> {
  CoachTargets? get coach => widget.coach;
  List<String> get paragraphs => widget.paragraphs;
  List<Boundary> get boundaries => widget.boundaries;
  Widget Function(int i)? get paragraph => widget.paragraph;
  List<Key>? get keys => widget.keys;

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
  }

  @override
  void dispose() {
    _closeUndo();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final starts = {for (var k = 0; k < boundaries.length; k++) boundaries[k].start: k};
    var firstGap = 1;
    while (starts.containsKey(firstGap)) {
      firstGap++;
    }
    return ListView.builder(
      padding: const EdgeInsets.fromLTRB(22, 8, 22, 24),
      itemCount: paragraphs.length + 1,
      findChildIndexCallback: keys == null ? null : (key) {
        final i = keys!.indexOf(key);
        return i < 0 ? null : i + 1;
      },
      itemBuilder: (context, row) {
        if (row == 0) return widget.header ?? const SizedBox.shrink();
        final i = row - 1;
        final k = starts[i];
        return Column(key: keys?[i], crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          if (k != null) _boundaryRow(context, k) else if (i > 0) _gap(context, i, i == firstGap),
          Padding(
            key: i == 0 && paragraph != null ? (coach?[CoachPoint.edit]) : null,
            padding: const EdgeInsets.symmetric(vertical: 3),
            child: paragraph?.call(i) ?? Text(paragraphs[i], style: SceneEditor.textStyle),
          ),
        ]);
      },
    );
  }

  // .boundary: dashed rule, scene number badge, name, move/delete.
  Widget _boundaryRow(BuildContext context, int k) {
    final b = boundaries[k];
    final n = paragraphs.length;
    final canUp = k > 0 && b.start - 1 > boundaries[k - 1].start;
    final canDown = k > 0 && b.start + 1 < (k + 1 < boundaries.length ? boundaries[k + 1].start : n);
    return Padding(
      padding: EdgeInsets.only(top: k == 0 ? 4 : 10, bottom: 6),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        if (k > 0) const Padding(padding: EdgeInsets.only(bottom: 10), child: DashedRule()),
        Row(children: [
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 4),
            decoration: BoxDecoration(color: CueColors.green, borderRadius: BorderRadius.circular(6)),
            child: Text('씬 ${(k + 1).toString().padLeft(2, '0')}', style: cue(11, weight: FontWeight.w600, color: CueColors.deepGreen)),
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
                  Flexible(child: Text(b.name, overflow: TextOverflow.ellipsis, style: cue(15, weight: FontWeight.w600))),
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
