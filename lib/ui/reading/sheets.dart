import 'package:flutter/material.dart';

import '../../app/theme.dart';
import '../common/widgets.dart';

class MemoInput {
  const MemoInput(this.body, this.remind);
  final String body;
  final bool remind;
}

/// Result of the memo sheet: save with [input], or delete (existing memos only).
sealed class MemoSheetResult {
  const MemoSheetResult();
}

class MemoSaved extends MemoSheetResult {
  const MemoSaved(this.input);
  final MemoInput input;
}

class MemoDeleted extends MemoSheetResult {
  const MemoDeleted();
}

/// 구절 메모 (prototype `memoSheet`): quote on blue, text, "촬영 전에 다시 보기" (default on).
Future<MemoSheetResult?> showMemoSheet(BuildContext context, {required String quote, String body = '', bool remind = true, bool existing = false}) {
  final ctrl = TextEditingController(text: body);
  var r = remind;
  return showCueSheet<MemoSheetResult>(
    context,
    (c) => StatefulBuilder(
      builder: (c, set) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          const SheetTitle('구절 메모'),
          Container(
            padding: const EdgeInsets.all(14),
            margin: const EdgeInsets.only(bottom: 14),
            decoration: BoxDecoration(color: CueColors.blue, borderRadius: BorderRadius.circular(CueRadius.sm)),
            child: Text('“$quote”', style: cue(16, height: 1.7)),
          ),
          SizedBox(
            height: 130,
            child: TextField(
              controller: ctrl,
              autofocus: !existing,
              expands: true,
              maxLines: null,
              textAlignVertical: TextAlignVertical.top,
              style: cue(15.5, height: 1.8),
              decoration: cueInput(hint: '메모 쓰기'),
            ),
          ),
          Padding(
            padding: const EdgeInsets.only(top: 6, bottom: 10),
            child: CueCheck(label: '촬영 전에 다시 보기', value: r, onChanged: (v) => set(() => r = v)),
          ),
          Row(
            children: [
              Expanded(
                child: existing ? CueButton('삭제', icon: 'trash', onPressed: () => Navigator.pop(c, const MemoDeleted())) : CueButton('닫기', onPressed: () => Navigator.pop(c)),
              ),
              const SizedBox(width: 8),
              Expanded(child: CueButton.primary('저장', onPressed: () => Navigator.pop(c, MemoSaved(MemoInput(ctrl.text.trim(), r))))),
            ],
          ),
        ],
      ),
    ),
  );
}

Future<bool> confirmRemoveHighlight(BuildContext context) async =>
    await showCueSheet<bool>(
      context,
      (c) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          const SheetTitle('형광펜'),
          SheetOption('형광펜 지우기', icon: 'trash', last: true, onTap: () => Navigator.pop(c, true)),
        ],
      ),
    ) ??
    false;
