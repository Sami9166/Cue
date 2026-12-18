part of 'import_queue.dart';

// Part -1 holds the editable draft. Positive and zero parts hold one input
// each until extraction succeeds. Small rows fit Android's cursor window.
class _ImportStore {
  _ImportStore(this.database);
  final Future<Database> database;

  Future<void> enqueue(Map<QueueItem, List<ImportSource>> jobs) async {
    final batch = (await database).batch();
    jobs.forEach((item, files) {
      batch.insert('import_jobs', {
        'id': item.id, 'name': item.fileName, 'ext': item.ext,
        'status': item.status.name,
        'target_id': item.targetId, 'batch_id': item.batchId,
        'paths': jsonEncode([for (final f in files) f.path]),
      });
    });
    await batch.commit(noResult: true);
  }

  Future<void> _write(Transaction txn, String id, int part, Uint8List bytes) async {
    const size = 256 * 1024;
    for (var offset = 0; offset < bytes.length; offset += size) {
      await txn.insert('import_parts', {
        'job': id, 'part': part, 'seq': offset ~/ size,
        'data': Uint8List.sublistView(bytes, offset, min(offset + size, bytes.length)),
      });
    }
  }

  Future<Uint8List?> _read(String id, int part) async {
    final rows = await (await database).query('import_parts', columns: ['data'],
        where: 'job = ? AND part = ?', whereArgs: [id, part], orderBy: 'seq');
    if (rows.isEmpty) return null;
    final bytes = BytesBuilder(copy: false);
    for (final row in rows) {
      bytes.add(row['data'] as Uint8List);
    }
    return bytes.takeBytes();
  }

  Future<Uint8List> input(String id, int index, ImportSource source) async {
    final stored = await _read(id, index);
    if (stored != null) return stored;
    final bytes = await source.read();
    checkSize(bytes);
    await (await database).transaction((txn) => _write(txn, id, index, bytes));
    return bytes;
  }

  Future<void> save(QueueItem item) async {
    final d = item.draft;
    final fields = {'status': item.status.name, 'failure': item.failure?.name};
    final db = await database;
    if (d == null) {
      await db.update('import_jobs', fields, where: 'id = ?', whereArgs: [item.id]);
      return;
    }
    final bytes = utf8.encode(jsonEncode({
      'title': d.title, 'source': d.sourceName, 'format': d.sourceFormat,
      'jobs': item.sourceJobs, 'warnings': item.sourceWarnings,
      'text': d.paragraphs, 'missed': item.missedPages,
      'boundaries': [for (final b in d.boundaries) [b.name, b.start]],
      'proposal': [for (final b in d.proposal) [b.name, b.start]],
    }));
    await db.transaction((txn) async {
      await txn.insert('import_jobs', {
        'id': item.id, 'name': item.fileName, 'ext': item.ext, 'target_id': item.targetId, 'batch_id': item.batchId, ...fields,
      }, conflictAlgorithm: ConflictAlgorithm.ignore);
      await txn.update('import_jobs', {...fields, 'paths': '[]'},
          where: 'id = ?', whereArgs: [item.id]);
      await txn.delete('import_parts', where: 'job = ?', whereArgs: [item.id]);
      await _write(txn, item.id, -1, bytes);
    });
  }

  Future<void> remove(String id) async {
    await (await database).delete('import_jobs', where: 'id = ?', whereArgs: [id]);
  }

  Future<Map<QueueItem, List<ImportSource>>> load() async {
    final rows = await (await database).query('import_jobs', orderBy: 'rowid');
    final jobs = <QueueItem, List<ImportSource>>{};
    for (final row in rows) {
      final id = row['id'] as String;
      final name = row['name'] as String;
      final ext = row['ext'] as String;
      final paths = jsonDecode(row['paths'] as String) as List;
      final status = QueueStatus.values.byName(row['status'] as String);
      final failure = row['failure'] as String?;
      var item = QueueItem(id: id, fileName: name, ext: ext,
          targetId: row['target_id'] as String?, batchId: row['batch_id'] as String?,
          status: status == QueueStatus.extracting ? QueueStatus.waiting : status,
          failure: failure == null ? null : ExtractionFailure.values.byName(failure));
      if (status == QueueStatus.ready) {
        final data = jsonDecode(utf8.decode((await _read(id, -1))!));
        List<Boundary> scenes(String key) => [
          for (final pair in data[key]) Boundary(name: pair[0], start: pair[1]),
        ];
        item = item.copyWith(
          sourceJobs: List<String>.from(data['jobs'] ?? const []),
          sourceWarnings: List<String>.from(data['warnings'] ?? const []),
          missedPages: List<int>.from(data['missed']),
          draft: ImportDraft(title: data['title'], sourceName: data['source'],
              sourceFormat: data['format'], paragraphs: List<String>.from(data['text']),
              boundaries: scenes('boundaries'), proposal: scenes('proposal')),
        );
      }
      jobs[item] = [
        for (final path in paths)
          ImportSource.lazy(name, () async {
            if (path == null || !await File(path).exists()) {
              throw const ExtractionException(ExtractionFailure.missingSource);
            }
            if (await File(path).length() > maxImportBytes) {
              throw const ExtractionException(ExtractionFailure.tooLarge);
            }
            return File(path).readAsBytes();
          }, path: path),
      ];
    }
    return jobs;
  }
}
