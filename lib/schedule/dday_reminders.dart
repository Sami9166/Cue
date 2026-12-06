import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data/repositories.dart';
import '../domain/schedule.dart';

/// Android owns the pending alarms, including their reboot recovery snapshot.
/// The repository remains the source of truth. Phone events and todos are excluded.
class DdayReminders {
  static const _channel = MethodChannel('cue/reminders');
  Future<void> _pending = Future.value();
  bool get _supported => !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  void listenForOpen(Future<void> Function() onOpen) {
    if (!_supported) return;
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'opened') await onOpen();
    });
  }

  void stopListening() {
    if (_supported) _channel.setMethodCallHandler(null);
  }

  Future<String?> takeOpenedDay() async {
    if (!_supported) return null;
    try {
      final day = await _channel.invokeMethod<String>('takeOpenedDay');
      if (day == null || !RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(day)) return null;
      return dayKey(dayOf(day)) == day ? day : null;
    } on PlatformException catch (e) {
      debugPrint('D-day open: ${e.code}');
    } on MissingPluginException {
      debugPrint('D-day channel unavailable');
    }
    return null;
  }

  /// Returns a warning without turning a successful event write into a failure.
  /// Serialize refreshes and read the latest records when each refresh starts.
  Future<String?> sync(ScheduleRepository repository, {bool requestPermission = false}) {
    final result = _pending.then((_) => _sync(repository, requestPermission: requestPermission));
    _pending = result.then((_) {});
    return result;
  }

  Future<String?> _sync(ScheduleRepository repository, {required bool requestPermission}) async {
    if (!_supported) return null;
    try {
      var events = await repository.allEvents();
      final now = DateTime.now();
      final hasFuture = events.any(
        (event) => [7, 1].any((days) {
          final day = dayOf(event.day);
          final at = DateTime(day.year, day.month, day.day - days, 8);
          return at.isAfter(now) && !at.isBefore(event.createdAt);
        }),
      );
      if (requestPermission && hasFuture) {
        await _channel.invokeMethod<bool>('requestAccess');
        // A permission dialog can outlive an edit or deletion elsewhere.
        events = await repository.allEvents();
      }
      final allowed = await _channel.invokeMethod<bool>('sync', {
        'events': [
          for (final event in events) {'id': event.id, 'title': event.title, 'day': event.day, 'createdAt': event.createdAt.millisecondsSinceEpoch},
        ],
      });
      if (requestPermission && hasFuture && allowed != true) return '알림은 설정에서 허용해 주세요.';
    } catch (e) {
      debugPrint('D-day sync: $e');
      return '알림 예약을 갱신하지 못했어요.';
    }
    return null;
  }
}

final ddayRemindersProvider = Provider<DdayReminders>((ref) => DdayReminders());
