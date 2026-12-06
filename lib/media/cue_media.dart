import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

class SavedVideo {
  const SavedVideo(this.uri, this.name);

  /// MediaStore content URI.
  final String uri;

  /// Final display name without `.mp4` (may have ` (2)` added).
  final String name;
}

class MediaException implements Exception {
  const MediaException(this.message);
  final String message;
  @override
  String toString() => 'MediaException: $message';
}

/// The gallery (Movies/Cue). Android implementation: `CueMedia.kt` on channel `cue/media`.
abstract interface class CueMedia {
  /// Copies the temp video into the gallery. Never deletes [tempPath].
  Future<SavedVideo> saveVideo(String tempPath, String name);

  Future<bool> exists(String uri);

  Future<int> durationMs(String path);

  /// Asks the system to delete the videos (Android 11+ shows a confirmation).
  /// False when the user declined.
  Future<bool> delete(List<String> uris);

  Future<void> share(String uri);
}

class ChannelCueMedia implements CueMedia {
  static const _ch = MethodChannel('cue/media');

  Future<T> _call<T>(String method, Map<String, Object?> args) async {
    try {
      return (await _ch.invokeMethod<T>(method, args)) as T;
    } on PlatformException catch (e) {
      throw MediaException(e.message ?? e.code);
    } on MissingPluginException {
      throw const MediaException('이 기기에서는 갤러리를 쓸 수 없어요.');
    }
  }

  @override
  Future<SavedVideo> saveVideo(String tempPath, String name) async {
    final r = await _call<Map<Object?, Object?>>('saveVideo', {'path': tempPath, 'name': name});
    return SavedVideo(r['uri']! as String, r['name']! as String);
  }

  @override
  Future<bool> exists(String uri) => _call<bool>('exists', {'uri': uri});

  @override
  Future<int> durationMs(String path) => _call<int>('durationMs', {'path': path});

  @override
  Future<bool> delete(List<String> uris) => _call<bool>('delete', {'uris': uris});

  @override
  Future<void> share(String uri) => _call<void>('share', {'uri': uri});
}

final cueMediaProvider = Provider<CueMedia>((ref) => ChannelCueMedia());
