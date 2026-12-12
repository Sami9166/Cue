import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:uuid/uuid.dart';

import '../data/providers.dart';
import '../data/queries.dart';
import '../domain/new_script.dart';
import '../parse/script_parser.dart';
import '../scenes/boundaries.dart';
import 'extract/extractor.dart';
import 'extract/ocr.dart';
import 'extract/paragraphs.dart';

/// A file picked by the user (name + bytes), kept free of plugin types so the
/// queue is testable on the host.
class ImportSource {
  const ImportSource(this.name, this.bytes);
  final String name;
  final Uint8List bytes;
}

enum QueueStatus { extracting, ready, failed, done }

/// Everything the import screens edit before the script is saved. Lives only
/// in memory: closing the app mid-import starts over (design 5.1).
class ImportDraft {
  const ImportDraft({required this.title, required this.sourceName, required this.sourceFormat, required this.paragraphs, this.boundaries = const [], this.proposal = const []});

  final String title;
  final String sourceName;
  final String sourceFormat;
  final List<String> paragraphs;
  final List<Boundary> boundaries;

  /// The scenes the parser found, for "처음으로 되돌리기".
  final List<Boundary> proposal;

  ImportDraft copyWith({String? title, List<String>? paragraphs, List<Boundary>? boundaries, List<Boundary>? proposal}) => ImportDraft(
    title: title ?? this.title,
    sourceName: sourceName,
    sourceFormat: sourceFormat,
    paragraphs: paragraphs ?? this.paragraphs,
    boundaries: boundaries ?? this.boundaries,
    proposal: proposal ?? this.proposal,
  );
}

/// Scenes found on the phone by the parser. The first scene always starts at
/// the first paragraph (a title page before it joins that scene).
List<Boundary> proposeScenes(List<String> paragraphs) {
  final found = parseScript(paragraphs).scenes;
  if (found.isEmpty) return const [Boundary(name: '씬 1', start: 0)];
  return [Boundary(name: found.first.name, start: 0), for (final s in found.skip(1)) Boundary(name: s.name, start: s.index)];
}

class QueueItem {
  const QueueItem({required this.id, required this.fileName, required this.ext, required this.status, this.failure, this.draft, this.scriptId, this.missedPages = const []});
  final String id;
  final String fileName;
  final String ext;
  final QueueStatus status;
  final ExtractionFailure? failure;
  final ImportDraft? draft;
  final String? scriptId;

  /// Scanned PDF pages that could not be read; the rest of the file was.
  final List<int> missedPages;

  QueueItem copyWith({QueueStatus? status, ExtractionFailure? failure, ImportDraft? draft, String? scriptId, List<int>? missedPages}) => QueueItem(
    id: id,
    fileName: fileName,
    ext: ext,
    status: status ?? this.status,
    failure: failure ?? this.failure,
    draft: draft ?? this.draft,
    scriptId: scriptId ?? this.scriptId,
    missedPages: missedPages ?? this.missedPages,
  );
}

String _stem(String name) {
  final dot = name.lastIndexOf('.');
  return dot <= 0 ? name : name.substring(0, dot);
}

const _photoExts = {'jpg', 'jpeg', 'png', 'webp', 'heic'};

String _ext(String name) {
  final dot = name.lastIndexOf('.');
  return dot < 0 ? '' : name.substring(dot + 1).toLowerCase();
}

QueueItem? queueItemById(List<QueueItem> items, String id) => items.where((item) => item.id == id).firstOrNull;

class ImportQueue extends Notifier<List<QueueItem>> {
  @override
  List<QueueItem> build() => const [];

  static const _ids = Uuid();

  void _update(String id, QueueItem Function(QueueItem) change) {
    final position = state.indexWhere((item) => item.id == id);
    if (position < 0) return; // An in-flight extraction may have been removed.
    state = [...state]..[position] = change(state[position]);
  }

  /// Adds every file, then extracts each one; per-file status updates as it goes.
  /// Photos picked together are pages of one script and become one item.
  Future<void> addFiles(List<ImportSource> files) async {
    final photos = [
      for (final f in files)
        if (_photoExts.contains(_ext(f.name))) f,
    ];
    final docs = [
      for (final f in files)
        if (!_photoExts.contains(_ext(f.name))) f,
    ];
    final documents = [for (final f in docs) (source: f, item: QueueItem(id: _ids.v4(), fileName: f.name, ext: _ext(f.name), status: QueueStatus.extracting))];
    final photoItem = photos.isEmpty ? null : QueueItem(id: _ids.v4(), fileName: photos.length == 1 ? _stem(photos.first.name) : '사진 ${photos.length}장', ext: '사진', status: QueueStatus.extracting);
    state = [...state, for (final document in documents) document.item, ?photoItem];
    await Future.wait([
      for (final document in documents) _extract(document.item.id, document.source),
      if (photoItem != null) _read(photoItem.id, () => readImageText([for (final p in photos) p.bytes])),
    ]);
  }

  Future<void> _extract(String id, ImportSource f) async {
    final extractor = extractorFor(f.name);
    try {
      if (extractor == null) throw const ExtractionException(ExtractionFailure.unsupported);
      final paras = await extractor.extract(f.bytes);
      _update(
        id,
        (item) => item.copyWith(
          status: QueueStatus.ready,
          draft: ImportDraft(title: _stem(f.name), sourceName: f.name, sourceFormat: _ext(f.name), paragraphs: paras),
        ),
      );
    } on ExtractionException catch (e) {
      if (e.reason == ExtractionFailure.scannedPdf) {
        final missed = <int>[];
        return _read(id, () => readPdfText(f.bytes, onMissed: missed.add), missedPages: missed);
      }
      _fail(id, e.reason);
    } catch (_) {
      _fail(id, ExtractionFailure.corrupt);
    }
  }

  /// Text read from page images on the phone (scanned PDF pages, photos).
  Future<void> _read(String id, Future<List<String>> Function() read, {List<int> missedPages = const []}) async {
    try {
      final paras = splitParagraphs(await read());
      if (paras.isEmpty) throw const ExtractionException(ExtractionFailure.empty);
      _provideText(id, paras);
      if (missedPages.isNotEmpty) _update(id, (item) => item.copyWith(missedPages: [...missedPages]));
    } on ExtractionException catch (e) {
      _fail(id, e.reason);
    } catch (_) {
      _fail(id, ExtractionFailure.recognitionFailed);
    }
  }

  void _fail(String id, ExtractionFailure reason) => _update(id, (item) => item.copyWith(status: QueueStatus.failed, failure: reason));

  /// Returns the new item's ID.
  String addPasted(String title, String text) {
    final t = title.trim();
    if (t.isEmpty) throw ArgumentError('대본 이름을 입력해 주세요.');
    final paras = splitParagraphs([text]);
    if (paras.isEmpty) throw ArgumentError('붙여넣은 텍스트가 없어요.');
    final id = _ids.v4();
    state = [
      ...state,
      QueueItem(
        id: id,
        fileName: t,
        ext: 'txt',
        status: QueueStatus.ready,
        draft: ImportDraft(title: t, sourceName: '붙여넣기', sourceFormat: 'paste', paragraphs: paras),
      ),
    ];
    return id;
  }

  /// Fills an item with text read from its pages.
  void _provideText(String id, List<String> paragraphs) => _update(
    id,
    (item) => item.copyWith(
      status: QueueStatus.ready,
      draft: ImportDraft(title: _stem(item.fileName), sourceName: item.fileName, sourceFormat: item.ext, paragraphs: paragraphs),
    ),
  );

  void remove(String id) => state = [
    for (final item in state)
      if (item.id != id) item,
  ];

  void update(String id, ImportDraft Function(ImportDraft) change) => _update(id, (item) {
    final draft = item.draft ?? (throw StateError('내용이 없는 파일이에요.'));
    return item.copyWith(draft: change(draft));
  });

  /// Splits the (checked) text into scenes with the parser.
  void splitScenes(String id) => update(id, (d) {
    final scenes = proposeScenes(d.paragraphs);
    return d.copyWith(boundaries: scenes, proposal: scenes);
  });

  /// Saves the script (the first time it touches storage) and returns its id.
  Future<String> finish(String id) async {
    final item = queueItemById(state, id);
    final d = item?.draft;
    if (item?.status != QueueStatus.ready || d == null) throw StateError('저장할 수 없는 파일이에요.');
    final error = BoundaryOps.validate(d.boundaries, d.paragraphs.length);
    if (error != null) throw StateError(error.message);
    final script = await ref
        .read(scriptRepositoryProvider)
        .createScript(
          NewScript(
            title: d.title,
            sourceName: d.sourceName,
            sourceFormat: d.sourceFormat,
            paragraphs: d.paragraphs,
            scenes: [for (final b in d.boundaries) NewScene(name: b.name, startIndex: b.start)],
          ),
        );
    _update(id, (item) => item.copyWith(status: QueueStatus.done, scriptId: script.id));
    ref.invalidate(scriptListProvider);
    return script.id;
  }
}

final importQueueProvider = NotifierProvider<ImportQueue, List<QueueItem>>(ImportQueue.new);
