import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../app/theme.dart';
import '../../data/providers.dart';
import '../../data/queries.dart';
import '../../data/repositories.dart';
import '../../domain/script.dart';
import '../../domain/take.dart';
import '../../media/cue_media.dart';
import '../common/widgets.dart';
import 'export_txt.dart';
import 'script_menu.dart';

String two(int n) => n.toString().padLeft(2, '0');

class ScriptScreen extends ConsumerStatefulWidget {
  const ScriptScreen({super.key, required this.scriptId});
  final String scriptId;
  @override
  ConsumerState<ScriptScreen> createState() => _ScriptScreenState();
}

class _ScriptScreenState extends ConsumerState<ScriptScreen> {
  bool _shoot = false;

  Future<void> _openScene(Script s, int i) async {
    await ref.read(scriptRepositoryProvider).markOpened(s.id, s.scenes[i].id);
    refreshData(ref);
    if (mounted) context.push(_shoot ? '/script/${s.id}/takes/$i' : '/script/${s.id}/read/$i');
  }

  Future<void> _menu(Script s) async {
    final action = await showScriptMenu(context, s);
    if (action == null || !mounted) return;
    final repo = ref.read(scriptRepositoryProvider);
    switch (action) {
      case ScriptAction.rename:
        final v = await promptText(context, title: '대본 이름', initial: s.title);
        if (v == null) return;
        try {
          await repo.renameScript(s.id, v);
          refreshData(ref);
        } on RepositoryException catch (e) {
          if (mounted) toast(context, e.message);
        }
      case ScriptAction.rescene:
        context.push('/script/${s.id}/rescene');
      case ScriptAction.export:
        final v = await promptText(context, title: '파일 이름', initial: '${s.title}.txt');
        if (v == null || !mounted) return;
        try {
          if (await saveScriptText(s, exportFileName(v)) && mounted) toast(context, '텍스트로 내보냈어요.');
        } on FormatException catch (e) {
          if (mounted) toast(context, e.message);
        } catch (_) {
          if (mounted) toast(context, '내보내지 못했어요. 다시 시도해 주세요.');
        }
      case ScriptAction.delete:
        final ann = ref.read(annotationRepositoryProvider);
        final memos = (await ann.memosFor(s.id)).length;
        final highlights = (await ann.highlightsFor(s.id)).length;
        final takes = await ref.read(takeRepositoryProvider).takesForScript(s.id);
        if (!mounted) return;
        final choice = await confirmDelete(context, s, memos: memos, highlights: highlights, takes: takes.length);
        if (choice == null) return;
        var keptVideos = false;
        if (choice.deleteVideos) {
          try {
            keptVideos = !await ref.read(cueMediaProvider).delete([for (final t in takes) t.mediaUri]);
          } on MediaException {
            keptVideos = true;
          }
        }
        await repo.deleteScript(s.id);
        refreshData(ref);
        if (!mounted) return;
        if (keptVideos) toast(context, '대본은 지웠어요. 갤러리 영상은 그대로 있어요.');
        context.go('/library');
    }
  }

  @override
  Widget build(BuildContext context) {
    final async = ref.watch(scriptProvider(widget.scriptId));
    final s = async.value;
    if (s == null) {
      return Scaffold(
        appBar: const CueBar(title: ''),
        body: Center(child: async.isLoading ? const SizedBox.shrink() : Text('대본을 찾을 수 없어요.', style: cue(14, color: CueColors.muted))),
      );
    }
    final takes = ref.watch(scriptTakesProvider(s.id)).value ?? const <Take>[];
    return Scaffold(
      appBar: CueBar(title: '', actions: [CueIconButton('more', tooltip: '대본 메뉴', onPressed: () => _menu(s))]),
      body: ListView(padding: const EdgeInsets.fromLTRB(22, 4, 22, 24), children: [
        // .summary
        Container(
          padding: const EdgeInsets.all(18),
          margin: const EdgeInsets.only(bottom: 16),
          decoration: BoxDecoration(color: CueColors.green, borderRadius: BorderRadius.circular(CueRadius.md)),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(s.title, style: cue(22, weight: FontWeight.w700, height: 1.35, spacing: -0.9)),
            const SizedBox(height: 8),
            Text('씬 ${s.scenes.length}개', style: cue(13.5, color: const Color(0xFF4B5A40))),
          ]),
        ),
        _Seg(shoot: _shoot, onChanged: (v) => setState(() => _shoot = v)),
        const SizedBox(height: 6),
        for (var i = 0; i < s.scenes.length; i++) _sceneRow(s, i, takes),
      ]),
    );
  }

  Widget _sceneRow(Script s, int i, List<Take> takes) {
    final tk = takes.where((t) => t.sceneId == s.scenes[i].id);
    // Shooting shows the take count, ★ when one is best. Reading shows the name only.
    return InkWell(
      onTap: () => _openScene(s, i),
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 15),
        decoration: const BoxDecoration(border: Border(bottom: BorderSide(color: CueColors.line))),
        child: Row(children: [
          SizedBox(width: 24, child: Text(two(i + 1), style: cue(12, weight: FontWeight.w600, color: CueColors.muted))),
          const SizedBox(width: 13),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(s.scenes[i].name, style: cue(15.5, weight: FontWeight.w500)),
              if (_shoot) ...[
                const SizedBox(height: 4),
                Row(children: [
                  Text('테이크 ${tk.length}개', style: cue(13, color: CueColors.muted)),
                  if (tk.any((t) => t.isBest)) const Padding(padding: EdgeInsets.only(left: 5), child: CueIcon('star', size: 13, filled: true, color: CueColors.leaf)),
                ]),
              ],
            ]),
          ),
          const CueIcon('arrow', size: 12),
        ]),
      ),
    );
  }
}

/// `.seg`: 리딩 연습 / 촬영 연습.
class _Seg extends StatelessWidget {
  const _Seg({required this.shoot, required this.onChanged});
  final bool shoot;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.all(4),
        decoration: BoxDecoration(color: CueColors.seg, borderRadius: BorderRadius.circular(CueRadius.md)),
        child: Row(children: [
          for (final (v, icon, label) in [(false, 'book', '리딩'), (true, 'camera', '촬영')])
            Expanded(
              child: Semantics(
                selected: shoot == v,
                button: true,
                child: GestureDetector(
                  onTap: () => onChanged(v),
                  child: AnimatedContainer(
                    duration: const Duration(milliseconds: 160),
                    curve: Curves.easeOut,
                    height: 42,
                    decoration: BoxDecoration(
                      color: shoot == v ? Colors.white : Colors.transparent,
                      borderRadius: BorderRadius.circular(9),
                      boxShadow: shoot == v ? const [BoxShadow(color: Color(0x1A000000), blurRadius: 3, offset: Offset(0, 1))] : null,
                    ),
                    child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
                      CueIcon(icon, size: 18, color: shoot == v ? CueColors.ink : CueColors.muted),
                      const SizedBox(width: 6),
                      Text(label, style: cue(14.5, weight: shoot == v ? FontWeight.w600 : FontWeight.w400, color: shoot == v ? CueColors.ink : CueColors.muted)),
                    ]),
                  ),
                ),
              ),
            ),
        ]),
      );
}
