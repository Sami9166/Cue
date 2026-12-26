import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:uuid/uuid.dart';

import '../../data/providers.dart';
import '../../data/queries.dart';
import '../../data/repositories.dart';
import '../../domain/script.dart';
import '../../scenes/boundaries.dart';
import '../common/coach_marks.dart';
import '../common/scene_editor.dart';
import '../common/widgets.dart';

/// "씬 다시 나누기" (design 5.3).
class ResceneScreen extends ConsumerStatefulWidget {
  const ResceneScreen({super.key, required this.scriptId});
  final String scriptId;
  @override
  ConsumerState<ResceneScreen> createState() => _ResceneScreenState();
}

class _ResceneScreenState extends ConsumerState<ResceneScreen> {
  Script? _script;
  List<Boundary> _initial = const [];
  List<Boundary> _b = const [];
  bool _saving = false;
  final _coach = CoachTargets();
  final _editor = GlobalKey<SceneEditorState>();

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final s = await ref.read(scriptRepositoryProvider).getScript(widget.scriptId);
    if (!mounted || s == null) return;
    final index = {for (var i = 0; i < s.paragraphs.length; i++) s.paragraphs[i].id: i};
    final b = [for (final sc in s.scenes) Boundary(sceneId: sc.id, name: sc.name, start: index[sc.startParagraphId]!)];
    setState(() {
      _script = s;
      _initial = b;
      _b = b;
    });
  }

  Future<void> _save() async {
    final s = _script!;
    final error = BoundaryOps.validate(_b, s.paragraphs.length);
    if (error != null) return toast(context, error.message);
    setState(() => _saving = true);
    try {
      final index = {for (var i = 0; i < s.paragraphs.length; i++) s.paragraphs[i].id: i};
      final finalBoundaries = [..._b];
      final takeMoves = <String, String>{};
      final keptIds = {for (final boundary in finalBoundaries) if (boundary.sceneId != null) boundary.sceneId!};
      for (final old in s.scenes.where((scene) => !keptIds.contains(scene.id))) {
        final start = index[old.startParagraphId]!;
        final targetIndex = finalBoundaries.lastIndexWhere((boundary) => boundary.start <= start);
        final target = finalBoundaries[targetIndex];
        if (target.sceneId == null) {
          // Keep the old id when a new boundary takes over this scene's start.
          finalBoundaries[targetIndex] = Boundary(sceneId: old.id, name: target.name, start: target.start);
        } else {
          takeMoves[old.id] = target.sceneId!;
        }
      }
      final scenes = [
        for (var i = 0; i < finalBoundaries.length; i++)
          Scene(
            id: finalBoundaries[i].sceneId ?? const Uuid().v4(),
            seq: i,
            name: finalBoundaries[i].name,
            startParagraphId: s.paragraphs[finalBoundaries[i].start].id,
          ),
      ];
      final moved = await ref.read(scriptRepositoryProvider).mergeScenes(s.id, scenes, takeMoves);
      refreshData(ref);
      if (!mounted) return;
      if (moved > 0) {
        toast(context, takeMoves.values.toSet().length > 1
            ? '씬을 합치고 테이크 $moved개를 옮겼어요.'
            : '씬을 합치고 테이크 $moved개를 앞 씬으로 옮겼어요.');
      }
      context.canPop() ? context.pop() : context.go('/script/${s.id}');
    } on RepositoryException catch (e) {
      if (mounted) toast(context, e.message);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = _script;
    if (s == null) return const Scaffold(appBar: CueBar(title: '씬 다시 나누기'), body: SizedBox.shrink());
    final screen = Scaffold(
      appBar: CueBar(title: '씬 다시 나누기', actions: [SceneCountButton(_b.length, editor: _editor, enabled: !_saving)]),
      body: SceneEditor(key: _editor, coach: _coach, paragraphs: [for (final p in s.paragraphs) p.text], boundaries: _b, onChanged: (b) => setState(() => _b = b)),
      bottomNavigationBar: FootBar(children: [
        CueButton('처음으로 되돌리기', onPressed: () => setState(() => _b = _initial)),
        CueButton.primary('저장', onPressed: _saving ? null : _save),
      ]),
    );
    return CoachMarks(targets: _coach, guide: _saving ? null : CoachGuide.scene, child: screen);
  }
}
