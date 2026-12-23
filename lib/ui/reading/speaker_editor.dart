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

  Script? _cachedScript;
  Future<Script?>? _fullScript;
  final _names = <String, String>{};

  // Resolve each scene just like the reader, even for script-wide edits.
  void _loadCast(Script script) {
    if (identical(_cachedScript, script)) return;
    final starts = {for (final scene in script.scenes) scene.startParagraphId};
    final lines = script.paragraphs;
    _names.clear();
    var start = 0;
    for (var i = 1; i <= lines.length; i++) {
      if (i == lines.length || starts.contains(lines[i].id)) {
        _names.addAll(resolvedSpeakers(lines.sublist(start, i)));
        start = i;
      }
    }
    _cachedScript = script;
  }

  Future<void> _edit(
    ReadingState state,
    Paragraph p,
    Map<String, String> sceneNames,
  ) async {
    if (_saving) return;
    Script? script;
    try {
      script = await (_fullScript ??= ref.read(
        scriptProvider(widget.scriptId).future,
      ));
    } catch (_) {
      _fullScript = null;
      if (mounted) toast(context, '대본을 불러오지 못했어요.');
      return;
    }
    if (!mounted) return;
    if (script == null) {
      toast(context, '대본을 찾을 수 없어요.');
      return;
    }
    _loadCast(script);
    final name = sceneNames[p.id];
    final same = <String>{
      p.id,
      if (name != null)
        for (final other in script.paragraphs)
          if (other.speakerOverride == null && _names[other.id] == name)
            other.id,
    };
    final choices = sceneNames.values.toSet();
    final change = await showCueSheet<({String? role, bool all})>(
      context,
      (_) => _RoleSheet(
        line: p,
        name: name,
        count: same.length,
        choices: choices.toList(),
        otherRoles: _names.values.toSet().difference(choices),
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
      _fullScript = null;
      _cachedScript = null;
      refreshData(ref);
      if (change.all) toast(context, '대사 ${ids.length}줄의 배역을 바꿨어요.');
    } catch (_) {
      if (mounted) toast(context, '배역을 저장하지 못했어요.');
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
        sub:
            '씬 ${(state.sceneIndex + 1).toString().padLeft(2, '0')}  ${state.scene.name}',
        onBack: () => Navigator.pop(context),
      ),
      body: SafeArea(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                for (final flag in [false, true])
                  Expanded(
                    child: CueTab(
                      flag ? '배역 없음 ${missing.length}' : '전체',
                      selected: flag == _unassigned,
                      onTap: () => setState(() => _unassigned = flag),
                    ),
                  ),
              ],
            ),
            if (_saving)
              LinearProgressIndicator(minHeight: 2, color: CueColors.deepGreen)
            else
              Divider(height: 2, color: CueColors.line),
            Expanded(
              child: lines.isEmpty
                  ? Center(
                      child: Text(
                        _unassigned ? '배역을 모두 정했어요.' : '이 씬에는 대사가 없어요.',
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
                        final role = names[p.id];
                        final start = role == null ? 0 : p.spokenFrom(role);
                        final label =
                            role ??
                            (p.isDirection
                                ? '지문'
                                : p.isSpeakerLabel
                                ? '배역 이름'
                                : '배역 없음');
                        return ListTile(
                          contentPadding: const EdgeInsets.symmetric(
                            vertical: 4,
                          ),
                          title: Text(
                            label,
                            style: cue(
                              13,
                              weight: FontWeight.w600,
                              color: role == null
                                  ? CueColors.muted
                                  : CueColors.deepGreen,
                            ),
                          ),
                          subtitle: Text(
                            (start > 0 && start < p.text.length
                                    ? p.text.substring(start)
                                    : p.text)
                                .trim(),
                            style: cue(15, height: 1.5),
                          ),
                          trailing: CueIcon(
                            'edit',
                            size: 17,
                            color: CueColors.muted,
                          ),
                          onTap: _saving ? null : () => _edit(state, p, names),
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
    required this.otherRoles,
    required this.count,
  });
  final Paragraph line;
  final String? name;
  final List<String> choices;
  final Set<String> otherRoles;
  final int count;
  @override
  State<_RoleSheet> createState() => _RoleSheetState();
}

class _RoleSheetState extends State<_RoleSheet> {
  final _input = TextEditingController();
  late String? _selected = widget.name ?? (widget.line.isDirection ? '' : null);
  bool get _direction => !_typing && _selected == '';
  bool _all = false;
  bool _typing = false;

  void _closeInput() {
    _select(_selected);
  }

  void _select(String? role) {
    FocusScope.of(context).unfocus();
    setState(() {
      _selected = role;
      _all = _typing = false;
    });
  }

  Widget _chip(String label, bool selected, VoidCallback onTap) => ChoiceChip(
    label: Text(label, style: cue(14)),
    selected: selected,
    showCheckmark: false,
    selectedColor: CueColors.limeSoft,
    backgroundColor: CueColors.surface,
    side: BorderSide(color: CueColors.border),
    shape: const StadiumBorder(),
    onSelected: (_) => onTap(),
  );

  @override
  void dispose() {
    _input.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final p = widget.line;
    final name = _typing ? _input.text.trim() : (_selected ?? '');
    final changed = name.isNotEmpty && name != widget.name;
    final canApply = _direction
        ? widget.name != null || !p.isDirection
        : changed;
    final canGroup = !_direction && changed && widget.count > 1;
    final choices = ['', ...widget.choices];
    final matches = _typing && name.isNotEmpty
        ? widget.otherRoles
              .where((role) => role.startsWith(name) && role != name)
              .toList()
        : const <String>[];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        const SheetTitle('배역 선택'),
        Text(
          p.text.trim(),
          maxLines: 3,
          overflow: TextOverflow.ellipsis,
          style: cue(15, height: 1.5),
        ),
        const SizedBox(height: 10),
        Row(
          children: [
            Expanded(
              child: SizedBox(
                height: 52,
                child: ListView.separated(
                  scrollDirection: Axis.horizontal,
                  itemCount: choices.length,
                  separatorBuilder: (_, _) => const SizedBox(width: 8),
                  itemBuilder: (_, i) {
                    final role = choices[i];
                    return _chip(
                      role.isEmpty ? '지문' : role,
                      !_typing && _selected == role,
                      () => _select(role),
                    );
                  },
                ),
              ),
            ),
            const SizedBox(width: 8),
            _chip('＋ 직접 입력', _typing, () {
              if (_typing) {
                _closeInput();
                return;
              }
              setState(() {
                _typing = true;
                _all = false;
                _input.clear();
              });
            }),
          ],
        ),
        if (_typing) ...[
          const SizedBox(height: 6),
          TextField(
            autofocus: true,
            controller: _input,
            decoration: cueInput(hint: '배역 이름').copyWith(
              suffixIcon: IconButton(
                tooltip: '직접 입력 닫기',
                icon: const Icon(Icons.close_rounded, size: 18),
                onPressed: _closeInput,
              ),
            ),
            style: cue(16),
            onChanged: (_) => setState(() => _all = false),
          ),
          if (matches.isNotEmpty)
            Row(
              children: [
                Text('다른 씬', style: cue(13, color: CueColors.muted)),
                const SizedBox(width: 8),
                Expanded(
                  child: SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    child: Row(
                      spacing: 8,
                      children: [
                        for (final role in matches)
                          _chip(role, false, () {
                            FocusScope.of(context).unfocus();
                            setState(() {
                              _input.text = role;
                              _all = false;
                            });
                          }),
                      ],
                    ),
                  ),
                ),
              ],
            ),
        ],
        if (canGroup)
          CueCheck(
            label: '대본 전체에서 ‘${widget.name}’ 대사 ${widget.count}줄 변경',
            value: _all,
            onChanged: (v) => setState(() => _all = v),
          ),
        if (_direction && p.picked)
          Padding(
            padding: const EdgeInsets.only(top: 10),
            child: Text(
              '지문으로 바꾸면 내 대사에서 빠져요.',
              style: cue(13, color: CueColors.muted),
            ),
          ),
        if (p.speakerOverride != null)
          TextButton(
            onPressed: () => Navigator.pop(context, (role: null, all: false)),
            child: const Text('자동 인식으로 되돌리기'),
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
                _all ? '${widget.count}줄 변경' : '저장',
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
