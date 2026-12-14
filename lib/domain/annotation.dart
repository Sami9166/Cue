/// Offsets are UTF-16 indexes into Paragraph.text, end exclusive.
class Highlight {
  const Highlight({
    required this.id,
    required this.scriptId,
    required this.paragraphId,
    required this.start,
    required this.end,
    required this.createdAt,
    this.colorIndex = 0,
    this.underline = false,
  });

  final String id;
  final String scriptId;
  final String paragraphId;
  final int start;
  final int end;
  final DateTime createdAt;
  final int colorIndex;
  final bool underline;
}

/// Coordinates are expressed relative to the canonical canvas width on both
/// axes. The paragraph anchor survives scene merges and re-splitting.
class InkPoint {
  const InkPoint(this.x, this.y);
  final double x;
  final double y;
}

class InkStroke {
  const InkStroke({
    required this.id,
    required this.scriptId,
    required this.paragraphId,
    required this.points,
    required this.colorValue,
    required this.width,
    required this.canvasWidth,
    required this.fontSize,
    required this.lineSpacing,
    required this.createdAt,
  });
  final String id;
  final String scriptId;
  final String paragraphId;
  final List<InkPoint> points;
  final int colorValue;
  final double width;
  final double canvasWidth;
  final double fontSize;
  final double lineSpacing;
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

  Memo copyWith({String? body, bool? remindBeforeShoot, DateTime? updatedAt}) =>
      Memo(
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
