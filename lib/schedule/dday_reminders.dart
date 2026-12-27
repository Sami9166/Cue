import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:flutter_timezone/flutter_timezone.dart';
import 'package:timezone/data/latest_all.dart' as tzdata;
import 'package:timezone/timezone.dart' as tz;

import '../data/repositories.dart';
import '../domain/schedule.dart';

/// Device-local reminders before each Cue event, on the days and at the time
/// the user picks (default 7 days and 1 day before, 08:00), on
/// Android and iOS through `flutter_local_notifications`. The repository is
/// the source of truth: every sync replaces all pending reminders.
/// Phone events and todos are excluded.
class DdayReminders {
  /// Days before an event a reminder can come, far to near.
  static const leadChoices = {7: '7일 전', 5: '5일 전', 3: '3일 전', 1: '1일 전'};
  static const defaultLeads = [7, 1];
  static const _leadsKey = 'cue.schedule_reminders.leads';
  static const _enabledKey = 'cue.schedule_reminders.enabled';
  static const _minuteKey = 'cue.schedule_reminders.minute';
  static const _askedKey = 'cue.schedule_reminders.asked';
  static const defaultMinute = 8 * 60;

  final _plugin = FlutterLocalNotificationsPlugin();
  Future<void> _pending = Future.value();
  Future<bool>? _ready;
  Future<void> Function()? _onOpen;
  String? _openedDay;

  bool get _supported => !kIsWeb && (defaultTargetPlatform == TargetPlatform.android || defaultTargetPlatform == TargetPlatform.iOS);

  /// Android never raises an existing channel, so the banner needed a new id.
  static const _silentChannel = 'cue_dday_silent_v1';
  static const _details = NotificationDetails(
    android: AndroidNotificationDetails('cue_dday_v2', 'D-day 알림', importance: Importance.high, priority: Priority.high, playSound: false, enableVibration: false, icon: 'ic_notification_cue'),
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
        await _plugin
            .resolvePlatformSpecificImplementation<AndroidFlutterLocalNotificationsPlugin>()
            ?.deleteNotificationChannel(channelId: _silentChannel);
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
  Future<String?> _enqueue(Future<String?> Function() operation) {
    final result = _pending.then((_) => operation());
    _pending = result.then<void>((_) {}, onError: (Object _, StackTrace __) {});
    return result;
  }

  /// The user's choice in Cue; the device permission is separate ([deviceAllows]).
  Future<bool> isEnabled() async =>
      (await SharedPreferences.getInstance()).getBool(_enabledKey) ?? true;

  /// The device permission, read without a dialog: true when allowed, false
  /// when blocked after Cue asked, null when not asked yet or unknown.
  Future<bool?> deviceAllows() async {
    if (!_supported) return null;
    try {
      await _init();
      final android = _plugin.resolvePlatformSpecificImplementation<AndroidFlutterLocalNotificationsPlugin>();
      final ios = _plugin.resolvePlatformSpecificImplementation<IOSFlutterLocalNotificationsPlugin>();
      final on = android != null ? await android.areNotificationsEnabled() : (await ios?.checkPermissions())?.isEnabled;
      if (on ?? true) return on;
      return (await SharedPreferences.getInstance()).getBool(_askedKey) ?? false ? false : null;
    } catch (e) {
      debugPrint('D-day permission: $e');
      return null;
    }
  }

  /// Ask once after onboarding, even when no events have been created yet.
  Future<void> requestAfterOnboarding(ScheduleRepository repository) async {
    if (!_supported) return;
    await _enqueue(() async {
      try {
        if (!await isEnabled()) return null;
        await _init();
        final allowed = await deviceAllows() ?? await _askPermission();
        if (allowed) await _sync(repository, requestPermission: false);
      } catch (e) {
        debugPrint('D-day onboarding permission: $e');
      }
      return null;
    });
  }

  Future<String?> setEnabled(ScheduleRepository repository, bool enabled) =>
      _enqueue(() async {
        try {
          final prefs = await SharedPreferences.getInstance();
          if (!enabled) {
            if (!await prefs.setBool(_enabledKey, false)) {
              throw StateError('Failed to save reminder preference');
            }
            if (_supported) {
              await _init();
              await _plugin.cancelAllPendingNotifications();
            }
            return null;
          }
          if (!_supported) return '이 기기에서는 일정 알림을 사용할 수 없어요.';
          await _init();
          // Saved even if the device refuses: allowing it later turns them on.
          if (!await prefs.setBool(_enabledKey, true)) {
            throw StateError('Failed to save reminder preference');
          }
          if (!await _askPermission()) {
            await _plugin.cancelAllPendingNotifications();
            return '알림은 기기 설정에서 허용해 주세요.';
          }
          return await _sync(repository, requestPermission: false);
        } catch (e) {
          debugPrint('D-day preference: $e');
          return '일정 알림 설정을 저장하지 못했어요.';
        }
      });

  /// Minutes after midnight when reminders arrive.
  Future<int> reminderMinute() async {
    final saved = (await SharedPreferences.getInstance()).getInt(_minuteKey);
    return saved != null && saved >= 0 && saved < 24 * 60 ? saved : defaultMinute;
  }

  Future<String?> setReminderMinute(ScheduleRepository repository, int minute) =>
      _enqueue(() async {
        try {
          if (!await (await SharedPreferences.getInstance()).setInt(_minuteKey, minute)) {
            throw StateError('Failed to save reminder time');
          }
        } catch (e) {
          debugPrint('D-day time: $e');
          return '알림 시간을 저장하지 못했어요.';
        }
        return await _sync(repository, requestPermission: false);
      });

  /// Chosen days before an event, far to near; never empty.
  Future<List<int>> reminderLeads() async {
    final saved = (await SharedPreferences.getInstance()).getStringList(_leadsKey);
    final leads = [
      for (final lead in leadChoices.keys)
        if (saved?.contains('$lead') ?? defaultLeads.contains(lead)) lead,
    ];
    return leads.isEmpty ? defaultLeads : leads;
  }

  Future<String?> setReminderLeads(ScheduleRepository repository, List<int> leads) =>
      _enqueue(() async {
        try {
          final valid = [for (final lead in leadChoices.keys) if (leads.contains(lead)) '$lead'];
          if (valid.isEmpty) throw ArgumentError('No reminder day');
          if (!await (await SharedPreferences.getInstance()).setStringList(_leadsKey, valid)) {
            throw StateError('Failed to save reminder days');
          }
        } catch (e) {
          debugPrint('D-day leads: $e');
          return '알림 날짜를 저장하지 못했어요.';
        }
        return await _sync(repository, requestPermission: false);
      });

  /// '7일 전, 1일 전'.
  static String leadsLabel(List<int> leads) => [for (final lead in leads) leadChoices[lead]!].join(', ');

  /// '오전 8시', '오후 9시 30분'.
  static String timeLabel(int minute) {
    final hour = minute ~/ 60;
    final hour12 = hour % 12 == 0 ? 12 : hour % 12;
    final suffix = hour < 12 ? '오전' : '오후';
    final minutes = minute % 60;
    return '$suffix $hour12시${minutes == 0 ? '' : ' $minutes분'}';
  }

  Future<String?> sync(ScheduleRepository repository, {bool requestPermission = false}) =>
      _enqueue(() => _sync(repository, requestPermission: requestPermission));

  static DateTime _at(CueEvent event, int lead, int minute) {
    final day = dayOf(event.day);
    return DateTime(day.year, day.month, day.day - lead, minute ~/ 60, minute % 60);
  }

  static String _notificationBody(CueEvent event, int lead) {
    final date = dayOf(event.day);
    final minute = event.startMinute;
    final time = minute == null ? '종일' : timeLabel(minute);
    if (lead == 1) return minute == null ? '내일 종일' : '내일 $time';
    return '$lead일 뒤, ${date.month}월 ${date.day}일 $time';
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
    await (await SharedPreferences.getInstance()).setBool(_askedKey, true);
    final android = _plugin.resolvePlatformSpecificImplementation<AndroidFlutterLocalNotificationsPlugin>();
    if (android != null) return await android.requestNotificationsPermission() ?? false;
    final ios = _plugin.resolvePlatformSpecificImplementation<IOSFlutterLocalNotificationsPlugin>();
    return await ios?.requestPermissions(alert: true, badge: false, sound: false) ?? false;
  }

  Future<String?> _sync(ScheduleRepository repository, {required bool requestPermission}) async {
    if (!_supported) return null;
    try {
      await _init();
      if (!await isEnabled()) {
        await _plugin.cancelAllPendingNotifications();
        return null;
      }
      var events = await repository.allEvents();
      final now = DateTime.now();
      final minute = await reminderMinute();
      final leads = await reminderLeads();
      bool due(CueEvent e, int lead) {
        final at = _at(e, lead, minute);
        return at.isAfter(now) && !at.isBefore(e.createdAt);
      }

      final hasFuture = events.any((e) => leads.any((lead) => due(e, lead)));
      // A quiet sync only schedules what the device will show.
      var allowed = requestPermission || await deviceAllows() == true;
      if (requestPermission && hasFuture) {
        // Ask once; after a refusal only the device settings can change it.
        allowed = await deviceAllows() ?? await _askPermission();
        // A permission dialog can outlive an edit or deletion elsewhere.
        events = await repository.allEvents();
      }
      await _plugin.cancelAllPendingNotifications();
      if (!allowed) return requestPermission ? '알림은 기기 설정에서 허용해 주세요.' : null;
      for (final e in events) {
        for (final lead in leads) {
          if (!due(e, lead)) continue;
          await _plugin.zonedSchedule(
            id: _id(e.id, lead),
            scheduledDate: tz.TZDateTime.from(_at(e, lead, minute), tz.local),
            notificationDetails: _details,
            androidScheduleMode: AndroidScheduleMode.inexactAllowWhileIdle,
            title: e.title,
            body: _notificationBody(e, lead),
            payload: e.day,
          );
        }
      }
    } catch (e) {
      debugPrint('D-day sync: $e');
      return '일정 알림을 설정하지 못했어요.';
    }
    return null;
  }
}

final ddayRemindersProvider = Provider<DdayReminders>((ref) => DdayReminders());
