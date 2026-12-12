import 'package:device_calendar_plus/device_calendar_plus.dart';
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

/// The phone calendar, on Android and iOS through `device_calendar_plus`.
abstract interface class PhoneCalendar {
  /// Asks for calendar access. [write] is kept for callers; both platforms
  /// grant reading and writing together. False when refused.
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

class PluginPhoneCalendar implements PhoneCalendar {
  DeviceCalendar get _cal => DeviceCalendar.instance;

  Future<T> _guard<T>(Future<T> Function() body) async {
    try {
      return await body();
    } on DeviceCalendarException catch (e) {
      throw CalendarException(e.message);
    } on PlatformException catch (e) {
      throw CalendarException(e.message ?? e.code);
    } on MissingPluginException {
      throw const CalendarException('이 기기에서는 캘린더를 쓸 수 없어요.');
    }
  }

  /// Timed events last an hour; all-day events cover their one day.
  static (DateTime, DateTime) _span(CueEvent e) {
    final d = dayOf(e.day);
    if (e.startMinute == null) return (DateTime(d.year, d.month, d.day), DateTime(d.year, d.month, d.day + 1));
    final start = DateTime(d.year, d.month, d.day, e.startMinute! ~/ 60, e.startMinute! % 60);
    return (start, start.add(const Duration(hours: 1)));
  }

  @override
  Future<bool> requestAccess({required bool write}) => _guard(() async => await _cal.requestPermissions() == CalendarPermissionStatus.granted);

  @override
  Future<List<PhoneCalendarInfo>> calendars() => _guard(() async {
        final all = (await _cal.listCalendars()).where((c) => !c.readOnly && !c.hidden).toList()
          ..sort((a, b) => a.isPrimary == b.isPrimary ? a.name.compareTo(b.name) : (a.isPrimary ? -1 : 1));
        return [for (final c in all) PhoneCalendarInfo(id: c.id, name: c.name, account: c.accountName ?? '')];
      });

  @override
  Future<List<PhoneInstance>> read(DateTime from, DateTime to) => _guard(() async {
        final visible = [for (final c in await _cal.listCalendars()) if (!c.hidden) c.id];
        if (visible.isEmpty) return const <PhoneInstance>[];
        final events = await _cal.listEvents(from, to, calendarIds: visible)
          ..sort((a, b) => a.startDate.compareTo(b.startDate));
        return [
          for (final e in events)
            PhoneInstance(
              eventId: e.eventId,
              title: e.title,
              day: dayKey(DateTime(e.startDate.year, e.startDate.month, e.startDate.day)),
              startMinute: e.isAllDay ? null : e.startDate.toLocal().hour * 60 + e.startDate.toLocal().minute,
              place: (e.location?.trim().isEmpty ?? true) ? null : e.location,
            ),
        ];
      });

  @override
  Future<String> insert(String calendarId, CueEvent event) => _guard(() {
        final (start, end) = _span(event);
        return _cal.createEvent(
          calendarId: calendarId,
          title: event.title,
          startDate: start,
          endDate: end,
          isAllDay: event.allDay,
          location: (event.place?.isEmpty ?? true) ? null : event.place,
        );
      });

  @override
  Future<bool> update(String eventId, CueEvent event) => _guard(() async {
        if (await _cal.getEvent(eventId) == null) return false;
        final (start, end) = _span(event);
        await _cal.updateEvent(
          instanceId: eventId,
          title: event.title,
          startDate: start,
          endDate: end,
          isAllDay: event.allDay,
          location: (event.place?.isEmpty ?? true) ? const Patch.clear() : Patch.set(event.place!),
        );
        return true;
      });

  @override
  Future<bool> exists(String eventId) => _guard(() async => await _cal.getEvent(eventId) != null);

  @override
  Future<void> delete(String eventId) => _guard(() async {
        try {
          await _cal.deleteEvent(instanceId: eventId);
        } on DeviceCalendarException catch (e) {
          if (e.errorCode != DeviceCalendarError.notFound) rethrow;
        }
      });
}

final phoneCalendarProvider = Provider<PhoneCalendar>((ref) => PluginPhoneCalendar());
