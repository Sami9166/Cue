import 'package:flutter/material.dart';

import '../../app/theme.dart';
import '../common/widgets.dart';

Future<String?> editTakeDescription(
  BuildContext context, {
  required String initial,
  required Future<void> Function(String) onSave,
}) => showCueSheet<String>(
  context,
  (context) => _DescriptionEditor(initial: initial, onSave: onSave),
);

class _DescriptionEditor extends StatefulWidget {
  const _DescriptionEditor({required this.initial, required this.onSave});
  final String initial;
  final Future<void> Function(String) onSave;
  @override
  State<_DescriptionEditor> createState() => _DescriptionEditorState();
}

class _DescriptionEditorState extends State<_DescriptionEditor> {
  late final _text = TextEditingController(text: widget.initial);
  bool _saving = false;
  String? _error;

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final value = _text.text.trim();
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await widget.onSave(value);
      if (mounted) Navigator.pop(context, value);
    } catch (_) {
      if (mounted)
        setState(() {
          _saving = false;
          _error = '설명을 저장하지 못했어요. 다시 시도해 주세요.';
        });
    }
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !_saving,
    child: Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SheetTitle('테이크 설명'),
        TextField(
          controller: _text,
          enabled: !_saving,
          autofocus: true,
          minLines: 2,
          maxLines: 5,
          style: cue(15, height: 1.6),
          decoration: cueInput(hint: '예) 마지막 대사 전에 한 박자 쉬기'),
        ),
        if (_error != null)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Text(_error!, style: cue(13, color: CueColors.error)),
          ),
        const SizedBox(height: 16),
        Row(
          children: [
            Expanded(
              child: CueButton(
                '취소',
                onPressed: _saving ? null : () => Navigator.pop(context),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: CueButton.primary(
                _saving ? '저장 중' : '저장',
                onPressed: _saving ? null : _save,
              ),
            ),
          ],
        ),
      ],
    ),
  );
}
