/// Offsets are UTF-16 indexes into Paragraph.text, end exclusive.
class Highlight {
  const Highlight({
    required this.id,
    required this.scriptId,
    required this.paragraphId,
    required this.start,
    required this.end,
    required this.createdAt,
  });

  final String id;
  final String scriptId;
  final String paragraphId;
  final int start;
  final int end;
  final DateTime createdAt;
}

class Memo {
  const Memo({
    required this.id,
    required this.scriptId,
    required this.paragraphId,
    required this.start,
    required this.end,
    required this.quote,
    required this.body,
    required this.remindBeforeShoot,
    required this.createdAt,
    required this.updatedAt,
  });

  final String id;
  final String scriptId;
  final String paragraphId;
  final int start;
  final int end;

  /// The selected text at the time the memo was written.
  final String quote;
  final String body;
  final bool remindBeforeShoot;
  final DateTime createdAt;
  final DateTime updatedAt;

  Memo copyWith({String? body, bool? remindBeforeShoot, DateTime? updatedAt}) => Memo(
        id: id,
        scriptId: scriptId,
        paragraphId: paragraphId,
        start: start,
        end: end,
        quote: quote,
        body: body ?? this.body,
        remindBeforeShoot: remindBeforeShoot ?? this.remindBeforeShoot,
        createdAt: createdAt,
        updatedAt: updatedAt ?? this.updatedAt,
      );
}
