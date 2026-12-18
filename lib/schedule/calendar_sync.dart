import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../data/providers.dart';
import '../data/repositories.dart';
import 'phone_calendar.dart';

/// 받기 and 보내기 between Cue and the phone calendar. Cue events are the
/// source of truth: the phone never deletes or changes them.
class CalendarSync {
  CalendarSync(this._repo, this._phone);
  final ScheduleRepository _repo;
  final PhoneCalendar _phone;

  // Serialize reads and writes together: receive must see ids recorded by send.
  // This queue is per instance; it cannot recover an interrupted phone write.
  Future<void> _pending = Future<void>.value();

  Future<T> _enqueue<T>(Future<T> Function() operation) {
    final result = _pending.then((_) => operation());
    // Keep the queue usable after failure; the caller still receives the error.
    _pending = result.then<void>((_) {}, onError: (Object error, StackTrace stack) {});
    return result;
  }

  static const _calendarKey = 'schedule.phoneCalendarId';
  static const _calendarNameKey = 'schedule.phoneCalendarName';

  /// The calendar 보내기 writes into, once picked.
  Future<String?> savedCalendarId() async => (await SharedPreferences.getInstance()).getString(_calendarKey);

  Future<String?> savedCalendarName() async => (await SharedPreferences.getInstance()).getString(_calendarNameKey);

  Future<void> saveCalendar(String id, String name) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_calendarKey, id);
    await prefs.setString(_calendarNameKey, name);
  }

  /// Replaces the stored phone events with last month through the next 12
  /// months. Copies that Cue sent are left out, so nothing shows twice.
  /// Returns how many were received; null when access was refused.
  Future<int?> receive({DateTime? now}) => _enqueue(() async {
    if (!await _phone.requestAccess(write: false)) return null;
    final n = now ?? DateTime.now();
    final from = DateTime(n.year, n.month - 1, 1);
    final to = DateTime(n.year, n.month + 12, 1);
    final ours = {for (final e in await _repo.allEvents()) ?e.phoneEventId};
    final events = [
      for (final i in await _phone.read(from, to))
        if (!ours.contains(i.eventId)) i.toEvent(),
    ];
    await _repo.replacePhoneEvents(events);
    return events.length;
  });

  /// Writes Cue events into [calendarId]: new ones are added, changed ones
  /// updated, ones missing on the phone added again, deleted ones removed.
  /// Returns how many were added or updated; null when access was refused.
  Future<int?> send(String calendarId) => _enqueue(() async {
    if (!await _phone.requestAccess(write: true)) return null;
    for (final id in await _repo.pendingPhoneDeletes()) {
      await _phone.delete(id);
      await _repo.clearPhoneDelete(id);
    }
    var written = 0;
    for (final e in await _repo.allEvents()) {
      if (e.hasProtectedPhoneEvent) continue;
      final phoneId = e.phoneEventId;
      String? id;
      if (phoneId == null) {
        id = await _phone.insert(calendarId, e);
      } else if (e.needsSend) {
        id = await _phone.update(phoneId, e) ? phoneId : await _phone.insert(calendarId, e);
      } else if (!await _phone.exists(phoneId)) {
        id = await _phone.insert(calendarId, e);
      }
      if (id != null) {
        await _repo.markSent(e.id, id, DateTime.now());
        written++;
      }
    }
    return written;
  });
}

final calendarSyncProvider = Provider<CalendarSync>((ref) => CalendarSync(ref.watch(scheduleRepositoryProvider), ref.watch(phoneCalendarProvider)));
