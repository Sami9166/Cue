import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../domain/schedule.dart';

class CalendarException implements Exception {
  const CalendarException(this.message);
  final String message;
  @override
  String toString() => 'CalendarException: $message';
}

class PhoneCalendarInfo {
  const PhoneCalendarInfo({required this.id, required this.name, required this.account});
  final String id;
  final String name;
  final String account;
}

/// One instance read from the phone. [eventId] is the event row; a recurring
/// event has many instances with the same [eventId].
class PhoneInstance {
  const PhoneInstance({required this.eventId, required this.title, required this.day, this.startMinute, this.place});
  final String eventId;
  final String title;
  final String day;
  final int? startMinute;
  final String? place;

  PhoneEvent toEvent() => PhoneEvent(id: '$eventId@$day@${startMinute ?? ''}', title: title, day: day, startMinute: startMinute, place: place);
}

/// The phone calendar. Android implementation: `CueCalendar.kt` on channel `cue/calendar`.
abstract interface class PhoneCalendar {
  /// Asks for READ_CALENDAR, plus WRITE_CALENDAR when [write]. False when refused.
  Future<bool> requestAccess({required bool write});

  /// Calendars that accept new events.
  Future<List<PhoneCalendarInfo>> calendars();

  /// Instances between [from] and [to], recurring events expanded.
  Future<List<PhoneInstance>> read(DateTime from, DateTime to);

  /// Returns the new event id.
  Future<String> insert(String calendarId, CueEvent event);

  /// False when the event is gone from the phone.
  Future<bool> update(String eventId, CueEvent event);

  Future<bool> exists(String eventId);

  Future<void> delete(String eventId);
}

class ChannelPhoneCalendar implements PhoneCalendar {
  static const _ch = MethodChannel('cue/calendar');

  Future<T> _call<T>(String method, [Map<String, Object?> args = const {}]) async {
    try {
      return (await _ch.invokeMethod<T>(method, args)) as T;
    } on PlatformException catch (e) {
      throw CalendarException(e.message ?? e.code);
    } on MissingPluginException {
      throw const CalendarException('이 기기에서는 캘린더를 쓸 수 없어요.');
    }
  }

  /// All-day: UTC midnight of the day. Timed: local wall time.
  static Map<String, Object?> _payload(CueEvent e) {
    final d = dayOf(e.day);
    final start = e.startMinute == null ? DateTime.utc(d.year, d.month, d.day) : DateTime(d.year, d.month, d.day, e.startMinute! ~/ 60, e.startMinute! % 60);
    return {'title': e.title, 'start': start.millisecondsSinceEpoch, 'allDay': e.allDay, 'place': e.place};
  }

  @override
  Future<bool> requestAccess({required bool write}) => _call<bool>('requestAccess', {'write': write});

  @override
  Future<List<PhoneCalendarInfo>> calendars() async => [
        for (final m in await _call<List<Object?>>('calendars'))
          if (m case final Map<Object?, Object?> c) PhoneCalendarInfo(id: c['id']! as String, name: c['name']! as String, account: c['account']! as String),
      ];

  @override
  Future<List<PhoneInstance>> read(DateTime from, DateTime to) async {
    final rows = await _call<List<Object?>>('read', {'from': from.millisecondsSinceEpoch, 'to': to.millisecondsSinceEpoch});
    return [
      for (final m in rows)
        if (m case final Map<Object?, Object?> r) _instance(r),
    ];
  }

  static PhoneInstance _instance(Map<Object?, Object?> r) {
    final ms = (r['start']! as num).toInt();
    final allDay = r['allDay'] == true;
    final t = DateTime.fromMillisecondsSinceEpoch(ms, isUtc: allDay);
    final local = allDay ? t : t.toLocal();
    return PhoneInstance(
      eventId: r['eventId']! as String,
      title: r['title']! as String,
      day: dayKey(DateTime(local.year, local.month, local.day)),
      startMinute: allDay ? null : local.hour * 60 + local.minute,
      place: r['place'] as String?,
    );
  }

  @override
  Future<String> insert(String calendarId, CueEvent event) => _call<String>('insert', {..._payload(event), 'calendarId': calendarId});

  @override
  Future<bool> update(String eventId, CueEvent event) => _call<bool>('update', {..._payload(event), 'id': eventId});

  @override
  Future<bool> exists(String eventId) => _call<bool>('exists', {'id': eventId});

  @override
  Future<void> delete(String eventId) => _call<bool>('delete', {'id': eventId});
}

final phoneCalendarProvider = Provider<PhoneCalendar>((ref) => ChannelPhoneCalendar());
