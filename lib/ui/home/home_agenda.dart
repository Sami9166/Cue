import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../app/theme.dart';
import '../../data/providers.dart';
import '../../data/queries.dart';
import '../../data/repositories.dart';
import '../../data/schedule_queries.dart';
import '../../domain/schedule.dart';
import '../common/widgets.dart';
import '../schedule/event_sheet.dart' show dayLabel, showEventSheet, spokenTime;

/// Home previews the same events and tasks as the schedule tab.
class HomeAgenda extends ConsumerWidget {
  const HomeAgenda({
    super.key,
    required this.day,
    required this.upcoming,
    required this.todos,
    required this.hasError,
  });
  final String day;
  final List<ScheduleItem> upcoming;
  final List<Todo> todos;
  final bool hasError;

  Future<void> _openEvent(
    BuildContext context,
    WidgetRef ref,
    ScheduleItem item,
  ) async {
    if (!item.isCue) {
      context.go(
        '/schedule?day=${item.day}',
        extra: DateTime.now().microsecondsSinceEpoch,
      );
      return;
    }
    try {
      if (item.scriptId case final id?) {
        final repo = ref.read(scriptRepositoryProvider);
        final script = await repo.getScript(id);
        if (!context.mounted) return;
        if (script != null && script.scenes.isNotEmpty) {
          final index = item.sceneIndex;
          await repo.markOpened(id, script.scenes[index].id);
          if (!context.mounted) return;
          refreshData(ref);
          context.push('/script/$id/read/$index');
          return;
        }
      }
      if (!context.mounted) return;
      final result = await showEventSheet(
        context,
        ref,
        day: dayOf(item.day),
        event: item.event,
      );
      if (context.mounted && result != null) {
        refreshSchedule(ref);
        if (result.reminderWarning != null) toast(context, result.message);
      }
    } on RepositoryException catch (error) {
      if (context.mounted) toast(context, error.message);
    } catch (_) {
      if (context.mounted) toast(context, '일정을 열지 못했어요.');
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      if (upcoming.isNotEmpty) ...[
        const Padding(
          padding: EdgeInsets.only(top: 24, bottom: 4),
          child: HeadText('다가오는 일정'),
        ),
        for (final (i, item) in upcoming.indexed)
          _UpcomingRow(
            item: item,
            today: dayOf(day),
            // The nearest one carries the slate.
            slate: i == 0 && item.isCue,
            onTap: () => _openEvent(context, ref, item),
          ),
      ],
      if (todos.isNotEmpty) _TodayTodos(day: day, items: todos),
      if (hasError)
        RowLink(
          icon: 'calendar',
          title: '일정을 불러오지 못했어요.',
          sub: '다시 시도',
          onTap: () => refreshSchedule(ref),
        ),
    ],
  );
}

/// One upcoming event: D-day badge, title, then day and time.
class _UpcomingRow extends StatelessWidget {
  const _UpcomingRow({
    required this.item,
    required this.today,
    required this.slate,
    required this.onTap,
  });
  final ScheduleItem item;
  final DateTime today;
  final bool slate;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final date = dayOf(item.day);
    final days = DateTime.utc(
      date.year,
      date.month,
      date.day,
    ).difference(DateTime.utc(today.year, today.month, today.day)).inDays;
    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 8),
        child: Row(
          children: [
            DayBadge(days == 0 ? 'D-DAY' : 'D-$days', on: item.isCue, size: 18),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    item.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: cue(15.5, weight: FontWeight.w700, spacing: -0.3),
                  ),
                  const SizedBox(height: 1),
                  Text(
                    '${dayLabel(date)} ${spokenTime(item.startMinute)}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: cue(13.5, color: CueColors.muted),
                  ),
                ],
              ),
            ),
            if (slate)
              const Padding(
                padding: EdgeInsets.only(left: 8),
                child: Doodle('movie-clapper', width: 32, height: 32),
              ),
          ],
        ),
      ),
    );
  }
}

class _TodayTodos extends ConsumerStatefulWidget {
  const _TodayTodos({required this.day, required this.items});
  final String day;
  final List<Todo> items;
  @override
  ConsumerState<_TodayTodos> createState() => _TodayTodosState();
}

/// Todos shown before the list folds.
const _foldAt = 3;

class _TodayTodosState extends ConsumerState<_TodayTodos> {
  final _saving = <String>{};
  bool _open = false;

  Future<void> _toggle(Todo item) async {
    if (!_saving.add(item.id)) return;
    setState(() {});
    try {
      await ref
          .read(scheduleRepositoryProvider)
          .setTodoDone(item.id, !item.done);
      if (mounted) refreshSchedule(ref);
    } catch (_) {
      if (mounted) toast(context, '할 일을 저장하지 못했어요.');
    } finally {
      if (mounted) setState(() => _saving.remove(item.id));
    }
  }

  @override
  Widget build(BuildContext context) {
    final items = widget.items;
    final folds = items.length > _foldAt;
    final shown = folds && !_open ? items.take(_foldAt) : items;
    return Padding(
      padding: const EdgeInsets.only(top: 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              const HeadText('오늘 할 일'),
              InkWell(
                borderRadius: BorderRadius.circular(8),
                // A new request also refreshes a retained schedule branch at the same URL.
                onTap: () => context.go(
                  '/schedule?day=${widget.day}',
                  extra: DateTime.now().microsecondsSinceEpoch,
                ),
                child: SizedBox(
                  width: 56,
                  height: 48,
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.end,
                    children: [
                      Text('전체', style: cue(14, color: CueColors.muted)),
                      const SizedBox(width: 4),
                      CueIcon('arrow', size: 14, color: CueColors.muted),
                    ],
                  ),
                ),
              ),
            ],
          ),
          for (final item in shown)
            Semantics(
              checked: item.done,
              enabled: !_saving.contains(item.id),
              child: InkWell(
                onTap: _saving.contains(item.id) ? null : () => _toggle(item),
                child: Container(
                  constraints: const BoxConstraints(minHeight: 46),
                  padding: const EdgeInsets.symmetric(vertical: 11),
                  child: Row(
                    children: [
                      Container(
                        width: 22,
                        height: 22,
                        decoration: BoxDecoration(
                          color: item.done ? CueColors.lime : null,
                          borderRadius: BorderRadius.circular(6),
                          border: Border.all(
                            color: item.done
                                ? (CueColors.night ? CueColors.lime : CueColors.ink)
                                : CueColors.flip(const Color(0xFF9EA397)),
                            width: 1.6,
                          ),
                        ),
                        child: item.done
                            ? Center(
                                child: CueIcon(
                                  'check',
                                  size: 14,
                                  color: CueColors.onLime,
                                ),
                              )
                            : null,
                      ),
                      const SizedBox(width: 13),
                      Expanded(
                        child: Text(
                          item.text,
                          style: cue(
                            16,
                            color: item.done ? CueColors.muted : CueColors.ink,
                            decoration: item.done
                                ? TextDecoration.lineThrough
                                : null,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          if (folds)
            InkWell(
              onTap: () => setState(() => _open = !_open),
              child: SizedBox(
                height: 48,
                child: Row(
                  children: [
                    Text(
                      _open ? '접기' : '${items.length - _foldAt}개 더 보기',
                      style: cue(14, color: CueColors.muted),
                    ),
                    const SizedBox(width: 4),
                    RotatedBox(
                      quarterTurns: _open ? 3 : 1,
                      child: CueIcon(
                        'arrow',
                        size: 14,
                        color: CueColors.muted,
                      ),
                    ),
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }
}
