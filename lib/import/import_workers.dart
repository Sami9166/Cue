import 'dart:async';
import 'dart:collection';
import 'dart:isolate';
import 'dart:typed_data';

import 'extract/extractor.dart';
import 'extract/paragraphs.dart';

typedef ImportJob = Future<void> Function(ImportWorker worker);

/// Shared across picker sessions. Each lane owns at most one parser isolate.
class ImportWorkers {
  final _pending = Queue<(ImportJob, Completer<void>)>();
  int _active = 0;

  Future<void> submit(ImportJob job) {
    final done = Completer<void>();
    _pending.add((job, done));
    if (_active < 2) unawaited(_drain());
    return done.future;
  }

  Future<void> _drain() async {
    _active++;
    final worker = ImportWorker();
    try {
      while (_pending.isNotEmpty) {
        final (job, done) = _pending.removeFirst();
        try {
          await job(worker);
          done.complete();
        } catch (error, stack) {
          done.completeError(error, stack);
        }
      }
    } finally {
      _active--;
      worker.close();
    }
  }
}

/// Native PDF, OCR and HWP calls stay on the Flutter side. Only plain data
/// crosses the port, and a lane waits for each response before sending more.
class ImportWorker {
  ReceivePort? _port;
  Isolate? _isolate;
  StreamIterator<dynamic>? _responses;
  SendPort? _requests;

  Future<List<String>> parse(String name, Uint8List bytes) =>
      _send((name, TransferableTypedData.fromList([bytes])));

  Future<List<String>> split(List<String> pages) => _send(pages);

  Future<List<String>> _send(Object request) async {
    try {
      if (_requests == null) {
        final port = _port = ReceivePort();
        _responses = StreamIterator(port);
        _isolate = await Isolate.spawn(_run, port.sendPort,
            onExit: port.sendPort, onError: port.sendPort, debugName: 'Cue import');
        _requests = await _next() as SendPort;
      }
      _requests!.send(request);
      final result = await _next();
      if (result is ExtractionFailure) throw ExtractionException(result);
      return result as List<String>;
    } on ExtractionException {
      rethrow;
    } catch (_) {
      close();
      rethrow;
    }
  }

  Future<Object> _next() async {
    final responses = _responses!;
    if (!await responses.moveNext() || responses.current == null) {
      throw StateError('Import worker exited');
    }
    return responses.current as Object;
  }

  void close() {
    _isolate?.kill(priority: Isolate.immediate);
    _port?.close();
    _requests = null;
    _responses = null;
    _isolate = null;
    _port = null;
  }

  static Future<void> _run(SendPort reply) async {
    final requests = ReceivePort();
    reply.send(requests.sendPort);
    await for (final request in requests) {
      try {
        if (request is List<String>) {
          reply.send(nonEmpty(splitParagraphs(request)));
        } else {
          final (name, data) = request as (String, TransferableTypedData);
          final parser = extractorFor(name);
          if (parser == null) throw const ExtractionException(ExtractionFailure.unsupported);
          reply.send(await parser.extract(data.materialize().asUint8List()));
        }
      } on ExtractionException catch (e) {
        reply.send(e.reason);
      } catch (_) {
        reply.send(ExtractionFailure.corrupt);
      }
    }
  }
}
