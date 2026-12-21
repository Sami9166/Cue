import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/theme.dart';
import '../../data/providers.dart';
import '../../data/trash.dart';
import '../../data/repositories.dart';
import '../../domain/schedule.dart';
import '../../schedule/dday_reminders.dart';
import '../common/trash_screen.dart';
import '../common/widgets.dart';
import 'cue_date_time_picker.dart';

const weekdays = ['월', '화', '수', '목', '금', '토', '일'];

/// "12월 10일 목요일"
String dayLabel(DateTime d) =>
    '${d.month}월 ${d.day}일 ${weekdays[d.weekday - 1]}요일';

/// "오후 2시", "오전 9시 30분"; null is all day.
String spokenTime(int? minute) {
  if (minute == null) return '종일';
  final h = minute ~/ 60, m = minute % 60;
  final h12 = h % 12 == 0 ? 12 : h % 12;
  return '${h < 12 ? '오전' : '오후'} $h12시${m == 0 ? '' : ' $m분'}';
}

/// What the sheet did, so the screen can refresh and toast.
class EventSheetResult {
  const EventSheetResult({this.actionMessage = '저장했어요.', this.reminderWarning});
  final String actionMessage;
  final String? reminderWarning;
  String get message =>
      '$actionMessage${reminderWarning == null ? '' : ' $reminderWarning'}';
}

/// New event on [day], or edits [event]. With [from], the new event starts
/// as that phone event and stays tied to it, so it shows once.
Future<EventSheetResult?> showEventSheet(
  BuildContext context,
  WidgetRef ref, {
  required DateTime day,
  CueEvent? event,
  PhoneEvent? from,
}) async {
  final repo = ref.read(scheduleRepositoryProvider);
  final reminders = ref.read(ddayRemindersProvider);
  final scripts = ref.read(scriptRepositoryProvider);
  final title = TextEditingController(text: event?.title ?? from?.title);
  final place = TextEditingController(text: event?.place ?? from?.place);
  var date = event != null
      ? dayOf(event.day)
      : from != null
      ? dayOf(from.day)
      : day;
  var start = event?.startMinute ?? from?.startMinute;
  String? scriptId = event?.scriptId, sceneId = event?.sceneId, scriptLabel;
  String? error;
  var saving = false;
  if (scriptId != null) {
    final s = await scripts.getScript(scriptId);
    if (s == null) {
      scriptId = sceneId = null;
    } else {
      scriptLabel = s.title;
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
              await repo.addEvent(
                title: title.text,
                day: dayKey(date),
                startMinute: start,
                place: s.isEmpty ? null : s,
                scriptId: scriptId,
                sceneId: sceneId,
                linkedPhoneEventId: from?.eventId,
              );
            } else {
              await repo.updateEvent(
                event.copyWith(
                  title: title.text,
                  day: dayKey(date),
                  startMinute: () => start,
                  place: () => s.isEmpty ? null : s,
                  scriptId: () => scriptId,
                  sceneId: () => sceneId,
                ),
              );
            }
            final warning = await reminders.sync(repo, requestPermission: true);
            if (c.mounted)
              Navigator.pop(c, EventSheetResult(reminderWarning: warning));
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
            CueField(
              label: '제목',
              controller: title,
              error: error,
              autofocus: event == null && from == null,
            ),
            Row(
              children: [
                Expanded(
                  flex: 7,
                  child: _PickField(
                    label: '날짜',
                    value: dayLabel(date),
                    onTap: () async {
                      final d = await showCueDatePicker(c, initialDate: date);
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
                    onClear: start == null
                        ? null
                        : () => set(() => start = null),
                    onTap: () async {
                      final selection = await showCueTimePicker(
                        c,
                        initialMinute: start,
                      );
                      if (selection.confirmed)
                        set(() => start = selection.minute);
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
              onClear: scriptId == null
                  ? null
                  : () => set(() => scriptId = sceneId = scriptLabel = null),
              onTap: () async {
                final picked = await _pickScript(c, ref);
                if (picked != null) {
                  set(() {
                    (scriptId, scriptLabel) = picked;
                    sceneId = null;
                  });
                }
              },
            ),
            const SizedBox(height: 4),
            Row(
              children: [
                SizedBox(
                  width: 96,
                  child: event == null
                      ? CueButton(
                          '취소',
                          height: 54,
                          onPressed: saving ? null : () => Navigator.pop(c),
                        )
                      : CueButton(
                          event.hasProtectedPhoneEvent ? '연결 해제' : '삭제',
                          height: 54,
                          onPressed: saving
                              ? null
                              : () async {
                                  final confirmed = event.hasProtectedPhoneEvent
                                      ? await confirmSheet(
                                          c,
                                          title: '캘린더와의 연결을 끊을까요?',
                                          body: '이 일정을 Cue 휴지통으로 옮겨요.\n기기 캘린더에는 그대로 남아요.',
                                          confirm: '연결 해제',
                                          danger: true,
                                        )
                                      : await confirmTrashMove(c, TrashKind.event);
                                  if (!confirmed || !c.mounted) return;
                                  set(() => saving = true);
                                  try {
                                    await ref.read(trashProvider).move(TrashKind.event, event.id);
                                    final warning = await reminders.sync(repo);
                                    if (c.mounted)
                                      Navigator.pop(
                                        c,
                                        EventSheetResult(
                                          actionMessage: event.hasProtectedPhoneEvent
                                              ? '일정 연결을 해제했어요.'
                                              : '휴지통으로 옮겼어요.',
                                          reminderWarning: warning == null
                                              ? null
                                              : '이 일정의 알림이 울릴 수 있어요.',
                                        ),
                                      );
                                  } catch (_) {
                                    if (c.mounted) {
                                      set(() {
                                        error = event.hasProtectedPhoneEvent
                                            ? '연결을 해제하지 못했어요.'
                                            : '일정을 삭제하지 못했어요.';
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
/// Picks a script; returns its id and title.
Future<(String, String)?> _pickScript(
  BuildContext context,
  WidgetRef ref,
) async {
  final list = await ref.read(scriptRepositoryProvider).listScripts();
  if (!context.mounted) return null;
  if (list.isEmpty) {
    toast(context, '아직 대본이 없어요.');
    return null;
  }
  return showCueSheet<(String, String)>(
    context,
    (c) => Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        const SheetTitle('대본'),
        for (var i = 0; i < list.length; i++)
          SheetOption(
            list[i].title,
            icon: 'book',
            last: i == list.length - 1,
            onTap: () => Navigator.pop(c, (list[i].id, list[i].title)),
          ),
      ],
    ),
  );
}

/// A field that opens a picker. Shows [hint] when [value] is null.
class _PickField extends StatelessWidget {
  const _PickField({
    required this.label,
    this.value,
    this.hint,
    required this.onTap,
    this.onClear,
  });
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
          color: CueColors.surface,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(CueRadius.sm),
            side: BorderSide(color: CueColors.border),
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
                      style: cue(
                        15,
                        color: value == null
                            ? const Color(0xFF9A9E96)
                            : CueColors.ink,
                      ),
                    ),
                  ),
                  if (onClear != null)
                    CueIconButton(
                      'close',
                      tooltip: '$label 지우기',
                      size: 16,
                      extent: 40,
                      color: CueColors.muted,
                      onPressed: onClear,
                    )
                  else
                    const SizedBox(width: 13),
                ],
              ),
            ),
          ),
        ),
      ],
    ),
  );
}
