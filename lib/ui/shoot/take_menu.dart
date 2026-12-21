import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../data/providers.dart';
import '../../data/queries.dart';
import '../../media/cue_media.dart';
import '../common/widgets.dart';
import '../script/script_screen.dart' show two;

Future<void> showTakeMenu(
  BuildContext context,
  WidgetRef ref,
  TakeRecord t,
) async {
  final imported = isImportedVideo(t.take.mediaUri);
  final linked = t.take.scriptId != null;
  final action = await showCueSheet<String>(
    context,
    (sheet) => Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        SheetOption(
          '테이크 수정',
          last: !imported,
          onTap: () => Navigator.pop(sheet, 'rename'),
        ),
        if (imported)
          SheetOption(
            linked ? '대본 변경' : '대본 연결',
            last: !linked,
            onTap: () => Navigator.pop(sheet, 'link'),
          ),
        if (linked && imported)
          SheetOption(
            '연결 해제',
            last: true,
            onTap: () => Navigator.pop(sheet, 'unlink'),
          ),
      ],
    ),
  );
  if (!context.mounted || action == null) return;
  try {
    final repo = ref.read(takeRepositoryProvider);
    if (action == 'rename') {
      final name = await promptText(
        context,
        title: '테이크 수정',
        initial: t.take.fileName,
      );
      if (!context.mounted || name == null) return;
      await repo.renameTake(t.take.id, name);
    } else if (action == 'unlink') {
      await repo.setImportedTakeScene(t.take.id);
    } else {
      final scripts = await ref.read(scriptRepositoryProvider).listScripts();
      if (!context.mounted) return;
      if (scripts.isEmpty) {
        toast(context, '먼저 대본을 추가해 주세요.');
        return;
      }
      final scriptId = await showCueSheet<String>(
        context,
        (sheet) => Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const SheetTitle('대본 선택'),
            for (final (index, script) in scripts.indexed)
              SheetOption(
                script.title,
                last: index == scripts.length - 1,
                checked: script.id == t.take.scriptId,
                onTap: () => Navigator.pop(sheet, script.id),
              ),
          ],
        ),
      );
      if (!context.mounted || scriptId == null) return;
      final script = await ref
          .read(scriptRepositoryProvider)
          .getScript(scriptId);
      if (!context.mounted) return;
      if (script == null || script.scenes.isEmpty) {
        toast(context, '씬을 찾을 수 없어요.');
        return;
      }
      final sceneId = await showCueSheet<String>(
        context,
        (sheet) => Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const SheetTitle('씬 선택'),
            for (final (index, scene) in script.scenes.indexed)
              SheetOption(
                '씬 ${two(index + 1)}  ${scene.name}',
                last: index == script.scenes.length - 1,
                checked: scene.id == t.take.sceneId,
                onTap: () => Navigator.pop(sheet, scene.id),
              ),
          ],
        ),
      );
      if (!context.mounted || sceneId == null) return;
      await repo.setImportedTakeScene(
        t.take.id,
        scriptId: scriptId,
        sceneId: sceneId,
      );
    }
    if (context.mounted) refreshData(ref);
  } catch (_) {
    if (context.mounted)
      toast(context, action == 'rename' ? '이름을 저장하지 못했어요.' : '연결을 변경하지 못했어요.');
  }
}
