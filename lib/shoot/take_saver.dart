import '../data/repositories.dart';
import '../domain/take.dart';
import '../media/cue_media.dart';

class SaveRequest {
  const SaveRequest({
    required this.tempPath,
    required this.name,
    this.scriptId,
    this.sceneId,
    required this.takeNo,
    required this.durationMs,
    this.lineIds = const [],
    this.description = '',
  });
  final String tempPath;
  final String name;
  final String description;

  /// Both null for free shooting.
  final String? scriptId;
  final String? sceneId;
  final int takeNo;
  final int durationMs;

  /// The scene's picked paragraphs when the take was shot, in order.
  final List<String> lineIds;
}

sealed class SaveOutcome {
  const SaveOutcome();
}

class TakeSaved extends SaveOutcome {
  const TakeSaved(this.take);
  final Take take;
}

/// Nothing was written; the temp file is still there to retry.
class FileSaveFailed extends SaveOutcome {
  const FileSaveFailed(this.message);
  final String message;
}

/// The video is in the gallery but the record failed; retry with [video].
class RecordSaveFailed extends SaveOutcome {
  const RecordSaveFailed(this.video, this.message);
  final SavedVideo video;
  final String message;
}

/// Design 5.5/6: gallery file first, take record only after it succeeded.
class TakeSaver {
  TakeSaver(this.media, this.takes);
  final CueMedia media;
  final TakeRepository takes;

  Future<SaveOutcome> save(SaveRequest r, {SavedVideo? alreadySaved}) async {
    var video = alreadySaved;
    if (video == null) {
      try {
        video = await media.saveVideo(r.tempPath, r.name);
      } catch (e) {
        return FileSaveFailed(
          e is MediaException ? e.message : '갤러리에 저장하지 못했어요.',
        );
      }
    }
    try {
      final take = await takes.addTake(
        scriptId: r.scriptId,
        sceneId: r.sceneId,
        takeNo: r.takeNo,
        fileName: video.name,
        mediaUri: video.uri,
        durationMs: r.durationMs,
        lineIds: r.lineIds,
        description: r.description.trim(),
      );
      return TakeSaved(take);
    } catch (e) {
      return RecordSaveFailed(
        video,
        e is RepositoryException ? e.message : '기록을 저장하지 못했어요.',
      );
    }
  }
}
