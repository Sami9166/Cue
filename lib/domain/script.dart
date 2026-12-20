String missedPageMessage(List<int> pages) => switch (pages.length) {
  0 => '',
  1 => '${pages.first}쪽을 불러오지 못했어요.',
  2 => '${pages.first}쪽과 ${pages.last}쪽을 불러오지 못했어요.',
  _ => '누락된 페이지  ${pages.join(', ')}쪽',
};

/// How picked lines show while reading. Stored in scripts.display_mode as its
/// [code]: 0 visible, 1 hidden, 2 hint (first word only).
enum DialogueDisplay {
  visible(0),
  hidden(1),
  hint(2);

  const DialogueDisplay(this.code);
  final int code;

  static DialogueDisplay fromCode(int code) => values.firstWhere((d) => d.code == code, orElse: () => visible);
}

class Paragraph {
  const Paragraph({required this.id, required this.seq, required this.text, this.picked = false, this.speakerOverride});

  final String id;
  final int seq;

  /// Current script text, initially populated from the imported source.
  final String text;

  /// null uses detection, an empty string marks a direction, otherwise a role.
  final String? speakerOverride;

  /// Picked as a line to practice in its scene: underlined while reading,
  /// hidden by "대사 가리기", and the default lines of the next take.
  final bool picked;

  Paragraph copyWith({bool? picked}) => Paragraph(id: id, seq: seq, text: text, picked: picked ?? this.picked, speakerOverride: speakerOverride);
}

class Scene {
  const Scene({required this.id, required this.seq, required this.name, required this.startParagraphId});

  final String id;
  final int seq;
  final String name;
  final String startParagraphId;

  Scene copyWith({int? seq, String? name, String? startParagraphId}) => Scene(
        id: id,
        seq: seq ?? this.seq,
        name: name ?? this.name,
        startParagraphId: startParagraphId ?? this.startParagraphId,
      );
}

class Script {
  const Script({
    required this.id,
    required this.title,
    required this.sourceName,
    required this.sourceFormat,
    this.missedPages = const [],
    this.appendWarnings = const [],
    required this.createdAt,
    this.lastOpenedAt,
    this.lastSceneId,
    this.display = DialogueDisplay.visible,
    this.hideNotes = false,
    required this.paragraphs,
    required this.scenes,
  });

  final String id;
  final String title;
  final String sourceName;
  final String sourceFormat;
  final List<int> missedPages;
  final List<String> appendWarnings;
  final DateTime createdAt;
  final DateTime? lastOpenedAt;
  final String? lastSceneId;

  /// "대사 가리기": how picked lines show while reading.
  final DialogueDisplay display;
  final bool hideNotes;
  final List<Paragraph> paragraphs; // ordered by seq
  final List<Scene> scenes; // ordered by seq

  /// Paragraphs from this scene's start up to (not including) the next scene's start.
  List<Paragraph> paragraphsOf(String sceneId) {
    final i = scenes.indexWhere((s) => s.id == sceneId);
    if (i < 0) return const [];
    final from = paragraphs.indexWhere((p) => p.id == scenes[i].startParagraphId);
    final to = i + 1 < scenes.length ? paragraphs.indexWhere((p) => p.id == scenes[i + 1].startParagraphId) : paragraphs.length;
    return paragraphs.sublist(from, to);
  }

  int sceneIndexOfParagraph(String paragraphId) {
    final pi = paragraphs.indexWhere((p) => p.id == paragraphId);
    var k = 0;
    for (var j = 0; j < scenes.length; j++) {
      final start = paragraphs.indexWhere((p) => p.id == scenes[j].startParagraphId);
      if (start <= pi) k = j;
    }
    return k;
  }
}

class ScriptSummary {
  const ScriptSummary({
    required this.id,
    required this.title,
    required this.sceneCount,
    required this.memoCount,
    this.takeCount = 0,
    required this.createdAt,
    this.lastOpenedAt,
  });

  final String id;
  final String title;
  final int sceneCount;
  final int memoCount;
  final int takeCount;
  final DateTime createdAt;
  final DateTime? lastOpenedAt;
}
