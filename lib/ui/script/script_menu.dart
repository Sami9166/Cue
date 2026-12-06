import 'package:flutter/material.dart';

import '../../app/theme.dart';
import '../../domain/script.dart';
import '../common/widgets.dart';

enum ScriptAction { rename, rescene, export, delete }

/// Script menu sheet (prototype `scriptMenu`).
Future<ScriptAction?> showScriptMenu(BuildContext context, Script script) => showCueSheet<ScriptAction>(
      context,
      (c) {
        Widget item(ScriptAction a, String icon, String label, {bool last = false, Color? color}) =>
            SheetOption(label, icon: icon, last: last, color: color, onTap: () => Navigator.pop(c, a));
        return Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
          SheetTitle(script.title),
          item(ScriptAction.rename, 'edit', '대본 이름 바꾸기'),
          item(ScriptAction.rescene, 'sparkle', '씬 다시 나누기'),
          item(ScriptAction.export, 'file', '텍스트로 내보내기'),
          item(ScriptAction.delete, 'trash', '대본 삭제', last: true, color: CueColors.error),
        ]);
      },
    );

class DeleteChoice {
  const DeleteChoice({required this.deleteVideos});
  final bool deleteVideos;
}

/// Delete confirmation with what goes with the script (design 5.8). Gallery
/// videos are deleted only when the user ticks the box (off by default).
Future<DeleteChoice?> confirmDelete(BuildContext context, Script script, {required int memos, required int highlights, int takes = 0}) {
  var videos = false;
  return showCueSheet<DeleteChoice>(
    context,
    (c) => StatefulBuilder(
      builder: (c, set) => Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
        const SheetTitle('대본을 삭제할까요?'),
        Text('씬 ${script.scenes.length}개, 메모 $memos개, 형광펜 $highlights개${takes > 0 ? ', 테이크 $takes개' : ''}가 함께 지워져요.',
            style: cue(14, color: CueColors.muted, height: 1.7)),
        if (takes > 0) ...[
          const SizedBox(height: 4),
          CueCheck(label: '갤러리 영상도 지우기 ($takes개)', value: videos, onChanged: (v) => set(() => videos = v)),
        ],
        const SizedBox(height: 16),
        Row(children: [
          Expanded(child: CueButton('취소', onPressed: () => Navigator.pop(c))),
          const SizedBox(width: 8),
          Expanded(child: CueButton('삭제', kind: CueButtonKind.dark, onPressed: () => Navigator.pop(c, DeleteChoice(deleteVideos: videos)))),
        ]),
      ]),
    ),
  );
}

