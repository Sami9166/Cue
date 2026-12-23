import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../data/providers.dart';
import '../../data/queries.dart';
import '../../domain/take.dart';
import '../../media/cue_media.dart';
import '../common/widgets.dart';
import '../common/paged_list.dart';
import '../../data/list_pages.dart';

Future<void> showTakeMenu(BuildContext context, WidgetRef ref, Take t) async {
  final imported = isImportedVideo(t.mediaUri);
  final linked = t.scriptId != null;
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
        title: '테이크 이름',
        initial: t.fileName,
      );
      if (!context.mounted || name == null) return;
      await repo.renameTake(t.id, name);
    } else if (action == 'unlink') {
      await repo.setImportedTakeScene(t.id);
    } else {
      final store = ref.read(listsProvider);
      final scriptId = (await pickLibraryItem(
        context,
        store,
        title: '대본 선택',
        selected: t.scriptId,
        empty: '연결할 대본이 없어요.',
      ))?.id;
      if (!context.mounted || scriptId == null) return;
      final sceneId = (await pickLibraryItem(
        context,
        store,
        title: '씬 선택',
        selected: t.sceneId,
        scriptId: scriptId,
        empty: '씬을 찾을 수 없어요.',
      ))?.id;
      if (!context.mounted || sceneId == null) return;
      await repo.setImportedTakeScene(
        t.id,
        scriptId: scriptId,
        sceneId: sceneId,
      );
    }
    if (context.mounted) refreshData(ref);
  } catch (_) {
    if (context.mounted) {
      toast(
        context,
        action == 'rename' ? '이름을 저장하지 못했어요.' : '대본 연결을 저장하지 못했어요.',
      );
    }
  }
}
