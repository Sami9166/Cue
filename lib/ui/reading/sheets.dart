import 'package:flutter/material.dart';

import '../../app/theme.dart';
import '../../data/trash.dart';
import '../common/trash_screen.dart';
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

/// 대사 메모: 새 메모의 촬영 전 다시 보기는 기본으로 꺼져 있다.
Future<MemoSheetResult?> showMemoSheet(BuildContext context, {required String quote, String body = '', bool remind = false, bool existing = false}) =>
    showCueSheet<MemoSheetResult>(context, (_) => _MemoSheet(quote, body, remind, existing), drag: false);

class _MemoSheet extends StatefulWidget {
  const _MemoSheet(this.quote, this.body, this.remind, this.existing);
  final String quote, body;
  final bool remind, existing;
  @override
  State<_MemoSheet> createState() => _MemoSheetState();
}

class _MemoSheetState extends State<_MemoSheet> {
  late final _ctrl = TextEditingController(text: widget.body);
  late bool _remind = widget.remind;
  bool _wholeQuote = false;

  String get _text => _ctrl.text.trim();

  /// A new memo without text has nothing to lose.
  bool get _changed => widget.existing ? _text != widget.body.trim() || _remind != widget.remind : _text.isNotEmpty;

  // Memos saved empty before this rule stay editable.
  bool get _canSave => _text.isNotEmpty || (widget.existing && widget.body.trim().isEmpty);

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => PopScope<MemoSheetResult>(
    // Saving and deleting pop with a result; only leaving is asked about.
    canPop: !_changed,
    onPopInvokedWithResult: (didPop, _) async {
      if (didPop) return;
      if (await confirmDiscard(context) && context.mounted) Navigator.pop(context);
    },
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        const SheetTitle('대사 메모'),
        GestureDetector(
          onTap: () => setState(() => _wholeQuote = !_wholeQuote),
          child: Container(
            padding: const EdgeInsets.all(14),
            margin: const EdgeInsets.only(bottom: 14),
            decoration: BoxDecoration(color: CueColors.blue, borderRadius: BorderRadius.circular(CueRadius.sm)),
            child: Text(
              '“${widget.quote}”',
              maxLines: _wholeQuote ? null : 3,
              overflow: _wholeQuote ? null : TextOverflow.ellipsis,
              style: cue(16, height: 1.7),
            ),
          ),
        ),
        SizedBox(
          height: 130,
          child: TextField(
            controller: _ctrl,
            autofocus: !widget.existing,
            expands: true,
            maxLines: null,
            textAlignVertical: TextAlignVertical.top,
            onChanged: (_) => setState(() {}),
            style: cue(15.5, height: 1.8),
            decoration: cueInput(hint: '메모를 입력하세요'),
          ),
        ),
        Padding(
          padding: const EdgeInsets.only(top: 6, bottom: 10),
          child: CueCheck(label: '촬영 전에 다시 보기', value: _remind, onChanged: (v) => setState(() => _remind = v)),
        ),
        Row(
          children: [
            Expanded(
              child: widget.existing
                  ? CueButton(
                      '삭제',
                      icon: 'trash',
                      onPressed: () async {
                        if (await confirmTrashMove(context, TrashKind.memo) && context.mounted) {
                          Navigator.pop(context, const MemoDeleted());
                        }
                      },
                    )
                  : CueButton('취소', onPressed: () => Navigator.maybePop(context)),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: CueButton.primary('저장', onPressed: _canSave ? () => Navigator.pop(context, MemoSaved(MemoInput(_text, _remind))) : null),
            ),
          ],
        ),
      ],
    ),
  );
}
