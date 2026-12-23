import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../data/providers.dart';
import '../../data/queries.dart';
import '../../data/repositories.dart';
import '../../domain/new_script.dart';
import '../../domain/script.dart';
import '../common/widgets.dart';
import '../common/paged_list.dart';
import '../../data/list_pages.dart';
import '../import/import_screen.dart';

Future<bool> confirmAppend(
  BuildContext context,
  Script target,
  String title,
  int count, {
  bool library = false,
  bool incomplete = false,
}) {
  final total = target.scenes.length + count;
  return confirmSheet(
    context,
    title: '대본을 이어 붙일까요?',
    body:
        '「${target.title}」 뒤에 「$title」을 이어 붙여요.\n'
        '씬 ${target.scenes.length}개 + $count개 → 총 $total개'
        '${incomplete ? '\n읽지 못한 페이지가 있는 대본이에요.' : ''}'
        '${library ? '\n본문과 씬만 복사해요. 필기와 테이크는 원본에 남아요.' : ''}',
    confirm: '이어 붙이기',
  );
}

Future<void> chooseAppendSource(
  BuildContext context,
  WidgetRef ref,
  Script target,
) async {
  final library = await showCueSheet<bool>(
    context,
    (c) => Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        const SheetTitle('대본 이어 붙이기'),
        SheetOption(
          '파일에서 올리기',
          icon: 'file',
          onTap: () => Navigator.pop(c, false),
        ),
        SheetOption(
          '보관함에서 선택',
          icon: 'book',
          last: true,
          onTap: () => Navigator.pop(c, true),
        ),
      ],
    ),
  );
  if (!context.mounted || library == null) return;
  try {
    if (!library)
      return await pickScriptFiles(context, ref, targetId: target.id);
    final repo = ref.read(scriptRepositoryProvider);
    final choice = await pickLibraryItem(
      context,
      ref.read(listsProvider),
      title: '대본',
      icon: 'book',
      exclude: target.id,
      empty: '보관함에 이어 붙일 다른 대본이 없어요.',
    );
    final id = choice?.id;
    if (id == null || !context.mounted) return;
    final source = await repo.getScript(id);
    if (!context.mounted) return;
    if (source == null) return toast(context, '대본을 찾을 수 없어요.');
    final ok = await confirmAppend(
      context,
      target,
      source.title,
      source.scenes.length,
      library: true,
      incomplete:
          source.missedPages.isNotEmpty || source.appendWarnings.isNotEmpty,
    );
    if (!ok || !context.mounted) return;
    final offsets = {
      for (var i = 0; i < source.paragraphs.length; i++)
        source.paragraphs[i].id: i,
    };
    await repo.appendScenes(
      target,
      NewScript(
        title: source.title,
        sourceName: source.sourceName,
        sourceFormat: source.sourceFormat,
        missedPages: source.missedPages,
        paragraphs: [for (final p in source.paragraphs) p.text],
        scenes: [
          for (final s in source.scenes)
            NewScene(name: s.name, startIndex: offsets[s.startParagraphId]!),
        ],
      ),
      warnings: source.appendWarnings,
    );
    if (context.mounted) {
      refreshData(ref);
      toast(context, '씬 ${source.scenes.length}개를 이어 붙였어요.');
    }
  } on RepositoryException catch (e) {
    if (context.mounted) toast(context, e.message);
  } catch (_) {
    if (context.mounted) toast(context, '대본을 이어 붙이지 못했어요.');
  }
}
