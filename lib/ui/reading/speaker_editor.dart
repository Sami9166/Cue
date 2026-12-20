import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/theme.dart';
import '../../data/queries.dart';
import '../../domain/script.dart';
import '../../parse/roles.dart';
import '../common/widgets.dart';
import 'reading_controller.dart';

class SpeakerEditor extends ConsumerStatefulWidget {
  const SpeakerEditor({super.key, required this.scriptId});
  final String scriptId;

  @override
  ConsumerState<SpeakerEditor> createState() => _SpeakerEditorState();
}

class _SpeakerEditorState extends ConsumerState<SpeakerEditor> {
  bool _saving = false;
  bool _unassigned = false;

  Future<void> _edit(ReadingState state, Paragraph p) async {
    if (_saving) return;
    final names = scriptSpeakers(state.script);
    final name = names[p.id];
    final same = <String>{
      p.id,
      if (name != null)
        for (final other in state.script.paragraphs)
          if (other.speakerOverride == null && names[other.id] == name)
            other.id,
    };
    final change = await showCueSheet<({String? role, bool all})>(
      context,
      (_) => _RoleSheet(
        line: p,
        name: name,
        count: same.length,
        choices: names.values.toSet().toList(),
      ),
    );
    if (!mounted || change == null) return;
    setState(() => _saving = true);
    try {
      final ids = change.all ? same : {p.id};
      await ref
          .read(readingProvider(widget.scriptId).notifier)
          .setSpeaker(ids, change.role);
      if (!mounted) return;
      refreshData(ref);
      if (change.all) toast(context, '${ids.length}줄의 배역을 수정했어요.');
    } catch (_) {
      if (mounted) toast(context, '배역을 저장하지 못했어요. 다시 시도해 주세요.');
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(readingProvider(widget.scriptId)).requireValue;
    final scene = state.paragraphs;
    final names = resolvedSpeakers(scene);
    final missing = scene
        .where(
          (p) =>
              !p.isDirection && !p.isSpeakerLabel && !names.containsKey(p.id),
        )
        .toList();
    final lines = _unassigned ? missing : scene;
    return Scaffold(
      appBar: CueBar(
        title: '배역 수정',
        sub: '씬 ${state.sceneIndex + 1}  ${state.scene.name}',
        onBack: () => Navigator.pop(context),
      ),
      body: SafeArea(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(18, 12, 18, 8),
              child: Row(
                children: [
                  for (final flag in [false, true])
                    Padding(
                      padding: const EdgeInsets.only(right: 8),
                      child: ChoiceChip(
                        label: Text(flag ? '미지정 ${missing.length}' : '전체'),
                        selected: flag == _unassigned,
                        selectedColor: CueColors.green,
                        showCheckmark: false,
                        onSelected: (_) => setState(() => _unassigned = flag),
                      ),
                    ),
                  if (_saving)
                    const SizedBox.square(
                      dimension: 18,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    ),
                ],
              ),
            ),
            Expanded(
              child: lines.isEmpty
                  ? Center(
                      child: Text(
                        '배역을 정하지 않은 대사가 없어요.',
                        style: cue(14, color: CueColors.muted),
                      ),
                    )
                  : ListView.separated(
                      key: ValueKey(_unassigned),
                      padding: const EdgeInsets.symmetric(horizontal: 18),
                      itemCount: lines.length,
                      separatorBuilder: (_, _) =>
                          Divider(height: 1, color: CueColors.line),
                      itemBuilder: (_, i) {
                        final p = lines[i];
                        final label =
                            names[p.id] ??
                            (p.isDirection
                                ? '지문'
                                : p.isSpeakerLabel
                                ? '이름 표기'
                                : '미지정');
                        return ListTile(
                          contentPadding: const EdgeInsets.symmetric(
                            vertical: 4,
                          ),
                          title: Text(
                            label,
                            style: cue(
                              13,
                              weight: FontWeight.w600,
                              color: p.speakerOverride == null
                                  ? CueColors.muted
                                  : CueColors.deepGreen,
                            ),
                          ),
                          subtitle: Text(p.text, style: cue(15, height: 1.5)),
                          trailing: CueIcon(
                            'edit',
                            size: 17,
                            color: CueColors.muted,
                          ),
                          onTap: _saving ? null : () => _edit(state, p),
                        );
                      },
                    ),
            ),
          ],
        ),
      ),
    );
  }
}

class _RoleSheet extends StatefulWidget {
  const _RoleSheet({
    required this.line,
    required this.name,
    required this.choices,
    required this.count,
  });
  final Paragraph line;
  final String? name;
  final List<String> choices;
  final int count;
  @override
  State<_RoleSheet> createState() => _RoleSheetState();
}

class _RoleSheetState extends State<_RoleSheet> {
  late final _input = TextEditingController(text: widget.name);
  bool _all = false;
  bool _direction = false;

  @override
  void dispose() {
    _input.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final p = widget.line;
    final name = _input.text.trim();
    final canApply =
        _direction || name.isNotEmpty && (name != widget.name || _all);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        const SheetTitle('배역 수정'),
        Text(
          p.text,
          maxLines: 3,
          overflow: TextOverflow.ellipsis,
          style: cue(14, color: CueColors.muted),
        ),
        const SizedBox(height: 12),
        if (!_direction) ...[
          TextField(
            controller: _input,
            decoration: cueInput(hint: '배역 이름'),
            style: cue(16),
            onChanged: (_) => setState(() {}),
          ),
          if (widget.choices.isNotEmpty)
            SizedBox(
              height: 54,
              child: ListView.separated(
                scrollDirection: Axis.horizontal,
                itemCount: widget.choices.length,
                separatorBuilder: (_, _) => const SizedBox(width: 8),
                itemBuilder: (_, i) {
                  final role = widget.choices[i];
                  return ChoiceChip(
                    label: Text(role),
                    selected: name == role,
                    selectedColor: CueColors.green,
                    onSelected: (_) => setState(() => _input.text = role),
                  );
                },
              ),
            ),
          if (widget.count > 1)
            CheckboxListTile(
              contentPadding: EdgeInsets.zero,
              controlAffinity: ListTileControlAffinity.leading,
              title: Text(
                '대본 전체에서 ‘${widget.name}’ ${widget.count}줄 함께 수정',
                style: cue(14),
              ),
              value: _all,
              onChanged: (v) => setState(() => _all = v!),
            ),
        ],
        if (!p.isDirection)
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: Text('이 줄을 지문으로 처리', style: cue(14)),
            value: _direction,
            onChanged: (v) => setState(() {
              _direction = v;
              _all = false;
            }),
          ),
        if (p.speakerOverride != null)
          TextButton(
            onPressed: () => Navigator.pop(context, (role: null, all: false)),
            child: const Text('이 줄 자동 인식으로 되돌리기'),
          ),
        const SizedBox(height: 12),
        Row(
          children: [
            Expanded(
              child: CueButton('취소', onPressed: () => Navigator.pop(context)),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: CueButton.primary(
                _all ? '${widget.count}줄 저장' : '저장',
                onPressed: !canApply
                    ? null
                    : () => Navigator.pop(context, (
                        role: _direction ? '' : name,
                        all: _all,
                      )),
              ),
            ),
          ],
        ),
      ],
    );
  }
}
