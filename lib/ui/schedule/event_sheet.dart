import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/theme.dart';
import '../../data/providers.dart';
import '../../data/repositories.dart';
import '../../domain/schedule.dart';
import '../../schedule/dday_reminders.dart';
import '../common/widgets.dart';

const weekdays = ['월', '화', '수', '목', '금', '토', '일'];

/// "12월 10일 목요일"
String dayLabel(DateTime d) => '${d.month}월 ${d.day}일 ${weekdays[d.weekday - 1]}요일';

/// What the sheet did, so the screen can refresh and toast.
class EventSheetResult {
  const EventSheetResult({this.deleted = false, this.reminderWarning});
  final bool deleted;
  final String? reminderWarning;
  String get message => '${deleted ? '일정을 지웠어요.' : '저장했어요.'}${reminderWarning == null ? '' : ' $reminderWarning'}';
}

/// New event on [day], or edits [event].
Future<EventSheetResult?> showEventSheet(BuildContext context, WidgetRef ref, {required DateTime day, CueEvent? event}) async {
  final repo = ref.read(scheduleRepositoryProvider);
  final reminders = ref.read(ddayRemindersProvider);
  final scripts = ref.read(scriptRepositoryProvider);
  final title = TextEditingController(text: event?.title);
  final place = TextEditingController(text: event?.place);
  var date = event == null ? day : dayOf(event.day);
  var start = event?.startMinute;
  String? scriptId = event?.scriptId, sceneId = event?.sceneId, scriptLabel;
  String? error;
  var saving = false;
  if (scriptId != null) {
    final s = await scripts.getScript(scriptId);
    if (s == null) {
      scriptId = sceneId = null;
    } else {
      final i = s.scenes.indexWhere((x) => x.id == sceneId).clamp(0, s.scenes.length - 1);
      scriptLabel = '${s.title} 씬 ${(i + 1).toString().padLeft(2, '0')}';
    }
  }
  if (!context.mounted) return null;

  return showCueSheet<EventSheetResult>(
    context,
    (c) => StatefulBuilder(
      builder: (c, set) {
        Future<void> save() async {
          if (saving) return;
          set(() => saving = true);
          try {
            final s = place.text.trim();
            if (event == null) {
              await repo.addEvent(title: title.text, day: dayKey(date), startMinute: start, place: s.isEmpty ? null : s, scriptId: scriptId, sceneId: sceneId);
            } else {
              await repo.updateEvent(
                event.copyWith(title: title.text, day: dayKey(date), startMinute: () => start, place: () => s.isEmpty ? null : s, scriptId: () => scriptId, sceneId: () => sceneId),
              );
            }
            final warning = await reminders.sync(repo, requestPermission: true);
            if (c.mounted) Navigator.pop(c, EventSheetResult(reminderWarning: warning));
          } on RepositoryException catch (e) {
            if (c.mounted) {
              set(() {
                error = e.message;
                saving = false;
              });
            }
          }
        }

        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            SheetTitle(event == null ? '새 일정' : '일정 수정'),
            CueField(label: '제목', controller: title, error: error, autofocus: event == null),
            Row(
              children: [
                Expanded(
                  flex: 7,
                  child: _PickField(
                    label: '날짜',
                    value: dayLabel(date),
                    onTap: () async {
                      final d = await showDatePicker(context: c, initialDate: date, firstDate: DateTime(2000), lastDate: DateTime(2100));
                      if (d != null) set(() => date = d);
                    },
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  flex: 5,
                  child: _PickField(
                    label: '시간',
                    value: start == null ? null : hhmm(start!),
                    hint: '종일',
                    onClear: start == null ? null : () => set(() => start = null),
                    onTap: () async {
                      final t = await showTimePicker(
                        context: c,
                        initialTime: TimeOfDay(hour: (start ?? 600) ~/ 60, minute: (start ?? 600) % 60),
                      );
                      if (t != null) set(() => start = t.hour * 60 + t.minute);
                    },
                  ),
                ),
              ],
            ),
            CueField(label: '장소', controller: place),
            _PickField(
              label: '대본',
              value: scriptLabel,
              hint: '대본 고르기',
              onClear: scriptId == null ? null : () => set(() => scriptId = sceneId = scriptLabel = null),
              onTap: () async {
                final picked = await _pickScene(c, ref);
                if (picked != null) set(() => (scriptId, sceneId, scriptLabel) = picked);
              },
            ),
            const SizedBox(height: 4),
            Row(
              children: [
                Expanded(
                  child: event == null
                      ? CueButton('취소', onPressed: saving ? null : () => Navigator.pop(c))
                      : CueButton(
                          '삭제',
                          onPressed: saving
                              ? null
                              : () async {
                                  set(() => saving = true);
                                  try {
                                    await repo.deleteEvent(event.id);
                                    final warning = await reminders.sync(repo);
                                    if (c.mounted) Navigator.pop(c, EventSheetResult(deleted: true, reminderWarning: warning));
                                  } on RepositoryException catch (e) {
                                    if (c.mounted) {
                                      set(() {
                                        error = e.message;
                                        saving = false;
                                      });
                                    }
                                  }
                                },
                        ),
                ),
                const SizedBox(width: 8),
                Expanded(child: CueButton.primary('저장', onPressed: saving ? null : save)),
              ],
            ),
          ],
        );
      },
    ),
  );
}

/// Script, then scene. Returns (scriptId, sceneId, label).
Future<(String, String, String)?> _pickScene(BuildContext context, WidgetRef ref) async {
  final repo = ref.read(scriptRepositoryProvider);
  final list = await repo.listScripts();
  if (!context.mounted) return null;
  if (list.isEmpty) {
    toast(context, '아직 대본이 없어요.');
    return null;
  }
  final scriptId = await showCueSheet<String>(
    context,
    (c) => Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        const SheetTitle('대본'),
        for (var i = 0; i < list.length; i++) SheetOption(list[i].title, icon: 'book', last: i == list.length - 1, onTap: () => Navigator.pop(c, list[i].id)),
      ],
    ),
  );
  if (scriptId == null) return null;
  final s = await repo.getScript(scriptId);
  if (s == null || s.scenes.isEmpty || !context.mounted) return null;
  final i = await showCueSheet<int>(
    context,
    (c) => Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        SheetTitle(s.title),
        ConstrainedBox(
          constraints: BoxConstraints(maxHeight: MediaQuery.of(c).size.height * .6),
          child: ListView(
            shrinkWrap: true,
            children: [
              for (var i = 0; i < s.scenes.length; i++) SheetOption('${(i + 1).toString().padLeft(2, '0')}  ${s.scenes[i].name}', last: i == s.scenes.length - 1, onTap: () => Navigator.pop(c, i)),
            ],
          ),
        ),
      ],
    ),
  );
  if (i == null) return null;
  return (s.id, s.scenes[i].id, '${s.title} 씬 ${(i + 1).toString().padLeft(2, '0')}');
}

/// A field that opens a picker. Shows [hint] when [value] is null.
class _PickField extends StatelessWidget {
  const _PickField({required this.label, this.value, this.hint, required this.onTap, this.onClear});
  final String label;
  final String? value;
  final String? hint;
  final VoidCallback onTap;
  final VoidCallback? onClear;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: 6, bottom: 18),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(label, style: cue(13, color: CueColors.muted)),
        const SizedBox(height: 7),
        Material(
          color: Colors.white,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(CueRadius.sm),
            side: const BorderSide(color: CueColors.border),
          ),
          child: InkWell(
            borderRadius: BorderRadius.circular(CueRadius.sm),
            onTap: onTap,
            child: SizedBox(
              height: 46,
              child: Row(
                children: [
                  const SizedBox(width: 13),
                  Expanded(
                    child: Text(
                      value ?? hint ?? '',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: cue(15, color: value == null ? const Color(0xFF9A9E96) : CueColors.ink),
                    ),
                  ),
                  if (onClear != null) CueIconButton('close', tooltip: '$label 지우기', size: 16, extent: 40, color: CueColors.muted, onPressed: onClear) else const SizedBox(width: 13),
                ],
              ),
            ),
          ),
        ),
      ],
    ),
  );
}
