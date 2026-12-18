/// Input for creating a script; ids are assigned by the repository.
class NewScene {
  const NewScene({required this.name, required this.startIndex});

  final String name;

  /// Index into [NewScript.paragraphs].
  final int startIndex;
}

class NewScript {
  const NewScript({
    required this.title,
    required this.sourceName,
    required this.sourceFormat,
    this.missedPages = const [],
    this.importJobId,
    this.sourceJobs = const [],
    this.sourceWarnings = const [],
    required this.paragraphs,
    required this.scenes,
  });

  final String title;
  final String sourceName;
  final String sourceFormat;
  final List<int> missedPages;
  final String? importJobId;
  final List<String> sourceJobs;
  final List<String> sourceWarnings;
  final List<String> paragraphs;
  final List<NewScene> scenes;
}
