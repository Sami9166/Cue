/// One recorded take. The video lives in the gallery (Movies/Cue); [mediaUri]
/// is its MediaStore content URI. A take shot without a script (free shooting)
/// has no script or scene.
class Take {
  const Take({
    required this.id,
    this.scriptId,
    this.sceneId,
    required this.takeNo,
    required this.fileName,
    required this.mediaUri,
    required this.durationMs,
    this.description = '',
    this.isBest = false,
    this.lineIds = const [],
    required this.createdAt,
  });

  final String id;
  final String? scriptId;
  final String? sceneId;

  /// Number within the scene (or among free takes), from 1.
  final int takeNo;
  final String fileName;
  final String mediaUri;
  final int durationMs;
  final String description;
  final bool isBest;

  /// The paragraphs picked when this take was shot, in script order.
  final List<String> lineIds;
  final DateTime createdAt;

  bool get isFree => scriptId == null;

  Take copyWith({
    String? sceneId,
    int? takeNo,
    bool? isBest,
    String? description,
  }) => Take(
    id: id,
    scriptId: scriptId,
    sceneId: sceneId ?? this.sceneId,
    takeNo: takeNo ?? this.takeNo,
    fileName: fileName,
    mediaUri: mediaUri,
    durationMs: durationMs,
    description: description ?? this.description,
    isBest: isBest ?? this.isBest,
    lineIds: lineIds,
    createdAt: createdAt,
  );
}

/// A marked moment in a take. [body] may be empty (a bare marker).
class TakeNote {
  const TakeNote({
    required this.id,
    required this.takeId,
    required this.positionMs,
    required this.body,
    required this.createdAt,
  });

  final String id;
  final String takeId;
  final int positionMs;
  final String body;
  final DateTime createdAt;

  TakeNote copyWith({String? body}) => TakeNote(
    id: id,
    takeId: takeId,
    positionMs: positionMs,
    body: body ?? this.body,
    createdAt: createdAt,
  );
}
