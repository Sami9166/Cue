import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../import/import_queue.dart';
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
      final id = await ref.read(importQueueProvider.notifier).finish(widget.itemId);
      if (!mounted) return;
      final more = ref.read(importQueueProvider).any((x) => x.status == QueueStatus.ready);
      toast(context, '대본을 올렸어요.');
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
    final d = queueItemById(ref.watch(importQueueProvider), widget.itemId)?.draft;
    if (d == null) {
      return const Scaffold(
        appBar: CueBar(title: '씬 나누기'),
        body: Center(child: Text('대기열에 없는 파일이에요.')),
      );
    }
    final q = ref.read(importQueueProvider.notifier);
    return Scaffold(
      appBar: const CueBar(title: '씬 나누기'),
      body: SceneEditor(
        paragraphs: d.paragraphs,
        boundaries: d.boundaries,
        onChanged: (b) => q.update(widget.itemId, (d) => d.copyWith(boundaries: b)),
      ),
      bottomNavigationBar: FootBar(
        children: [
          CueButton('처음으로 되돌리기', onPressed: () => q.update(widget.itemId, (d) => d.copyWith(boundaries: d.proposal))),
          CueButton.primary('씬 ${d.boundaries.length}개로 저장', onPressed: _saving ? null : () => _save(d)),
        ],
      ),
    );
  }
}
