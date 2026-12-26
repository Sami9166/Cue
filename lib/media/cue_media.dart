import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:photo_manager/photo_manager.dart';
import 'package:share_plus/share_plus.dart';
import 'package:video_player/video_player.dart';

const galleryVideoChannel = MethodChannel('cue/galleryVideo');
const importedVideoPrefix = 'cue-gallery:';
bool isImportedVideo(String uri) => uri.startsWith(importedVideoPrefix);
String _importedId(String uri) => uri.substring(importedVideoPrefix.length);

Future<File> originalIosVideo(String uri) async {
  final url = await galleryVideoChannel.invokeMethod<String>('localURL', _importedId(uri))
      .timeout(const Duration(seconds: 10), onTimeout: () => null);
  if (url == null) throw const MediaException('영상 원본을 열 수 없어요. 사진 앱에서 기기에 내려받았는지 확인해 주세요.');
  return File.fromUri(Uri.parse(url));
}

/// Size of a take's video, 0 once it is gone from the gallery. Never asks for
/// permission; throws when the video can't be read.
Future<int> videoBytes(String uri) async {
  if (Platform.isAndroid) {
    final content = isImportedVideo(uri) ? _importedId(uri) : uri;
    return (await galleryVideoChannel.invokeMethod<int>('size', content))!;
  }
  final state = await PhotoManager.getPermissionState(
    requestOption: const PermissionRequestOption(androidPermission: AndroidPermission(type: RequestType.video, mediaLocation: false)),
  );
  // Limited access hides videos, which would count as gone.
  if (state != PermissionState.authorized) throw const MediaException('갤러리 권한을 허용해 주세요.');
  final asset = await AssetEntity.fromId(isImportedVideo(uri) ? _importedId(uri) : uri);
  return await asset?.fileSize ?? 0;
}

/// A small JPEG frame of a take's video, or null when there is none to show.
/// Never asks for permission. Android keeps the frames in the app's cache.
Future<Uint8List?> videoThumb(String uri) async {
  try {
    if (Platform.isAndroid) {
      return await galleryVideoChannel.invokeMethod<Uint8List>('thumb', isImportedVideo(uri) ? _importedId(uri) : uri);
    }
    final state = await PhotoManager.getPermissionState(
      requestOption: const PermissionRequestOption(androidPermission: AndroidPermission(type: RequestType.video, mediaLocation: false)),
    );
    if (!state.hasAccess) return null;
    final asset = await AssetEntity.fromId(isImportedVideo(uri) ? _importedId(uri) : uri);
    return await asset?.thumbnailDataWithSize(const ThumbnailSize(360, 360));
  } catch (_) {
    return null;
  }
}

class SavedVideo {
  const SavedVideo(this.uri, this.name);

  /// Where the video lives. Android: its MediaStore content URI (takes saved
  /// before the plugin switch use the same form). iOS: the Photos asset id.
  final String uri;

  /// Final display name without `.mp4`.
  final String name;
}

class MediaException implements Exception {
  const MediaException(this.message);
  final String message;
  @override
  String toString() => 'MediaException: $message';
}

/// The gallery (Movies/Cue on Android, Photos on iOS).
abstract interface class CueMedia {
  /// Copies the temp video into the gallery. Never deletes [tempPath].
  Future<SavedVideo> saveVideo(String tempPath, String name);

  Future<bool> exists(String uri);

  Future<int> durationMs(String path);

  /// Asks the system to delete the videos (Android 11+ and iOS confirm).
  /// False when the user declined.
  Future<bool> delete(List<String> uris);

  Future<void> share(String uri);

  /// A player for a saved take. The caller initializes and disposes it.
  Future<VideoPlayerController> player(String uri, {required bool mixWithOthers});
}

class PluginCueMedia implements CueMedia {
  static const _folder = 'Movies/Cue';

  /// The asset id inside a stored [uri]: the last segment of a content URI,
  /// or the iOS asset id as is.
  static String _id(String uri) => isImportedVideo(uri) ? _importedId(uri) : uri.startsWith('content://') ? Uri.parse(uri).pathSegments.last : uri;

  static String _uriFor(AssetEntity a) => Platform.isAndroid ? 'content://media/external/video/media/${a.id}' : a.id;

  Future<T> _guard<T>(Future<T> Function() body) async {
    try {
      return await body();
    } on MediaException {
      rethrow;
    } on PlatformException catch (e) {
      throw MediaException(e.message ?? e.code);
    } on MissingPluginException {
      throw const MediaException('이 기기에서는 갤러리를 쓸 수 없어요.');
    }
  }

  bool _skipCheck = false;

  /// Android reads and deletes the app's own videos without a gallery
  /// permission (Android 9 and below get storage from the camera screen).
  Future<void> _access() async {
    if (Platform.isAndroid) {
      if (!_skipCheck) await PhotoManager.setIgnorePermissionCheck(true);
      _skipCheck = true;
      return;
    }
    final state = await PhotoManager.requestPermissionExtend(
      requestOption: const PermissionRequestOption(androidPermission: AndroidPermission(type: RequestType.video, mediaLocation: false)),
    );
    if (!state.hasAccess) throw const MediaException('갤러리 권한을 허용해 주세요.');
  }

  Future<AssetEntity?> _asset(String uri) async {
    await _access();
    return AssetEntity.fromId(_id(uri));
  }

  @override
  Future<SavedVideo> saveVideo(String tempPath, String name) => _guard(() async {
        final src = File(tempPath);
        if (!src.existsSync() || src.lengthSync() == 0) throw const MediaException('임시 영상 파일이 없어요.');
        await _access();
        final a = await PhotoManager.editor.saveVideo(src, title: '$name.mp4', relativePath: _folder);
        final title = await a.titleAsync;
        return SavedVideo(_uriFor(a), title.isEmpty ? name : title.replaceFirst(RegExp(r'\.mp4$', caseSensitive: false), ''));
      });

  /// Never asks for permission. Throws [MediaException] when the gallery
  /// can't be read, so unknown is not taken for missing.
  @override
  Future<bool> exists(String uri) => _guard(() async {
        if (Platform.isAndroid && isImportedVideo(uri)) {
          return await galleryVideoChannel.invokeMethod<bool>('exists', _importedId(uri)) ?? false;
        }
        if (Platform.isAndroid) {
          await _access();
          return await AssetEntity.fromId(_id(uri)) != null;
        }
        final state = await PhotoManager.getPermissionState(
          requestOption: const PermissionRequestOption(androidPermission: AndroidPermission(type: RequestType.video, mediaLocation: false)),
        );
        if (!state.hasAccess) throw const MediaException('갤러리 권한을 허용해 주세요.');
        if (await AssetEntity.fromId(_id(uri)) != null) return true;
        // Limited access hides videos the user did not pick.
        if (state != PermissionState.authorized) throw const MediaException('갤러리 권한을 허용해 주세요.');
        return false;
      });

  @override
  Future<int> durationMs(String path) => _guard(() async {
        final v = VideoPlayerController.file(File(path));
        try {
          await v.initialize();
          return v.value.duration.inMilliseconds;
        } finally {
          await v.dispose();
        }
      });

  /// Already-missing files count as deleted.
  @override
  Future<bool> delete(List<String> uris) => _guard(() async {
        final owned = uris.where((uri) => !isImportedVideo(uri));
        if (owned.isEmpty) return true;
        await _access();
        final present = <String>[
          for (final uri in owned)
            if (await AssetEntity.fromId(_id(uri)) != null) _id(uri),
        ];
        if (present.isEmpty) return true;
        final deleted = await PhotoManager.editor.deleteWithIds(present);
        return deleted.toSet().containsAll(present);
      });

  @override
  Future<void> share(String uri) => _guard(() async {
        if (isImportedVideo(uri) && Platform.isAndroid) {
          await galleryVideoChannel.invokeMethod<void>('share', _importedId(uri));
          return;
        }
        final file = isImportedVideo(uri) ? await originalIosVideo(uri) : await (await _asset(uri))?.file;
        if (file == null) throw const MediaException('영상을 찾을 수 없어요.');
        await SharePlus.instance.share(ShareParams(files: [XFile(file.path)]));
      });

  @override
  Future<VideoPlayerController> player(String uri, {required bool mixWithOthers}) => _guard(() async {
        final options = VideoPlayerOptions(mixWithOthers: mixWithOthers);
        if (isImportedVideo(uri)) {
          return Platform.isAndroid
              ? VideoPlayerController.contentUri(Uri.parse(_importedId(uri)), videoPlayerOptions: options)
              : VideoPlayerController.file(await originalIosVideo(uri), videoPlayerOptions: options);
        }
        // Android plays straight from MediaStore; iOS needs the asset's file.
        if (uri.startsWith('content://')) return VideoPlayerController.contentUri(Uri.parse(uri), videoPlayerOptions: options);
        final file = await (await _asset(uri))?.file;
        if (file == null) throw const MediaException('영상을 찾을 수 없어요.');
        return VideoPlayerController.file(file, videoPlayerOptions: options);
      });
}

final cueMediaProvider = Provider<CueMedia>((ref) => PluginCueMedia());
