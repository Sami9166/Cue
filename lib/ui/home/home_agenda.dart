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
import '../schedule/event_sheet.dart' show dayLabel, showEventSheet;

/// Home previews the same events and tasks as the schedule tab.
class HomeAgenda extends ConsumerWidget {
  const HomeAgenda({super.key, required this.day, required this.event, required this.todos, required this.hasError});
  final String day;
  final ScheduleItem? event;
  final List<Todo> todos;
  final bool hasError;

  Future<void> _openEvent(BuildContext context, WidgetRef ref, ScheduleItem item) async {
    try {
      if (item.scriptId case final id?) {
        final repo = ref.read(scriptRepositoryProvider);
        final script = await repo.getScript(id);
        if (!context.mounted) return;
        if (script != null && script.scenes.isNotEmpty) {
          final found = script.scenes.indexWhere((scene) => scene.id == item.event?.sceneId);
          final index = found < 0 ? 0 : found;
          await repo.markOpened(id, script.scenes[index].id);
          if (!context.mounted) return;
          refreshData(ref);
          context.push('/script/$id/read/$index');
          return;
        }
      }
      if (!context.mounted) return;
      final result = await showEventSheet(context, ref, day: dayOf(item.day), event: item.event);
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
      if (event case final item?)
        Padding(
          padding: const EdgeInsets.only(top: 24),
          child: _HomeDday(item: item, today: dayOf(day), onTap: () => _openEvent(context, ref, item)),
        ),
      if (todos.isNotEmpty) _TodayTodos(day: day, items: todos),
      if (hasError) RowLink(icon: 'calendar', title: '일정을 불러오지 못했어요.', sub: '다시 시도', onTap: () => refreshSchedule(ref)),
    ],
  );
}

/// Approved card: 96 high, 76px clapper, quiet badge and 17px title.
class _HomeDday extends StatelessWidget {
  const _HomeDday({required this.item, required this.today, required this.onTap});
  final ScheduleItem item;
  final DateTime today;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final date = dayOf(item.day);
    final days = DateTime.utc(date.year, date.month, date.day).difference(DateTime.utc(today.year, today.month, today.day)).inDays;
    final badge = days == 0 ? 'D-DAY' : 'D-$days';
    final time = item.startMinute == null ? '종일' : hhmm(item.startMinute!);
    return Material(
      color: CueColors.cream,
      borderRadius: BorderRadius.circular(CueRadius.lg),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Stack(
          children: [
            Positioned(right: 0, top: 10, width: 76, height: 76, child: Image.asset('assets/illustrations/clapper.png', excludeFromSemantics: true)),
            ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 96),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 12, 80, 12),
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Row(
                      children: [
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 2),
                          decoration: BoxDecoration(color: const Color(0xA8FFFFFF), borderRadius: BorderRadius.circular(8)),
                          child: Text(badge, style: cue(14, weight: FontWeight.w700)),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            item.title,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: cue(17, weight: FontWeight.w700, height: 24 / 17, spacing: 0),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 2),
                    Text(
                      '${dayLabel(date)}, $time',
                      style: cue(14, height: 20 / 14, color: const Color(0xFF514E43)),
                    ),
                  ],
                ),
              ),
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

class _TodayTodosState extends ConsumerState<_TodayTodos> {
  final _saving = <String>{};

  Future<void> _toggle(Todo item) async {
    if (!_saving.add(item.id)) return;
    setState(() {});
    try {
      await ref.read(scheduleRepositoryProvider).setTodoDone(item.id, !item.done);
      if (mounted) refreshSchedule(ref);
    } catch (_) {
      if (mounted) toast(context, '할 일을 저장하지 못했어요.');
    } finally {
      if (mounted) setState(() => _saving.remove(item.id));
    }
  }

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: 22),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text('오늘 할 일', style: cue(19, weight: FontWeight.w700, spacing: -0.6)),
            InkWell(
              borderRadius: BorderRadius.circular(8),
              // A new request also refreshes a retained schedule branch at the same URL.
              onTap: () => context.go('/schedule?day=${widget.day}', extra: DateTime.now().microsecondsSinceEpoch),
              child: SizedBox(
                width: 56,
                height: 48,
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.end,
                  children: [
                    Text('전체', style: cue(14, color: CueColors.muted)),
                    const SizedBox(width: 4),
                    const CueIcon('arrow', size: 14, color: CueColors.muted),
                  ],
                ),
              ),
            ),
          ],
        ),
        for (final item in widget.items.take(2))
          Semantics(
            checked: item.done,
            enabled: !_saving.contains(item.id),
            child: InkWell(
              onTap: _saving.contains(item.id) ? null : () => _toggle(item),
              child: Container(
                constraints: const BoxConstraints(minHeight: 52),
                decoration: const BoxDecoration(
                  border: Border(bottom: BorderSide(color: CueColors.line)),
                ),
                padding: const EdgeInsets.symmetric(vertical: 12),
                child: Row(
                  children: [
                    Container(
                      width: 22,
                      height: 22,
                      decoration: BoxDecoration(
                        color: item.done ? CueColors.ink : null,
                        borderRadius: BorderRadius.circular(7),
                        border: item.done ? null : Border.all(color: CueColors.border, width: 1.5),
                      ),
                      child: item.done ? const Center(child: CueIcon('check', size: 14, color: Colors.white)) : null,
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Text(
                        item.text,
                        style: cue(15, color: item.done ? CueColors.muted : CueColors.ink, decoration: item.done ? TextDecoration.lineThrough : null),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
      ],
    ),
  );
}
