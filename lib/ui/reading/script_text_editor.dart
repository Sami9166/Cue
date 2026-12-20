import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/theme.dart';
import '../../data/queries.dart';
import '../../data/repositories.dart';
import '../../parse/roles.dart';
import '../common/scene_editor.dart';
import '../common/widgets.dart';
import 'reading_controller.dart';

/// Edit existing paragraphs inline without changing scene boundaries.
class ScriptTextEditor extends ConsumerStatefulWidget {
  const ScriptTextEditor({super.key, required this.scriptId});
  final String scriptId;

  @override
  ConsumerState<ScriptTextEditor> createState() => _ScriptTextEditorState();
}

class _ScriptTextEditorState extends ConsumerState<ScriptTextEditor> {
  late final _scene = ref.read(readingProvider(widget.scriptId)).requireValue;
  late final _lines = _scene.paragraphs;
  late final _names = resolvedSpeakers(_lines);
  final _fields = <String, TextEditingController>{};
  final _rowErrors = <String, String>{};
  String? _error;
  bool _saving = false;
  bool _closing = false;

  bool get _dirty =>
      _lines.any((line) => (_fields[line.id]?.text ?? line.text) != line.text);

  @override
  void dispose() {
    for (final field in _fields.values) {
      field.dispose();
    }
    super.dispose();
  }

  Future<void> _close() async {
    if (_saving || _closing) return;
    if (_dirty) {
      _closing = true;
      final discard = await confirmSheet(
        context,
        title: '수정 내용을 버릴까요?',
        body: '저장하지 않은 이 씬의 수정 내용은 사라져요.',
        confirm: '버리기',
      );
      _closing = false;
      if (!mounted || !discard) return;
    }
    Navigator.pop(context);
  }

  Future<void> _save() async {
    if (_saving || _closing) return;
    final changes = <String, ({String expectedText, String text})>{};
    _rowErrors.clear();
    for (final line in _lines) {
      final text = _fields[line.id]?.text ?? line.text;
      if (text == line.text) continue;
      if (text.trim().isEmpty || text.contains(RegExp(r'[\r\n]'))) {
        _rowErrors[line.id] = '본문을 비우거나 여러 줄로 나눌 수 없어요.';
      } else {
        changes[line.id] = (expectedText: line.text, text: text);
      }
    }
    if (_rowErrors.isNotEmpty) {
      setState(() => _error = '표시된 문단을 확인해 주세요. 아직 저장하지 않았어요.');
      return;
    }
    if (changes.isEmpty) {
      Navigator.pop(context);
      return;
    }
    FocusScope.of(context).unfocus();
    setState(() {
      _error = null;
      _saving = true;
    });
    try {
      await ref
          .read(readingProvider(widget.scriptId).notifier)
          .editParagraphTexts(changes);
      if (!mounted) return;
      refreshData(ref);
      Navigator.pop(context);
    } on RepositoryException catch (error) {
      if (mounted) setState(() => _error = error.message);
    } catch (_) {
      if (mounted) setState(() => _error = '저장하지 못했어요. 다시 시도해 주세요.');
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: false,
    onPopInvokedWithResult: (didPop, _) {
      if (!didPop) _close();
    },
    child: Scaffold(
      appBar: CueBar(
        title: '대본 수정',
        sub: '씬 ${_scene.sceneIndex + 1}  ${_scene.scene.name}',
        onBack: _close,
      ),
      body: SafeArea(
        bottom: false,
        child: ListView.builder(
          padding: const EdgeInsets.fromLTRB(22, 8, 22, 24),
          itemCount: _lines.length,
          itemBuilder: (_, i) {
            final line = _lines[i];
            final role = _names[line.id];
            final label =
                role ??
                (line.isDirection
                    ? '지문'
                    : line.isSpeakerLabel
                    ? '배역 이름'
                    : '대사');
            return Padding(
              padding: const EdgeInsets.symmetric(vertical: 8),
              child: TextField(
                key: ValueKey('editParagraph-${line.id}'),
                controller: _fields.putIfAbsent(
                  line.id,
                  () => TextEditingController(text: line.text),
                ),
                enabled: !_saving,
                minLines: 1,
                maxLines: null,
                textInputAction: TextInputAction.next,
                style: SceneEditor.textStyle,
                decoration: InputDecoration(
                  labelText: label,
                  errorText: _rowErrors[line.id],
                  border: InputBorder.none,
                  isDense: true,
                  contentPadding: const EdgeInsets.symmetric(vertical: 6),
                ),
              ),
            );
          },
        ),
      ),
      bottomNavigationBar: FootBar(
        note: _error == null
            ? null
            : Text(_error!, style: cue(13, color: CueColors.error)),
        children: [
          CueButton('취소', onPressed: _saving ? null : _close),
          CueButton.primary(
            _saving ? '저장 중' : '저장',
            onPressed: _saving ? null : _save,
          ),
        ],
      ),
    ),
  );
}
