import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../domain/schedule.dart';
import '../domain/script.dart';
import 'providers.dart';

/// One row of the 일정 list: a Cue event (with [event]) or a phone event.
class ScheduleItem {
  const ScheduleItem({required this.day, this.startMinute, required this.title, this.sub, this.subIsLink = false, this.event, this.phone, this.scriptId, this.sceneIndex = 0});

  final String day;
  final int? startMinute;
  final String title;

  /// Cue: the script scene ("Audition 씬 01") or the place. Phone: the place.
  final String? sub;
  final bool subIsLink;
  final CueEvent? event;

  /// Set for a phone event.
  final PhoneEvent? phone;

  /// Set when the linked script still exists.
  final String? scriptId;
  final int sceneIndex;

  bool get isCue => event != null;
}

Future<List<ScheduleItem>> _items(Ref ref, List<CueEvent> cue, List<PhoneEvent> phone) async {
  final repo = ref.read(scriptRepositoryProvider);
  final scripts = <String, Script?>{};
  final out = <ScheduleItem>[];
  for (final e in cue) {
    final s = e.scriptId == null ? null : scripts.containsKey(e.scriptId) ? scripts[e.scriptId] : scripts[e.scriptId!] = await repo.getScript(e.scriptId!);
    // Events link a script; older ones also kept a scene. Otherwise resume where reading stopped.
    final i = s == null ? 0 : s.scenes.indexWhere((x) => x.id == (e.sceneId ?? s.lastSceneId)).clamp(0, s.scenes.length - 1);
    out.add(ScheduleItem(
      day: e.day,
      startMinute: e.startMinute,
      title: e.title,
      sub: s != null ? s.title : e.place,
      subIsLink: s != null,
      event: e,
      scriptId: s?.id,
      sceneIndex: i,
    ));
  }
  // A phone event linked to a script shows once, as its Cue event.
  final linked = {for (final e in await ref.read(scheduleRepositoryProvider).allEvents()) ?e.phoneEventId};
  for (final p in phone) {
    if (linked.contains(p.eventId)) continue;
    out.add(ScheduleItem(day: p.day, startMinute: p.startMinute, title: p.title, sub: p.place, phone: p));
  }
  int byTime(int? a, int? b) => a == b ? 0 : a == null ? -1 : b == null ? 1 : a.compareTo(b);
  return out..sort((a, b) => a.day != b.day ? a.day.compareTo(b.day) : byTime(a.startMinute, b.startMinute));
}

/// Items between two days (inclusive), grouped by day.
final scheduleRangeProvider = FutureProvider.autoDispose.family<Map<String, List<ScheduleItem>>, (String, String)>((ref, range) async {
  final repo = ref.watch(scheduleRepositoryProvider);
  final items = await _items(ref, await repo.eventsBetween(range.$1, range.$2), await repo.phoneEventsBetween(range.$1, range.$2));
  final byDay = <String, List<ScheduleItem>>{};
  for (final i in items) {
    (byDay[i.day] ??= []).add(i);
  }
  return byDay;
});

/// The next three items after [day], within 60 days.
final upcomingProvider = FutureProvider.autoDispose.family<List<ScheduleItem>, String>((ref, day) async {
  final repo = ref.watch(scheduleRepositoryProvider);
  final d = dayOf(day);
  final from = dayKey(d.add(const Duration(days: 1)));
  final to = dayKey(DateTime(d.year, d.month, d.day + 60));
  return (await _items(ref, await repo.eventsBetween(from, to), await repo.phoneEventsBetween(from, to))).take(3).toList();
});

/// Home: the next three items from [day] on, within 60 days.
final homeUpcomingProvider = FutureProvider.autoDispose.family<List<ScheduleItem>, String>((ref, day) async {
  final repo = ref.watch(scheduleRepositoryProvider);
  final d = dayOf(day);
  final to = dayKey(DateTime(d.year, d.month, d.day + 60));
  return (await _items(ref, await repo.eventsBetween(day, to), await repo.phoneEventsBetween(day, to))).take(3).toList();
});

/// The D-day card: the first Cue event from today on.
final nextCueEventProvider = FutureProvider.autoDispose<ScheduleItem?>((ref) async {
  final e = await ref.watch(scheduleRepositoryProvider).nextEvent(dayKey(DateTime.now()));
  return e == null ? null : (await _items(ref, [e], const [])).first;
});

final todosProvider = FutureProvider.autoDispose.family<List<Todo>, String>((ref, day) => ref.watch(scheduleRepositoryProvider).todosFor(day));

void refreshSchedule(WidgetRef ref) {
  ref.invalidate(scheduleRangeProvider);
  ref.invalidate(upcomingProvider);
  ref.invalidate(homeUpcomingProvider);
  ref.invalidate(nextCueEventProvider);
  ref.invalidate(todosProvider);
}
