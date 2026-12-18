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
import 'append_script.dart';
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
      case ScriptAction.append:
        await chooseAppendSource(context, ref, s);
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
        final takes = await ref.read(takeRepositoryProvider).takesForScript(s.id);
        if (!mounted) return;
        final choice = await confirmDelete(context, takes: takes.length);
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
          constraints: const BoxConstraints(minHeight: 167),
          padding: const EdgeInsets.fromLTRB(21, 25, 18, 24),
          margin: const EdgeInsets.only(top: 4, bottom: 25),
          decoration: BoxDecoration(color: CueColors.green, borderRadius: BorderRadius.circular(CueRadius.md)),
          child: Row(children: [
            Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(s.title, style: cue(24, weight: FontWeight.w700, height: 1.48, spacing: -0.9)),
              const SizedBox(height: 12),
              Text('씬 ${s.scenes.length}개', style: cue(14, color: CueColors.flip(const Color(0xFF59664C)))),
              for (final warning in s.appendWarnings)
                Text(warning, style: cue(14, color: CueColors.error)),
              if (s.missedPages.isNotEmpty)
                Text(missedPageMessage(s.missedPages),
                    style: cue(14, color: CueColors.error)),
            ])),
            const SizedBox(width: 12),
            const Doodle('script', width: 104, height: 104),
          ]),
        ),
        _PracticeTabs(shoot: _shoot, onChanged: (v) => setState(() => _shoot = v)),
        const SizedBox(height: 9),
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
        constraints: const BoxConstraints(minHeight: 80),
        padding: const EdgeInsets.symmetric(vertical: 17),
        decoration: BoxDecoration(border: Border(bottom: BorderSide(color: CueColors.line))),
        child: Row(children: [
          SizedBox(width: 20, child: Text(two(i + 1), style: cue(13, color: CueColors.muted))),
          const SizedBox(width: 17),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(s.scenes[i].name, style: cue(15.5, weight: FontWeight.w500, height: 1.65, spacing: -0.3)),
              if (_shoot) ...[
                const SizedBox(height: 4),
                Row(children: [
                  Text('테이크 ${tk.length}개', style: cue(13, color: CueColors.muted)),
                  if (tk.any((t) => t.isBest)) const Padding(padding: EdgeInsets.only(left: 5), child: CueIcon('star', size: 13, filled: true, color: CueColors.leaf)),
                ]),
              ],
            ]),
          ),
          const SizedBox(width: 8),
          CueIcon('arrow', size: 12, color: CueColors.flip(const Color(0xFF8B9086))),
        ]),
      ),
    );
  }
}

/// Reading and shooting use the same scene list, with ink marking the mode.
class _PracticeTabs extends StatelessWidget {
  const _PracticeTabs({required this.shoot, required this.onChanged});
  final bool shoot;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) => Container(
        decoration: BoxDecoration(border: Border(bottom: BorderSide(color: CueColors.line))),
        child: Row(children: [
          for (final (v, icon, label) in [(false, 'book', '리딩'), (true, 'camera', '촬영')])
            Padding(
              padding: const EdgeInsets.only(right: 30),
              child: Semantics(
                selected: shoot == v,
                button: true,
                child: InkWell(
                  onTap: () => onChanged(v),
                  child: AnimatedContainer(
                    duration: MediaQuery.disableAnimationsOf(context) ? Duration.zero : const Duration(milliseconds: 160),
                    curve: Curves.easeOut,
                    constraints: const BoxConstraints(minWidth: 60, minHeight: 49),
                    padding: const EdgeInsets.fromLTRB(2, 0, 2, 13),
                    decoration: BoxDecoration(
                      border: Border(bottom: BorderSide(color: shoot == v ? CueColors.ink : Colors.transparent, width: 2)),
                    ),
                    child: Row(mainAxisSize: MainAxisSize.min, children: [
                      CueIcon(icon, size: 19, color: shoot == v ? CueColors.ink : CueColors.muted),
                      const SizedBox(width: 7),
                      Text(label, style: cue(16, weight: shoot == v ? FontWeight.w600 : FontWeight.w400, color: shoot == v ? CueColors.ink : CueColors.muted)),
                    ]),
                  ),
                ),
              ),
            ),
        ]),
      );
}
