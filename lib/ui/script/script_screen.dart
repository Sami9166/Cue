import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../app/theme.dart';
import '../../data/providers.dart';
import '../../data/queries.dart';
import '../../data/repositories.dart';
import '../../domain/script.dart';
import '../../data/list_pages.dart';
import '../common/paged_list.dart';
import '../../data/trash.dart';
import '../common/trash_screen.dart';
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

  Future<void> _openScene(
    ScriptInfo s,
    String sceneId,
    int i, {
    bool shoot = false,
  }) async {
    await ref.read(scriptRepositoryProvider).markOpened(s.id, sceneId);
    refreshData(ref);
    if (!mounted) return;
    await context.push(
      shoot ? '/script/${s.id}/takes/$i' : '/script/${s.id}/read/$i',
    );
    // Reading may have moved on to another scene.
    if (mounted) ref.invalidate(scriptInfoProvider(s.id));
  }

  Future<void> _menu(ScriptInfo s) async {
    final action = await showScriptMenu(context, s.title);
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
        final target = await repo.getScript(s.id);
        if (mounted && target != null)
          await chooseAppendSource(context, ref, target);
      case ScriptAction.rescene:
        context.push('/script/${s.id}/rescene');
      case ScriptAction.export:
        final v = await promptText(
          context,
          title: '파일 이름',
          initial: '${s.title}.txt',
        );
        if (v == null || !mounted) return;
        try {
          final script = await repo.getScript(s.id);
          if (script == null) throw StateError('Missing script');
          if (await saveScriptText(script, exportFileName(v)) && mounted)
            toast(context, '텍스트로 내보냈어요.');
        } on FormatException catch (e) {
          if (mounted) toast(context, e.message);
        } catch (_) {
          if (mounted) toast(context, '대본을 내보내지 못했어요.');
        }
      case ScriptAction.delete:
        final takeCount = s.takes;
        final details = switch (takeCount) {
          0 => '대본에 쓴 메모도 함께 옮겨요.',
          _ => '메모와 테이크 $takeCount개도 함께 옮겨요.\n영상은 갤러리에 남아요.',
        };
        if (await moveToTrash(
              context,
              ref,
              TrashKind.script,
              s.id,
              details: details,
            ) &&
            mounted) {
          context.go('/library');
        }
    }
  }

  @override
  Widget build(BuildContext context) {
    final async = ref.watch(scriptInfoProvider(widget.scriptId));
    final s = async.value;
    if (s == null) {
      return Scaffold(
        appBar: const CueBar(title: ''),
        body: Center(
          child: async.isLoading
              ? const SizedBox.shrink()
              : Text('대본을 찾을 수 없어요.', style: cue(14, color: CueColors.muted)),
        ),
      );
    }
    final store = ref.watch(listsProvider);
    return Scaffold(
      appBar: CueBar(
        title: '',
        actions: [
          CueIconButton('more', tooltip: '대본 메뉴', onPressed: () => _menu(s)),
        ],
      ),
      body: PagedList<SceneRow>(
        revision: (store, s.id, _shoot),
        count: s.scenes,
        load: (offset) => store.scenes(s.id, offset, shoot: _shoot),
        row: (scene, _) => _sceneRow(s, scene),
        padding: const EdgeInsets.fromLTRB(22, 4, 22, 24),
        header: [
          // .summary
          Container(
            constraints: const BoxConstraints(minHeight: 167),
            padding: EdgeInsets.fromLTRB(
              21,
              25,
              18,
              s.scenes > 1 && s.last != null ? 10 : 24,
            ),
            margin: const EdgeInsets.only(top: 4, bottom: 25),
            decoration: BoxDecoration(
              color: CueColors.green,
              borderRadius: BorderRadius.circular(CueRadius.md),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            s.title,
                            style: cue(
                              24,
                              weight: FontWeight.w700,
                              height: 1.48,
                              spacing: -0.9,
                            ),
                          ),
                          const SizedBox(height: 12),
                          Text(
                            '씬 ${s.scenes}개',
                            style: cue(
                              14,
                              color: CueColors.flip(const Color(0xFF59664C)),
                            ),
                          ),
                          for (final warning in s.appendWarnings)
                            Text(
                              warning,
                              style: cue(14, color: CueColors.error),
                            ),
                          if (s.missedPages.isNotEmpty)
                            Text(
                              missedPageMessage(s.missedPages),
                              style: cue(14, color: CueColors.error),
                            ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 12),
                    const Doodle('script', width: 104, height: 104),
                  ],
                ),
                if (s.scenes > 1)
                  if (s.last case final last?) _resume(s, last),
              ],
            ),
          ),
          _PracticeTabs(
            shoot: _shoot,
            onChanged: (v) => setState(() => _shoot = v),
          ),
          const SizedBox(height: 9),
        ],
      ),
    );
  }

  Widget _resume(ScriptInfo s, ({String id, String name, int index}) last) =>
      Semantics(
        container: true,
        button: true,
        child: InkWell(
          onTap: () => _openScene(s, last.id, last.index),
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 48),
            child: Row(
              children: [
                Text(
                  '이어읽기',
                  style: cue(
                    14.5,
                    weight: FontWeight.w600,
                    color: CueColors.deepGreen,
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    '${two(last.index + 1)} ${last.name}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: cue(14.5),
                  ),
                ),
                const SizedBox(width: 8),
                CueIcon('arrow', size: 12, color: CueColors.deepGreen),
              ],
            ),
          ),
        ),
      );

  Widget _sceneRow(ScriptInfo s, SceneRow scene) {
    final i = scene.index;
    final last = !_shoot && s.scenes > 1 && scene.id == s.last?.id;
    final row = InkWell(
      onTap: () => _openScene(s, scene.id, i, shoot: _shoot),
      child: Container(
        constraints: const BoxConstraints(minHeight: 80),
        padding: const EdgeInsets.symmetric(vertical: 17),
        decoration: BoxDecoration(
          border: Border(bottom: BorderSide(color: CueColors.line)),
        ),
        child: Row(
          children: [
            SizedBox(
              width: s.scenes >= 100 ? 32 : 20,
              child: Text(
                two(i + 1),
                semanticsLabel: last ? '${two(i + 1)}, 읽던 씬' : null,
                style: cue(
                  13,
                  weight: last ? FontWeight.w600 : FontWeight.w400,
                  color: last ? CueColors.ink : CueColors.muted,
                ),
              ),
            ),
            const SizedBox(width: 17),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    scene.name,
                    style: cue(
                      15.5,
                      weight: last ? FontWeight.w700 : FontWeight.w500,
                      height: 1.65,
                      spacing: -0.3,
                    ),
                  ),
                  if (_shoot) ...[
                    const SizedBox(height: 4),
                    Row(
                      children: [
                        Text(
                          '테이크 ${scene.takes}개',
                          style: cue(13, color: CueColors.muted),
                        ),
                        if (scene.best)
                          const Padding(
                            padding: EdgeInsets.only(left: 5),
                            child: CueIcon(
                              'star',
                              size: 13,
                              filled: true,
                              color: CueColors.leaf,
                            ),
                          ),
                      ],
                    ),
                  ],
                ],
              ),
            ),
            const SizedBox(width: 8),
            CueIcon(
              'arrow',
              size: 12,
              color: CueColors.flip(const Color(0xFF8B9086)),
            ),
          ],
        ),
      ),
    );
    if (!last) return row;
    return Stack(
      clipBehavior: Clip.none,
      children: [
        row,
        Positioned(
          left: -11,
          top: 22,
          bottom: 22,
          child: Container(
            width: 4,
            decoration: BoxDecoration(
              color: CueColors.lime,
              borderRadius: BorderRadius.circular(2),
            ),
          ),
        ),
      ],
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
    decoration: BoxDecoration(
      border: Border(bottom: BorderSide(color: CueColors.line)),
    ),
    child: Row(
      children: [
        for (final (v, icon, label) in [
          (false, 'book', '리딩'),
          (true, 'camera', '촬영'),
        ])
          Padding(
            padding: const EdgeInsets.only(right: 30),
            child: Semantics(
              selected: shoot == v,
              button: true,
              child: InkWell(
                onTap: () => onChanged(v),
                child: AnimatedContainer(
                  duration: MediaQuery.disableAnimationsOf(context)
                      ? Duration.zero
                      : const Duration(milliseconds: 160),
                  curve: Curves.easeOut,
                  constraints: const BoxConstraints(
                    minWidth: 60,
                    minHeight: 49,
                  ),
                  padding: const EdgeInsets.fromLTRB(2, 0, 2, 13),
                  decoration: BoxDecoration(
                    border: Border(
                      bottom: BorderSide(
                        color: shoot == v ? CueColors.ink : Colors.transparent,
                        width: 2,
                      ),
                    ),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      CueIcon(
                        icon,
                        size: 19,
                        color: shoot == v ? CueColors.ink : CueColors.muted,
                      ),
                      const SizedBox(width: 7),
                      Text(
                        label,
                        style: cue(
                          16,
                          weight: shoot == v
                              ? FontWeight.w600
                              : FontWeight.w400,
                          color: shoot == v ? CueColors.ink : CueColors.muted,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
      ],
    ),
  );
}
