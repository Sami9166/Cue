import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart';

class _VoiceFile {
  const _VoiceFile(this.path, this.bytes, this.sha256);

  final String path;
  final int bytes;
  final String sha256;
}

Future<bool> _matchesVoiceFile(
  File file,
  _VoiceFile item, [
  void Function()? checkCancelled,
]) async {
  try {
    if (!await file.exists() || await file.length() != item.bytes) return false;
    final hash = await sha256
        .bind(
          file.openRead().map((chunk) {
            checkCancelled?.call();
            return chunk;
          }),
        )
        .first;
    return hash.toString() == item.sha256;
  } on FileSystemException {
    return false;
  }
}

class VoicePack {
  VoicePack._({
    required Map<String, String> voices,
    required List<_VoiceFile> files,
    required this.revision,
    required this.repository,
    required this.commit,
  }) : voices = Map.unmodifiable(voices),
       _files = List.unmodifiable(files);

  static const _channel = MethodChannel('cue/rehearsal');
  static VoiceDownload? _activeDownload;
  static String? _verifiedSignature;

  final Map<String, String> voices;
  final List<_VoiceFile> _files;
  final String revision;
  final String repository;
  final String commit;

  static Future<VoicePack?> load() async {
    try {
      final raw = await rootBundle.loadString('assets/voice/pack.json');
      final config = jsonDecode(raw) as Map<String, dynamic>;
      final identifier = RegExp(r'^[A-Za-z0-9_-]{1,80}$');
      final digest = RegExp(r'^[a-f0-9]{64}$');
      final revision = config['revision'];
      final repository = config['repository'];
      final commit = config['commit'];
      if (config['engine'] != 'supertonic-onnx' ||
          config['sampleRate'] != 44100 ||
          revision is! String ||
          !identifier.hasMatch(revision) ||
          repository is! String ||
          !RegExp(r'^[A-Za-z0-9][A-Za-z0-9_.-]*/[A-Za-z0-9][A-Za-z0-9_.-]*$')
              .hasMatch(repository) ||
          commit is! String ||
          !RegExp(r'^[a-f0-9]{40}$').hasMatch(commit)) {
        return null;
      }

      final voices = <String, String>{};
      final entries = config['voices'];
      if (entries is! List || entries.isEmpty) return null;
      for (final row in entries) {
        if (row is! Map || row['id'] is! String || row['label'] is! String) {
          return null;
        }
        final id = row['id'] as String;
        final label = (row['label'] as String).trim();
        if (!RegExp(r'^[MF][1-5]$').hasMatch(id) ||
            label.isEmpty ||
            voices.containsKey(id)) {
          return null;
        }
        voices[id] = label;
      }

      // Only the files used by the native inference engine may be written.
      final required = <String>{
        'onnx/duration_predictor.onnx',
        'onnx/text_encoder.onnx',
        'onnx/vector_estimator.onnx',
        'onnx/vocoder.onnx',
        'onnx/tts.json',
        'onnx/unicode_indexer.json',
        for (final id in voices.keys) 'voice_styles/$id.json',
      };
      final files = <_VoiceFile>[];
      final fileEntries = config['files'];
      if (fileEntries is! List) return null;
      for (final row in fileEntries) {
        if (row is! Map ||
            row['path'] is! String ||
            row['bytes'] is! int ||
            row['sha256'] is! String) {
          return null;
        }
        final path = row['path'] as String;
        final bytes = row['bytes'] as int;
        final hash = row['sha256'] as String;
        if (!required.remove(path) || bytes <= 0 || !digest.hasMatch(hash)) {
          return null;
        }
        files.add(_VoiceFile(path, bytes, hash));
      }
      if (required.isNotEmpty) return null;
      if (await _channel.invokeMethod<bool>('supports', config['engine']) !=
          true) {
        return null;
      }
      return VoicePack._(
        voices: voices,
        files: files,
        revision: revision,
        repository: repository,
        commit: commit,
      );
    } catch (_) {
      return null;
    }
  }

  Future<Directory> _directory() async {
    final path = await _channel.invokeMethod<String>('modelDirectory');
    if (path == null || path.isEmpty || !Directory(path).isAbsolute) {
      throw const FileSystemException('Invalid voice model directory');
    }
    final directory = Directory(path);
    await directory.create(recursive: true);
    return directory;
  }

  File _file(Directory directory, String path) =>
      File('${directory.path}/$path');

  String get _markerContent => '$revision\n$commit\n';

  Future<bool> isDownloaded() async {
    try {
      final directory = await _directory();
      final marker = _file(directory, '.installed');
      if (!await marker.exists() ||
          await marker.readAsString() != _markerContent) {
        return false;
      }
      final signature = StringBuffer(directory.path)..write(_markerContent);
      for (final item in _files) {
        final file = _file(directory, item.path);
        final stat = await file.stat();
        if (stat.type != FileSystemEntityType.file || stat.size != item.bytes) {
          return false;
        }
        signature
          ..write(item.path)
          ..write(item.sha256)
          ..write(stat.modified.microsecondsSinceEpoch);
      }
      if (_verifiedSignature != signature.toString()) {
        for (final item in _files) {
          if (!await _matchesVoiceFile(_file(directory, item.path), item)) {
            _verifiedSignature = null;
            return false;
          }
        }
        _verifiedSignature = signature.toString();
      }
      return true;
    } on FileSystemException {
      return false;
    } on PlatformException {
      return false;
    } on MissingPluginException {
      return false;
    }
  }

  /// Bytes the downloaded model takes on this device, or null if unreadable.
  static Future<int?> downloadedBytes() async {
    try {
      final path = await _channel.invokeMethod<String>('modelDirectory');
      if (path == null || path.isEmpty || !Directory(path).isAbsolute) return null;
      final directory = Directory(path);
      if (!await directory.exists()) return 0;
      var total = 0;
      await for (final item in directory.list(recursive: true, followLinks: false)) {
        if (item is File) total += await item.length();
      }
      return total;
    } on FileSystemException {
      return null;
    } on PlatformException {
      return null;
    } on MissingPluginException {
      return null;
    }
  }

  /// Removes the downloaded model. The next voice use downloads it again.
  static Future<void> deleteDownload() async {
    if (_activeDownload != null) throw StateError('A voice download is running');
    final path = await _channel.invokeMethod<String>('modelDirectory');
    if (path == null || path.isEmpty || !Directory(path).isAbsolute) {
      throw const FileSystemException('Invalid voice model directory');
    }
    final directory = Directory(path);
    _verifiedSignature = null;
    if (await directory.exists()) await directory.delete(recursive: true);
  }

  static bool get downloading => _activeDownload != null;

  VoiceDownload download({required void Function(double) onProgress}) {
    if (_activeDownload != null) {
      throw StateError('A voice download is already running');
    }
    final task = VoiceDownload._(this, onProgress);
    _activeDownload = task;
    return task;
  }

  Future<void> prepare(String text, String voice) async {
    if (!voices.containsKey(voice) || text.trim().isEmpty) {
      throw ArgumentError('Unknown voice or empty speech');
    }
    await _channel
        .invokeMethod<void>('prepare', {'voice': voice, 'text': text})
        .timeout(const Duration(minutes: 3));
  }

  Future<void> speak(String text, String voice) async {
    if (!voices.containsKey(voice) || text.trim().isEmpty) {
      throw ArgumentError('Unknown voice or empty speech');
    }
    try {
      await _channel
          .invokeMethod<void>('speak', {'voice': voice, 'text': text})
          .timeout(const Duration(minutes: 3));
    } on TimeoutException {
      await _channel.invokeMethod<void>('stop');
      rethrow;
    }
  }
}

class VoiceDownloadCancelled implements Exception {
  const VoiceDownloadCancelled();
}

/// Downloads pinned files to the app's private directory. Completed files
/// survive cancellation and are verified before they are reused on a retry.
class VoiceDownload {
  VoiceDownload._(this._pack, this._onProgress) {
    done = _run();
  }

  final VoicePack _pack;
  final void Function(double) _onProgress;
  late final Future<void> done;
  HttpClient? _client;
  bool _cancelled = false;
  double _lastProgress = -1;

  void cancel() {
    _cancelled = true;
    _client?.close(force: true);
  }

  void _checkCancelled() {
    if (_cancelled) throw const VoiceDownloadCancelled();
  }

  void _progress(int count, int total) {
    final value = (count / total).clamp(0.0, 1.0).toDouble();
    if (_lastProgress < 0 || value == 1 || value - _lastProgress >= 0.001) {
      _lastProgress = value;
      _onProgress(value);
    }
  }

  Future<HttpClientResponse> _request(Uri uri) async {
    final client = _client!;
    for (var redirects = 0; redirects <= 8; redirects++) {
      _checkCancelled();
      if (uri.scheme != 'https' || uri.userInfo.isNotEmpty) {
        throw const HttpException('Invalid voice download URL');
      }
      final request = await client
          .getUrl(uri)
          .timeout(const Duration(seconds: 45));
      request.followRedirects = false;
      request.headers.set(HttpHeaders.acceptEncodingHeader, 'identity');
      final response = await request.close().timeout(
        const Duration(seconds: 45),
      );
      if (response.statusCode == HttpStatus.ok) return response;
      final location = response.headers.value(HttpHeaders.locationHeader);
      final redirect = const {
        301,
        302,
        303,
        307,
        308,
      }.contains(response.statusCode);
      await response.listen(null).cancel();
      if (!redirect || location == null) {
        throw HttpException(
          'Voice download failed (HTTP ${response.statusCode})',
        );
      }
      uri = uri.resolve(location);
    }
    throw const HttpException('Too many voice download redirects');
  }

  Future<void> _fetch(
    Directory directory,
    _VoiceFile item,
    int completed,
    int total,
  ) async {
    final file = _pack._file(directory, item.path);
    final partial = File('${file.path}.part');
    await file.parent.create(recursive: true);
    if (await partial.exists()) await partial.delete();
    try {
      final uri = Uri.https(
        'huggingface.co',
        '/${_pack.repository}/resolve/${_pack.commit}/${item.path}',
        {'download': 'true'},
      );
      final response = await _request(uri);
      if (response.contentLength >= 0 && response.contentLength != item.bytes) {
        await response.listen(null).cancel();
        throw const HttpException('Unexpected voice file size');
      }
      final output = await partial.open(mode: FileMode.write);
      var received = 0;
      try {
        await for (final chunk in response.timeout(
          const Duration(seconds: 60),
        )) {
          _checkCancelled();
          received += chunk.length;
          if (received > item.bytes) {
            throw const HttpException('Voice file exceeds expected size');
          }
          await output.writeFrom(chunk);
          _progress(completed + received, total);
        }
        await output.flush();
      } finally {
        await output.close();
      }
      _checkCancelled();
      if (received != item.bytes ||
          !await _matchesVoiceFile(partial, item, _checkCancelled)) {
        throw const FileSystemException('Voice file failed verification');
      }
      _checkCancelled();
      if (await file.exists()) await file.delete();
      await partial.rename(file.path);
    } finally {
      if (await partial.exists()) await partial.delete();
    }
  }

  Future<void> _run() async {
    try {
      final directory = await _pack._directory();
      _checkCancelled();
      final marker = _pack._file(directory, '.installed');
      final markerTemp = _pack._file(directory, '.installed.part');
      if (await marker.exists()) await marker.delete();
      if (await markerTemp.exists()) await markerTemp.delete();
      final total = _pack._files.fold<int>(0, (sum, item) => sum + item.bytes);
      var completed = 0;
      _progress(0, total);
      _client = HttpClient()
        ..autoUncompress = false
        ..connectionTimeout = const Duration(seconds: 30);
      for (final item in _pack._files) {
        _checkCancelled();
        final file = _pack._file(directory, item.path);
        if (!await _matchesVoiceFile(file, item, _checkCancelled)) {
          await _fetch(directory, item, completed, total);
        }
        completed += item.bytes;
        _progress(completed, total);
      }
      _checkCancelled();
      try {
        await markerTemp.writeAsString(_pack._markerContent, flush: true);
        _checkCancelled();
        await markerTemp.rename(marker.path);
      } finally {
        if (await markerTemp.exists()) await markerTemp.delete();
      }
      _progress(total, total);
    } catch (_) {
      if (_cancelled) throw const VoiceDownloadCancelled();
      rethrow;
    } finally {
      _client?.close(force: true);
      _client = null;
      if (identical(VoicePack._activeDownload, this)) {
        VoicePack._activeDownload = null;
      }
    }
  }
}
