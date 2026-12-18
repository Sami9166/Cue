import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_timezone/flutter_timezone.dart';
import 'package:timezone/data/latest_all.dart' as tzdata;
import 'package:timezone/timezone.dart' as tz;

import '../data/repositories.dart';
import '../domain/schedule.dart';

/// Device-local 08:00 reminders 7 days and 1 day before each Cue event, on
/// Android and iOS through `flutter_local_notifications`. The repository is
/// the source of truth: every sync replaces all pending reminders.
/// Phone events and todos are excluded.
class DdayReminders {
  static const _leads = [7, 1];
  static const _hour = 8;

  final _plugin = FlutterLocalNotificationsPlugin();
  Future<void> _pending = Future.value();
  Future<bool>? _ready;
  Future<void> Function()? _onOpen;
  String? _openedDay;

  bool get _supported => !kIsWeb && (defaultTargetPlatform == TargetPlatform.android || defaultTargetPlatform == TargetPlatform.iOS);

  static const _details = NotificationDetails(
    // Same id as the old native channel, so the user's channel choices stay.
    android: AndroidNotificationDetails('cue_dday_silent_v1', 'D-day 알림', importance: Importance.low, priority: Priority.low, icon: 'ic_notification_cue'),
    iOS: DarwinNotificationDetails(presentSound: false),
  );

  Future<bool> _init() => _ready ??= () async {
        tzdata.initializeTimeZones();
        try {
          tz.setLocalLocation(tz.getLocation((await FlutterTimezone.getLocalTimezone()).identifier));
        } catch (e) {
          debugPrint('D-day time zone: $e');
        }
        await _plugin.initialize(
          settings: const InitializationSettings(
            android: AndroidInitializationSettings('ic_notification_cue'),
            iOS: DarwinInitializationSettings(requestAlertPermission: false, requestBadgePermission: false, requestSoundPermission: false),
          ),
          onDidReceiveNotificationResponse: (response) async {
            _openedDay = response.payload;
            await _onOpen?.call();
          },
        );
        final launch = await _plugin.getNotificationAppLaunchDetails();
        if (launch?.didNotificationLaunchApp ?? false) _openedDay = launch!.notificationResponse?.payload;
        return true;
      }();

  void listenForOpen(Future<void> Function() onOpen) {
    if (!_supported) return;
    _onOpen = onOpen;
    unawaited(_init().catchError((Object e) {
      debugPrint('D-day init: $e');
      return false;
    }));
  }

  void stopListening() => _onOpen = null;

  Future<String?> takeOpenedDay() async {
    if (!_supported) return null;
    try {
      await _init();
    } catch (e) {
      debugPrint('D-day open: $e');
      return null;
    }
    final day = _openedDay;
    _openedDay = null;
    if (day == null || !RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(day)) return null;
    return dayKey(dayOf(day)) == day ? day : null;
  }

  /// Returns a warning without turning a successful event write into a failure.
  /// Serialize refreshes and read the latest records when each refresh starts.
  Future<String?> sync(ScheduleRepository repository, {bool requestPermission = false}) {
    final result = _pending.then((_) => _sync(repository, requestPermission: requestPermission));
    _pending = result.then((_) {});
    return result;
  }

  static DateTime _at(CueEvent event, int lead) {
    final day = dayOf(event.day);
    return DateTime(day.year, day.month, day.day - lead, _hour);
  }

  static String _notificationBody(CueEvent event, int lead) {
    final date = dayOf(event.day);
    final minute = event.startMinute;
    final time = minute == null
        ? '종일'
        : () {
            final hour = minute ~/ 60;
            final hour12 = hour % 12 == 0 ? 12 : hour % 12;
            final suffix = hour < 12 ? '오전' : '오후';
            final minutes = minute % 60;
            return '$suffix $hour12시${minutes == 0 ? '' : ' $minutes분'}';
          }();
    if (lead == 1) return minute == null ? '내일 종일' : '내일 $time';
    return '일주일 뒤, ${date.month}월 ${date.day}일 $time';
  }

  /// A stable notification id per event and lead (FNV-1a, 31 bits).
  static int _id(String eventId, int lead) {
    var h = 0x811c9dc5;
    for (final c in '$eventId|$lead'.codeUnits) {
      h = ((h ^ c) * 0x01000193) & 0xffffffff;
    }
    return h & 0x7fffffff;
  }

  Future<bool> _askPermission() async {
    final android = _plugin.resolvePlatformSpecificImplementation<AndroidFlutterLocalNotificationsPlugin>();
    if (android != null) return await android.requestNotificationsPermission() ?? false;
    final ios = _plugin.resolvePlatformSpecificImplementation<IOSFlutterLocalNotificationsPlugin>();
    return await ios?.requestPermissions(alert: true, badge: false, sound: false) ?? false;
  }

  Future<String?> _sync(ScheduleRepository repository, {required bool requestPermission}) async {
    if (!_supported) return null;
    try {
      await _init();
      var events = await repository.allEvents();
      final now = DateTime.now();
      bool due(CueEvent e, int lead) {
        final at = _at(e, lead);
        return at.isAfter(now) && !at.isBefore(e.createdAt);
      }

      final hasFuture = events.any((e) => _leads.any((lead) => due(e, lead)));
      var allowed = true;
      if (requestPermission && hasFuture) {
        allowed = await _askPermission();
        // A permission dialog can outlive an edit or deletion elsewhere.
        events = await repository.allEvents();
      }
      await _plugin.cancelAllPendingNotifications();
      for (final e in events) {
        for (final lead in _leads) {
          if (!due(e, lead)) continue;
          await _plugin.zonedSchedule(
            id: _id(e.id, lead),
            scheduledDate: tz.TZDateTime.from(_at(e, lead), tz.local),
            notificationDetails: _details,
            androidScheduleMode: AndroidScheduleMode.inexactAllowWhileIdle,
            title: e.title,
            body: _notificationBody(e, lead),
            payload: e.day,
          );
        }
      }
      if (requestPermission && hasFuture && !allowed) return '알림은 설정에서 허용해 주세요.';
    } catch (e) {
      debugPrint('D-day sync: $e');
      return '일정 알림을 설정하지 못했어요.';
    }
    return null;
  }
}

final ddayRemindersProvider = Provider<DdayReminders>((ref) => DdayReminders());
