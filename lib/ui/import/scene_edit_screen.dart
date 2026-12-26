import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../import/import_queue.dart';
import '../../data/providers.dart';
import '../../domain/script.dart';
import '../script/append_script.dart';
import '../../scenes/boundaries.dart';
import '../common/coach_marks.dart';
import '../common/scene_editor.dart';
import '../common/widgets.dart';

/// Last import step: name, fix the extracted text and the parser's scenes by
/// touch, then save.
class SceneEditScreen extends ConsumerStatefulWidget {
  const SceneEditScreen({super.key, required this.itemId});
  final String itemId;
  @override
  ConsumerState<SceneEditScreen> createState() => _SceneEditScreenState();
}

// Leads every paragraph field. Android keyboards send nothing for backspace in
// an empty field, so its disappearance is how a backspace at the start shows up.
const _z = '\u200B';

class _SceneEditScreenState extends ConsumerState<SceneEditScreen> {
  bool _saving = false;
  final _coach = CoachTargets();
  final _editor = GlobalKey<SceneEditorState>();
  bool _busy = false;
  late final TextEditingController _title;
  final _ctrls = <TextEditingController>[];
  final _nodes = <FocusNode>[];

  /// What a split just moved out of its field. Keys already on their way when
  /// the field was cut still come with it in front.
  String _moved = '';
  Timer? _movedTimer;

  ImportDraft? get _draft => queueItemById(ref.read(importQueueProvider), widget.itemId)?.draft;

  @override
  void initState() {
    super.initState();
    final d = _draft;
    _title = TextEditingController(text: d?.title);
    if (d != null) _sync(d.paragraphs);
    if (d != null && d.boundaries.isEmpty) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        ref.read(importQueueProvider.notifier).update(widget.itemId, (d) {
          if (d.boundaries.isNotEmpty) return d;
          final scenes = proposeScenes(d.paragraphs);
          return d.copyWith(boundaries: scenes, proposal: scenes);
        });
      });
    }
  }

  @override
  void dispose() {
    _movedTimer?.cancel();
    _title.dispose();
    for (final c in _ctrls) {
      c.dispose();
    }
    for (final n in _nodes) {
      n.dispose();
    }
    super.dispose();
  }

  TextEditingController _ctrl(String text, [int at = 1]) {
    final c = TextEditingController.fromValue(TextEditingValue(text: '$_z$text', selection: TextSelection.collapsed(offset: at)));
    c.addListener(() => _onEdit(c));
    return c;
  }

  void _sync(List<String> paras) {
    final old = [..._ctrls, ..._nodes];
    _ctrls
      ..clear()
      ..addAll(paras.map(_ctrl));
    _nodes
      ..clear()
      ..addAll(paras.map((_) => FocusNode()));
    WidgetsBinding.instance.addPostFrameCallback((_) {
      for (final x in old) {
        x.dispose();
      }
    });
  }

  /// Replaces paragraph [i] with [parts] (none deletes it) in the draft and
  /// keeps the fields in step. The field being typed in must live on: moving
  /// focus to another one loses the letters typed meanwhile. So a split adds
  /// the new fields above it, and a join says which other field to [drop].
  void _replace(int i, List<String> parts, {int? drop}) {
    final d = _draft!;
    final paras = [...d.paragraphs]..replaceRange(i, i + 1, parts);
    if (parts.isEmpty) {
      final c = _ctrls.removeAt(drop ?? i), n = _nodes.removeAt(drop ?? i);
      WidgetsBinding.instance.addPostFrameCallback((_) {
        c.dispose();
        n.dispose();
      });
    } else {
      _ctrls.insertAll(i, [for (final t in parts.take(parts.length - 1)) _ctrl(t)]);
      _nodes.insertAll(i, [for (var k = 1; k < parts.length; k++) FocusNode()]);
    }
    ref.read(importQueueProvider.notifier).update(widget.itemId, (d) => d.copyWith(
          paragraphs: paras,
          boundaries: BoundaryOps.resplit(d.boundaries, i, parts.length, paras.length),
          proposal: BoundaryOps.resplit(d.proposal, i, parts.length, paras.length),
        ));
  }

  void _set(TextEditingController c, String text, int at) {
    _busy = true;
    c.value = TextEditingValue(text: '$_z$text', selection: TextSelection.collapsed(offset: at + 1));
    _busy = false;
  }

  void _onEdit(TextEditingController c) {
    final i = _ctrls.indexOf(c);
    final d = _draft;
    if (_busy || i < 0 || d == null || i >= d.paragraphs.length) return;
    final text = c.text, sel = c.selection.baseOffset;
    if (!text.contains(_z)) return _backspace(d, i, text);
    var body = text.replaceAll(_z, '');
    // Cursor in body coordinates; typing before the marker puts it back in front.
    var at = sel < 0 ? body.length : text.substring(0, sel).replaceAll(_z, '').length;
    final late = _moved.isNotEmpty && body.startsWith(_moved);
    if (late) {
      body = body.substring(_moved.length);
      at = (at - _moved.length).clamp(0, body.length);
    }
    if (late || !text.startsWith(_z) || sel == 0) _set(c, body, at);
    if (body.contains('\n')) {
      final parts = body.split('\n');
      final cut = body.lastIndexOf('\n') + 1;
      _moved = '${late ? _moved : ''}${body.substring(0, cut)}';
      _movedTimer?.cancel();
      _movedTimer = Timer(const Duration(milliseconds: 50), () => _moved = '');
      _replace(i, parts);
      return _set(c, parts.last, (at - cut).clamp(0, parts.last.length));
    }
    if (body != d.paragraphs[i]) _replace(i, [body]);
  }

  // Backspace at a paragraph's start joins it to the one above, but never
  // across a scene boundary: an empty first line of a scene is dropped instead.
  void _backspace(ImportDraft d, int i, String rest) {
    final starts = [for (final b in d.boundaries) b.start];
    if (i > 0 && !starts.contains(i)) {
      final prev = d.paragraphs[i - 1];
      _replace(i, [], drop: i - 1);
      _replace(i - 1, [prev + rest]);
      return _set(_ctrls[i - 1], prev + rest, prev.length);
    }
    final end = starts.firstWhere((s) => s > i, orElse: () => d.paragraphs.length);
    if (rest.isEmpty && i + 1 < end) {
      final next = d.paragraphs[i + 1];
      _replace(i, [], drop: i + 1);
      return _set(_ctrls[i], next, 0);
    }
    _set(_ctrls[i], rest, 0);
  }

  Future<void> _save(ImportDraft d) async {
    if (_saving) return;
    if (d.title.trim().isEmpty) return toast(context, '대본 제목을 입력해 주세요.');
    // Blank lines are fine while typing; they are not kept.
    var paras = d.paragraphs, scenes = d.boundaries, proposal = d.proposal;
    for (var i = paras.length - 1; i >= 0; i--) {
      if (paras[i].trim().isNotEmpty) continue;
      paras = [...paras]..removeAt(i);
      scenes = BoundaryOps.resplit(scenes, i, 0, paras.length);
      proposal = BoundaryOps.resplit(proposal, i, 0, paras.length);
    }
    if (paras.isEmpty) return toast(context, '본문이 비어 있어요.');
    if (scenes.length < d.boundaries.length) return toast(context, '빈 씬이 있어요.');
    if (paras.length != d.paragraphs.length) {
      ref.read(importQueueProvider.notifier).update(widget.itemId, (d) => d.copyWith(paragraphs: paras, boundaries: scenes, proposal: proposal));
      d = _draft!;
    }
    final e = BoundaryOps.validate(d.boundaries, d.paragraphs.length);
    if (e != null) return toast(context, e.message);
    setState(() => _saving = true);
    try {
      final item = queueItemById(ref.read(importQueueProvider), widget.itemId)!;
      Script? target;
      if (item.targetId case final targetId?) {
        target = await ref.read(scriptRepositoryProvider).getScript(targetId);
        if (!mounted) return;
        if (target == null) return toast(context, '이어 붙일 원래 대본을 찾을 수 없어요.');
        final ok = await confirmAppend(context, target, d.title, d.boundaries.length,
            incomplete: item.missedPages.isNotEmpty);
        if (!ok || !mounted) return;
      }
      final id = await ref.read(importQueueProvider.notifier).finish(widget.itemId, target: target);
      if (!mounted) return;
      final more = ref.read(importQueueProvider).isNotEmpty;
      if (target != null) {
        toast(context, '씬 ${d.boundaries.length}개를 이어 붙였어요.');
      } else if (more) {
        toast(context, '대본을 저장했어요.');
      }
      // Rebuild the stack on top of the library so system back never leaves the app.
      final router = GoRouter.of(context);
      router.go('/library');
      router.push(more ? '/import/queue' : '/script/$id');
    } catch (_) {
      if (mounted) toast(context, '대본을 저장하지 못했어요.');
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final item = queueItemById(ref.watch(importQueueProvider), widget.itemId);
    final d = item?.draft;
    if (d == null) {
      return const Scaffold(
        appBar: CueBar(title: '씬 나누기'),
        body: Center(child: Text('파일을 찾을 수 없어요. 다시 선택해 주세요.')),
      );
    }
    final q = ref.read(importQueueProvider.notifier);
    if (_ctrls.length != d.paragraphs.length) _sync(d.paragraphs);
    final screen = Scaffold(
      appBar: CueBar(title: '씬 나누기', actions: [SceneCountButton(d.boundaries.length, editor: _editor, enabled: !_saving)]),
      body: AbsorbPointer(absorbing: _saving, child: SceneEditor(
        key: _editor,
        coach: _coach,
        paragraphs: d.paragraphs,
        boundaries: d.boundaries,
        onChanged: (b) => q.update(widget.itemId, (d) => d.copyWith(boundaries: b)),
        keys: [for (final c in _ctrls) ObjectKey(c)],
        paragraph: (i) => TextField(
          controller: _ctrls[i],
          focusNode: _nodes[i],
          maxLines: null,
          style: SceneEditor.textStyle,
          decoration: const InputDecoration.collapsed(hintText: null),
        ),
        header: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          for (final warning in item!.sourceWarnings) Text(warning),
          if (item.missedPages.isNotEmpty) Text(missedPageMessage(item.missedPages)),
          CueField(
            label: '대본 제목',
            controller: _title,
            fieldKey: const Key('draftTitle'),
            onChanged: (v) => q.update(widget.itemId, (d) => d.copyWith(title: v.trim())),
          ),
        ]),
      )),
      bottomNavigationBar: FootBar(
        children: [
          CueButton('처음으로 되돌리기', onPressed: () => q.update(widget.itemId, (d) => d.copyWith(boundaries: d.proposal))),
          CueButton.primary(item.targetId == null ? '저장' : '이어 붙이기', onPressed: _saving ? null : () => _save(d)),
        ],
      ),
    );
    return CoachMarks(
      targets: _coach,
      guide: d.boundaries.isEmpty || _saving ? null : CoachGuide.scene,
      child: screen,
    );
  }
}
