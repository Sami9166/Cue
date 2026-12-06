import 'dart:async';

import '../support/test_store.dart';
import 'package:cue/domain/schedule.dart';
import 'package:cue/schedule/calendar_sync.dart';
import 'package:cue/schedule/phone_calendar.dart';
import 'package:flutter_test/flutter_test.dart';

// Pauses after a phone-side write (before Cue can record its returned id),
// or after a read snapshot. No platform channel or timing-dependent sleeps.
class FakePhoneCalendar implements PhoneCalendar {
  bool allowed = true;
  bool failNextInsert = false;
  bool failNextRead = false;
  bool failNextDelete = false;
  int insertCalls = 0;
  int readCalls = 0;
  final events = <String, CueEvent>{};
  List<PhoneInstance> external = [];
  final insertEntered = Completer<void>();
  final readEntered = Completer<void>();
  Completer<void>? holdInsert;
  Completer<void>? holdRead;

  @override
  Future<bool> requestAccess({required bool write}) async => allowed;

  @override
  Future<List<PhoneCalendarInfo>> calendars() async => [];

  @override
  Future<String> insert(String calendarId, CueEvent event) async {
    insertCalls++;
    if (failNextInsert) {
      failNextInsert = false;
      throw const CalendarException('insert failed before writing');
    }
    final id = 'phone-$insertCalls';
    events[id] = event;
    if (insertCalls == 1) {
      insertEntered.complete();
      if (holdInsert case final gate?) await gate.future;
    }
    return id;
  }

  @override
  Future<List<PhoneInstance>> read(DateTime from, DateTime to) async {
    readCalls++;
    if (failNextRead) {
      failNextRead = false;
      throw const CalendarException('read failed');
    }
    final snapshot = [
      ...external,
      for (final entry in events.entries)
        PhoneInstance(eventId: entry.key, title: entry.value.title, day: entry.value.day, startMinute: entry.value.startMinute, place: entry.value.place),
    ];
    if (readCalls == 1) {
      readEntered.complete();
      if (holdRead case final gate?) await gate.future;
    }
    return snapshot;
  }

  @override
  Future<bool> update(String eventId, CueEvent event) async {
    if (!events.containsKey(eventId)) return false;
    events[eventId] = event;
    return true;
  }

  @override
  Future<bool> exists(String eventId) async => events.containsKey(eventId);

  @override
  Future<void> delete(String eventId) async {
    if (failNextDelete) {
      failNextDelete = false;
      throw const CalendarException('delete failed');
    }
    events.remove(eventId);
  }
}

void main() {
  late TestStore store;
  late FakePhoneCalendar phone;
  late CalendarSync sync;
  final now = DateTime(2026, 12, 4);
  const day = '2026-12-04';
  const external = PhoneInstance(eventId: 'external', title: 'old', day: day);

  setUp(() {
    store = TestStore();
    phone = FakePhoneCalendar();
    sync = CalendarSync(store.schedule, phone);
  });

  test('overlapping sends create only one phone event', () async {
    await store.schedule.addEvent(title: '촬영', day: day);
    phone.holdInsert = Completer<void>();
    final first = sync.send('calendar');
    await phone.insertEntered.future;
    final second = sync.send('calendar');
    // Drain ready microtasks while the first operation is deliberately held.
    await Future<void>(() {});
    final callsWhileHeld = phone.insertCalls;
    phone.holdInsert!.complete();
    final results = await Future.wait([first, second]);

    expect(callsWhileHeld, 1);
    expect(results, [1, 0]);
    expect(phone.events, hasLength(1));
    expect((await store.schedule.allEvents()).single.phoneEventId, phone.events.keys.single);
  });

  test('receive waits for send mapping and excludes Cue own copy', () async {
    await store.schedule.addEvent(title: '촬영', day: day);
    phone.holdInsert = Completer<void>();
    final sending = sync.send('calendar');
    await phone.insertEntered.future;
    final receiving = sync.receive(now: now);
    await Future<void>(() {});
    phone.holdInsert!.complete();
    await sending;

    expect(await receiving, 0);
    expect(await store.schedule.phoneEventsBetween(day, day), isEmpty);
  });

  test('overlapping receives cannot overwrite newer data with an older snapshot', () async {
    phone.external = [external];
    phone.holdRead = Completer<void>();
    final first = sync.receive(now: now);
    await phone.readEntered.future;
    phone.external = [const PhoneInstance(eventId: 'external', title: 'new', day: day)];
    final second = sync.receive(now: now);
    await Future<void>(() {});
    phone.holdRead!.complete();
    await Future.wait([first, second]);

    expect((await store.schedule.phoneEventsBetween(day, day)).single.title, 'new');
  });

  test('a failed send reports its error and does not block the next queued send', () async {
    await store.schedule.addEvent(title: '촬영', day: day);
    phone.failNextInsert = true;
    final failure = expectLater(sync.send('calendar'), throwsA(isA<CalendarException>()));
    final retry = sync.send('calendar');
    await failure;

    expect(await retry, 1);
    expect(phone.events, hasLength(1));
    expect(await sync.send('calendar'), 0);
  });

  test('failed receive preserves cached events and permits retry', () async {
    await store.schedule.replacePhoneEvents([external.toEvent()]);
    phone.failNextRead = true;
    await expectLater(sync.receive(now: now), throwsA(isA<CalendarException>()));
    expect((await store.schedule.phoneEventsBetween(day, day)).single.title, 'old');

    phone.external = [const PhoneInstance(eventId: 'external', title: 'new', day: day)];
    expect(await sync.receive(now: now), 1);
    expect((await store.schedule.phoneEventsBetween(day, day)).single.title, 'new');
  });

  test('failed phone deletion remains pending until a successful retry', () async {
    final event = await store.schedule.addEvent(title: '촬영', day: day);
    await sync.send('calendar');
    await store.schedule.deleteEvent(event.id);
    phone.failNextDelete = true;
    await expectLater(sync.send('calendar'), throwsA(isA<CalendarException>()));
    expect(await store.schedule.pendingPhoneDeletes(), ['phone-1']);
    expect(phone.events, hasLength(1));

    expect(await sync.send('calendar'), 0);
    expect(await store.schedule.pendingPhoneDeletes(), isEmpty);
    expect(phone.events, isEmpty);
  });

  test('refused access returns null and does not block a later request', () async {
    await store.schedule.addEvent(title: '촬영', day: day);
    phone.allowed = false;
    expect(await sync.send('calendar'), isNull);
    expect(await sync.receive(now: now), isNull);
    expect(phone.insertCalls, 0);
    expect(phone.readCalls, 0);

    phone.allowed = true;
    expect(await sync.send('calendar'), 1);
  });
}
