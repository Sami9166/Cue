import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../import/import_queue.dart';
import '../../data/providers.dart';
import '../../domain/script.dart';
import '../script/append_script.dart';
import '../../scenes/boundaries.dart';
import '../common/scene_editor.dart';
import '../common/widgets.dart';

/// Last import step: the parser's scenes, adjusted by touch, then saved.
class SceneEditScreen extends ConsumerStatefulWidget {
  const SceneEditScreen({super.key, required this.itemId});
  final String itemId;
  @override
  ConsumerState<SceneEditScreen> createState() => _SceneEditScreenState();
}

class _SceneEditScreenState extends ConsumerState<SceneEditScreen> {
  bool _saving = false;

  Future<void> _save(ImportDraft d) async {
    if (_saving) return;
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
      toast(context, target == null ? '대본을 가져왔어요.' : '씬 ${d.boundaries.length}개를 이어 붙였어요.');
      // Rebuild the stack on top of the library so system back never leaves the app.
      final router = GoRouter.of(context);
      router.go('/library');
      router.push(more ? '/import/queue' : '/script/$id');
    } catch (_) {
      if (mounted) toast(context, '저장하지 못했어요. 다시 시도해 주세요.');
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
    return Scaffold(
      appBar: const CueBar(title: '씬 나누기'),
      body: AbsorbPointer(absorbing: _saving, child: SceneEditor(
        paragraphs: d.paragraphs,
        boundaries: d.boundaries,
        onChanged: (b) => q.update(widget.itemId, (d) => d.copyWith(boundaries: b)),
      )),
      bottomNavigationBar: FootBar(
        children: [
          CueButton('처음으로 되돌리기', onPressed: () => q.update(widget.itemId, (d) => d.copyWith(boundaries: d.proposal))),
          CueButton.primary(item?.targetId == null ? '씬 ${d.boundaries.length}개로 저장' : '씬 ${d.boundaries.length}개 추가', onPressed: _saving ? null : () => _save(d)),
        ],
      ),
    );
  }
}
