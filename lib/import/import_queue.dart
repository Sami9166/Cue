import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:sqflite/sqflite.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:uuid/uuid.dart';

import '../data/providers.dart';
import '../data/queries.dart';
import '../domain/new_script.dart';
import '../domain/script.dart';
import '../parse/script_parser.dart';
import '../scenes/boundaries.dart';
import 'extract/extractor.dart';
import 'extract/ocr.dart';
import 'extract/paragraphs.dart';
import 'extract/hwp.dart';
import 'extract/pdf.dart';
import 'import_workers.dart';

part 'import_store.dart';

const maxImportFiles = 10;

/// A file picked by the user (name + bytes), kept free of plugin types so the
/// queue is testable on the host.
class ImportSource {
  ImportSource(this.name, Uint8List bytes) : path = null, read = (() async => bytes);
  const ImportSource.lazy(this.name, this.read, {this.path});
  final String? path;
  final String name;
  final Future<Uint8List> Function() read;
}

enum QueueStatus { waiting, extracting, ready, failed }

/// Everything the import screens edit before the script is saved.
class ImportDraft {
  const ImportDraft({required this.title, required this.sourceName, required this.sourceFormat, required this.paragraphs, this.boundaries = const [], this.proposal = const []});

  final String title;
  final String sourceName;
  final String sourceFormat;
  final List<String> paragraphs;
  final List<Boundary> boundaries;

  /// The scenes the parser found, for "씬 구분 되돌리기".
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
  const QueueItem({required this.id, required this.fileName, required this.ext, required this.status, this.failure, this.draft, this.missedPages = const [], this.targetId, this.batchId, this.sourceJobs = const [], this.sourceWarnings = const []});
  final String? batchId;
  final List<String> sourceJobs;
  final List<String> sourceWarnings;
  final String? targetId;
  final String id;
  final String fileName;
  final String ext;
  final QueueStatus status;
  final ExtractionFailure? failure;
  final ImportDraft? draft;

  /// Scanned PDF pages that could not be read; the rest of the file was.
  final List<int> missedPages;

  QueueItem copyWith({QueueStatus? status, ExtractionFailure? failure, ImportDraft? draft, List<int>? missedPages, List<String>? sourceJobs, List<String>? sourceWarnings}) => QueueItem(
    batchId: batchId,
    sourceJobs: sourceJobs ?? this.sourceJobs,
    sourceWarnings: sourceWarnings ?? this.sourceWarnings,
    id: id,
    fileName: fileName,
    targetId: targetId,
    ext: ext,
    status: status ?? this.status,
    failure: failure ?? this.failure,
    draft: draft ?? this.draft,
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

/// Pages read so far, by item ID. Kept out of [QueueItem], whose every change
/// is written to the database.
final importProgressProvider = NotifierProvider<ImportProgress, Map<String, ({int done, int total})>>(ImportProgress.new);

class ImportProgress extends Notifier<Map<String, ({int done, int total})>> {
  @override
  Map<String, ({int done, int total})> build() => const {};
  void set(String id, int done, int total) => state = {...state, id: (done: done, total: total)};
  void clear(String id) => state = {...state}..remove(id);
}

class ImportQueue extends Notifier<List<QueueItem>> {
  @override
  List<QueueItem> build() => const [];

  final _workers = ImportWorkers();
  final _parts = <String, List<QueueItem>>{};
  final _inputs = <String, List<ImportSource>>{};
  _ImportStore? _store;
  Future<void> _writes = Future.value();
  final _saving = <String>{};

  void connect(Future<Database> database) {
    if (_store != null) return;
    final store = _store = _ImportStore(database);
    _write((_) async {
      final restored = await store.load();
      if (!ref.mounted) return;
      final byId = {for (final item in restored.keys) item.id: item};
      final hidden = <String>{};
      for (final item in restored.keys) {
        if (item.sourceJobs.isEmpty) continue;
        _parts[item.id] = [for (final id in item.sourceJobs) ?byId[id]];
        hidden.addAll(item.sourceJobs);
      }
      state = [...restored.keys.where((x) => !hidden.contains(x.id)), ...state];
      for (final entry in restored.entries) {
        if (entry.value.isEmpty) continue;
        _inputs[entry.key.id] = entry.value;
        if (entry.key.status == QueueStatus.waiting) unawaited(_schedule(entry.key));
      }
    });
  }

  // Serialize checkpoints so a late edit cannot recreate a finished job.
  Future<void> _write(Future<void> Function(_ImportStore) action) {
    final store = _store;
    if (store == null) return Future.value();
    return _writes = _writes.then((_) => action(store)).catchError((Object error) {
      if (ref.mounted) ref.read(importWarningProvider.notifier).show();
    });
  }
  static const _ids = Uuid();

  void _update(String id, QueueItem Function(QueueItem) change) {
    if (!ref.mounted) return;
    final position = state.indexWhere((item) => item.id == id);
    if (position < 0) return; // An in-flight extraction may have been removed.
    final next = change(state[position]);
    if (identical(next, state[position])) return;
    state = [...state]..[position] = next;
    unawaited(_write((store) => store.save(next)));
  }

  /// Adds every file, then extracts each one; per-file status updates as it goes.
  /// Photos picked together are pages of one script and become one item.
  Future<void> addFiles(List<ImportSource> files, {String? targetId}) async {
    if (files.length > maxImportFiles) throw ArgumentError('파일은 한 번에 $maxImportFiles개까지 선택할 수 있어요.');
    final photos = [
      for (final f in files)
        if (_photoExts.contains(_ext(f.name))) f,
    ];
    final docs = [
      for (final f in files)
        if (!_photoExts.contains(_ext(f.name))) f,
    ];
    final batchId = targetId == null && docs.length + (photos.isEmpty ? 0 : 1) > 1 ? _ids.v4() : null;
    final documents = [for (final f in docs) (source: f, item: QueueItem(id: _ids.v4(), fileName: f.name, ext: _ext(f.name), status: QueueStatus.waiting, batchId: batchId, targetId: targetId))];
    final photoItem = photos.isEmpty ? null : QueueItem(id: _ids.v4(), fileName: photos.length == 1 ? _stem(photos.first.name) : '사진 ${photos.length}장', ext: '사진', status: QueueStatus.waiting, batchId: batchId, targetId: targetId);
    state = [...state, for (final document in documents) document.item, ?photoItem];
    final jobs = {
      for (final doc in documents) doc.item: [doc.source],
      ?photoItem: photos,
    };
    for (final entry in jobs.entries) {
      _inputs[entry.key.id] = entry.value;
    }
    await _write((store) => store.enqueue(jobs));
    await Future.wait(jobs.keys.map(_schedule));
    await _writes;
  }

  void retry(String id) {
    final item = queueItemById(state, id);
    if (item?.status != QueueStatus.failed || !_inputs.containsKey(id)) return;
    _update(id, (x) => QueueItem(id: id, fileName: x.fileName, ext: x.ext, status: QueueStatus.waiting, targetId: x.targetId, batchId: x.batchId));
    unawaited(_schedule(item!));
  }

  Future<void> _schedule(QueueItem item) => _workers.submit((worker) async {
    final id = item.id;
    final files = _inputs[id];
    if (!ref.mounted || files == null) return;
    _update(id, (x) => x.copyWith(status: QueueStatus.extracting));
    Future<Uint8List> read(int i) async {
      if (!_inputs.containsKey(id)) throw StateError('Removed');
      try {
        return await (_store?.input(id, i, files[i]) ?? files[i].read());
      } on DatabaseException {
        if (ref.mounted) ref.read(importWarningProvider.notifier).show();
        return files[i].read();
      }
    }
    try {
      if (item.ext == '사진') {
        final images = Stream.fromIterable(List.generate(files.length, (i) => i)).asyncMap(read);
        _progress(id, 0, files.length);
        final blocks = await readImageText(images, onProgress: (done) => _progress(id, done, files.length));
        _provideText(id, await worker.split(blocks));
      } else {
        await _extract(id, ImportSource.lazy(item.fileName, () => read(0)), worker);
      }
      _inputs.remove(id);
    } on ExtractionException catch (e) {
      _fail(id, e.reason);
    } catch (_) {
      _fail(id, item.ext == '사진' ? ExtractionFailure.recognitionFailed : ExtractionFailure.corrupt);
    } finally {
      if (ref.mounted) ref.read(importProgressProvider.notifier).clear(id);
    }
  });

  void _progress(String id, int done, int total) {
    if (ref.mounted) ref.read(importProgressProvider.notifier).set(id, done, total);
  }

  Future<void> _extract(String id, ImportSource source, ImportWorker worker) async {
    final bytes = await source.read();
    checkSize(bytes);
    final missed = <int>[];
    List<String> paragraphs;
    switch (_ext(source.name)) {
      case 'pdf':
        try {
          paragraphs = await PdfExtractor(split: worker.split).extract(bytes);
        } on ExtractionException catch (e) {
          if (e.reason != ExtractionFailure.scannedPdf) rethrow;
          final blocks = await readPdfText(bytes, onMissed: missed.add, onProgress: (done, total) => _progress(id, done, total));
          paragraphs = await worker.split(blocks);
        }
      case 'hwp':
        paragraphs = await worker.parse('converted.hwpx', await HwpExtractor.convert(bytes));
      default:
        paragraphs = await worker.parse(source.name, bytes);
    }
    _provideText(id, paragraphs, missed);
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
    final item = state.last;
    unawaited(_write((store) => store.save(item)));
    return id;
  }

  /// Fills an item with text read from its pages.
  void _provideText(String id, List<String> paragraphs, [List<int> missed = const []]) => _update(
    id,
    (item) => item.copyWith(
      status: QueueStatus.ready,
      missedPages: missed,
      draft: ImportDraft(title: _stem(item.fileName), sourceName: item.fileName, sourceFormat: item.ext, paragraphs: paragraphs),
    ),
  );

  String combine(List<String> order) {
    final items = [for (final id in order) queueItemById(state, id)!];
    if (items.length < 2 || order.toSet().length != items.length ||
        items.any((x) => x.status != QueueStatus.ready || x.batchId == null ||
            x.batchId != items.first.batchId || x.targetId != null || x.sourceJobs.isNotEmpty)) {
      throw StateError('합칠 대본을 확인해 주세요.');
    }
    final text = <String>[];
    final boundaries = <Boundary>[];
    final warnings = <String>[];
    for (final item in items) {
      final d = item.draft!;
      final scenes = d.boundaries.isEmpty ? proposeScenes(d.paragraphs) : d.boundaries;
      for (final b in scenes) {
        boundaries.add(b.copyWith(start: text.length + b.start));
      }
      text.addAll(d.paragraphs);
      if (item.missedPages.isNotEmpty) {
        warnings.add('${item.fileName}\n${missedPageMessage(item.missedPages)}');
      }
    }
    final id = _ids.v4();
    final names = items.map((x) => x.fileName).join(' + ');
    final merged = QueueItem(id: id, fileName: names, ext: '합본', status: QueueStatus.ready,
        sourceJobs: order.toList(), sourceWarnings: warnings,
        draft: ImportDraft(title: items.first.draft!.title, sourceName: names, sourceFormat: 'combined',
            paragraphs: text, boundaries: boundaries, proposal: boundaries));
    _parts[id] = items;
    state = [merged, ...state.where((x) => !order.contains(x.id))];
    unawaited(_write((store) => store.save(merged)));
    return id;
  }

  void remove(String id) {
    if (_saving.contains(id)) return;
    _inputs.remove(id);
    state = [...?_parts.remove(id), ...state.where((item) => item.id != id)];
    unawaited(_write((store) => store.remove(id)));
  }

  void update(String id, ImportDraft Function(ImportDraft) change) => _update(id, (item) {
    if (_saving.contains(id)) return item;
    final draft = item.draft ?? (throw StateError('내용이 없는 파일이에요.'));
    return item.copyWith(draft: change(draft));
  });

  /// Commit the script and consume its queue row in one transaction.
  Future<String> finish(String id, {Script? target}) async {
    final item = queueItemById(state, id);
    final d = item?.draft;
    if (item?.status != QueueStatus.ready || d == null) throw StateError('저장할 수 없는 파일이에요.');
    final error = BoundaryOps.validate(d.boundaries, d.paragraphs.length);
    if (error != null) throw StateError(error.message);
    if (!_saving.add(id)) throw StateError('이미 저장 중이에요.');
    try {
      await _writes;
      final repo = ref.read(scriptRepositoryProvider);
      if (item!.targetId != target?.id) throw StateError('대본을 다시 선택해 주세요.');
      final part = NewScript(
            importJobId: id,
            sourceJobs: item.sourceJobs,
            sourceWarnings: item.sourceWarnings,
            title: d.title,
            sourceName: d.sourceName,
            sourceFormat: d.sourceFormat,
            missedPages: item.missedPages,
            paragraphs: d.paragraphs,
            scenes: [for (final b in d.boundaries) NewScene(name: b.name, startIndex: b.start)],
      );
      final String result;
      if (target == null) {
        result = (await repo.createScript(part)).id;
      } else {
        await repo.appendScenes(target, part);
        result = target.id;
        ref.invalidate(scriptProvider(target.id));
      }
      _parts.remove(id);
      state = state.where((x) => x.id != id).toList();
      ref.invalidate(scriptRevisionProvider);
      return result;
    } finally {
      _saving.remove(id);
    }
  }
}

class ImportWarning extends Notifier<bool> {
  @override
  bool build() => false;
  void show() => state = true;
}

final importWarningProvider = NotifierProvider<ImportWarning, bool>(ImportWarning.new);
final importQueueProvider = NotifierProvider<ImportQueue, List<QueueItem>>(ImportQueue.new);
