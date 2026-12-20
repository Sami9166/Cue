import 'package:flutter/material.dart';

import '../../app/theme.dart';
import '../../domain/script.dart';
import '../common/widgets.dart';

enum ScriptAction { rename, append, rescene, export, delete }

/// Script menu sheet (prototype `scriptMenu`).
Future<ScriptAction?> showScriptMenu(BuildContext context, Script script) => showCueSheet<ScriptAction>(
      context,
      (c) {
        Widget item(ScriptAction a, String icon, String label, {bool last = false, Color? color}) =>
            SheetOption(label, icon: icon, last: last, color: color, onTap: () => Navigator.pop(c, a));
        return Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
          SheetTitle(script.title),
          item(ScriptAction.rename, 'edit', '대본 이름 바꾸기'),
          item(ScriptAction.append, 'plus', '대본 이어 붙이기'),
          item(ScriptAction.rescene, 'sparkle', '씬 다시 나누기'),
          item(ScriptAction.export, 'file', '텍스트로 내보내기'),
          item(ScriptAction.delete, 'trash', '대본 삭제', last: true, color: CueColors.error),
        ]);
      },
    );
