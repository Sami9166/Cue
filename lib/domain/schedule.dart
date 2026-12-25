/// A calendar day as stored: "YYYY-MM-DD".
String dayKey(DateTime d) => '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

DateTime dayOf(String key) {
  final p = key.split('-');
  return DateTime(int.parse(p[0]), int.parse(p[1]), int.parse(p[2]));
}

/// "14:00" for 840 minutes.
String hhmm(int minutes) => '${(minutes ~/ 60).toString().padLeft(2, '0')}:${(minutes % 60).toString().padLeft(2, '0')}';

/// A local event, optionally linked to a phone original or a Cue export.
class CueEvent {
  const CueEvent({
    required this.id,
    required this.title,
    required this.day,
    this.startMinute,
    this.place,
    this.scriptId,
    this.sceneId,
    this.phoneEventId,
    this.ownsPhoneEvent = false,
    this.sentAt,
    required this.createdAt,
    required this.updatedAt,
  });

  final String id;
  final String title;

  /// [dayKey] form.
  final String day;

  /// Minutes after midnight; null for an all-day event.
  final int? startMinute;
  final String? place;
  final String? scriptId;
  final String? sceneId;
  final String? phoneEventId;
  final bool ownsPhoneEvent;
  bool get hasProtectedPhoneEvent => phoneEventId != null && !ownsPhoneEvent;
  final DateTime? sentAt;
  final DateTime createdAt;
  final DateTime updatedAt;

  bool get allDay => startMinute == null;

  /// Changed in Cue since it was last sent (or never sent).
  bool get needsSend => phoneEventId == null || sentAt == null || updatedAt.isAfter(sentAt!);

  CueEvent copyWith({
    String? title,
    String? day,
    int? Function()? startMinute,
    String? Function()? place,
    String? Function()? scriptId,
    String? Function()? sceneId,
    String? Function()? phoneEventId,
    DateTime? Function()? sentAt,
    DateTime? updatedAt,
  }) =>
      CueEvent(
        id: id,
        title: title ?? this.title,
        day: day ?? this.day,
        startMinute: startMinute == null ? this.startMinute : startMinute(),
        place: place == null ? this.place : place(),
        scriptId: scriptId == null ? this.scriptId : scriptId(),
        sceneId: sceneId == null ? this.sceneId : sceneId(),
        phoneEventId: phoneEventId == null ? this.phoneEventId : phoneEventId(),
        ownsPhoneEvent: ownsPhoneEvent,
        sentAt: sentAt == null ? this.sentAt : sentAt(),
        createdAt: createdAt,
        updatedAt: updatedAt ?? this.updatedAt,
      );
}

/// An event received from the phone calendar, replaced on every 받기. Cue can
/// dismiss an instance locally without writing to the original calendar.
/// [id] is the phone's instance key (event id + start).
class PhoneEvent {
  const PhoneEvent({required this.id, required this.title, required this.day, this.startMinute, this.place});

  final String id;
  final String title;
  final String day;
  final int? startMinute;
  final String? place;

  bool get allDay => startMinute == null;

  /// The phone's event row; [id] is "eventId@day@start", one per instance.
  String get eventId => id.split('@').first;
}

/// A todo for one day. [seq] keeps the order it was added in.
class Todo {
  const Todo({required this.id, required this.day, required this.text, this.done = false, required this.seq, required this.createdAt});

  static const maxLength = 40;

  final String id;
  final String day;
  final String text;
  final bool done;
  final int seq;
  final DateTime createdAt;

  Todo copyWith({String? text, bool? done}) => Todo(id: id, day: day, text: text ?? this.text, done: done ?? this.done, seq: seq, createdAt: createdAt);
}
