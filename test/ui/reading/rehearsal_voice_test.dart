import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:cue/domain/script.dart';
import 'package:cue/ui/reading/rehearsal.dart';
import 'package:cue/ui/reading/voice_pack.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test(
    'a take waits for the first actor line and advances without buttons',
    () async {
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      final config = File('assets/voice/pack.json').readAsStringSync();
      messenger.setMockMessageHandler(
        'flutter/assets',
        (_) async =>
            ByteData.sublistView(Uint8List.fromList(utf8.encode(config))),
      );
      SharedPreferences.setMockInitialValues({
        'voice.auto': false,
        'voice.loop': true,
        'voice.delay': 3000,
      });
      const channel = MethodChannel('cue/rehearsal');
      final heard = Completer<void>();
      final calls = <MethodCall>[];
      messenger.setMockMethodCallHandler(channel, (call) async {
        if (call.method == 'supports') return true;
        calls.add(call);
        if (call.method == 'listen') await heard.future;
        return null;
      });
      addTearDown(() {
        messenger.setMockMethodCallHandler(channel, null);
        messenger.setMockMessageHandler('flutter/assets', null);
        rootBundle.evict('assets/voice/pack.json');
      });
      final pack = (await VoicePack.load())!;
      final script = Script(
        id: 'take',
        title: '촬영',
        sourceName: '대본',
        sourceFormat: 'txt',
        createdAt: DateTime(2026),
        paragraphs: const [],
        scenes: const [],
      );
      final session = Rehearsal();
      final running = session.start(pack, script, [
        (id: '1', name: '나', text: '안녕', mine: true),
        (id: '1b', name: '나', text: '잘 지냈어?', mine: true),
        (id: '2', name: '상대', text: '왔어?', mine: false),
      ], recording: true);
      for (var i = 0; i < 10; i++) {
        await Future<void>.delayed(Duration.zero);
      }
      expect(calls.map((c) => c.method), ['listen', 'prepare']);
      final listen = calls.first;
      expect(listen.arguments['silenceMs'], 3000);
      expect(listen.arguments['turnId'], isA<int>());
      expect(calls.last.arguments['text'], '왔어?');
      expect(calls.where((c) => c.method == 'speak'), isEmpty);
      heard.complete();
      await running;
      expect(calls.where((c) => c.method == 'listen'), hasLength(1));
      expect(calls.where((c) => c.method == 'speak'), hasLength(1));
      expect(session.active, isFalse);
      expect(VoiceOptions.delays, [1000, 1500, 3000]);
      session.dispose();
    },
  );
  test('automatic reading resumes the current group and ignores stale speech', () async {
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    final config = File('assets/voice/pack.json').readAsStringSync();
    messenger.setMockMessageHandler(
      'flutter/assets',
      (_) async =>
          ByteData.sublistView(Uint8List.fromList(utf8.encode(config))),
    );
    const channel = MethodChannel('cue/rehearsal');
    final calls = <MethodCall>[];
    final heard = <Completer<void>>[];
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'supports') return true;
      calls.add(call);
      if (call.method == 'listen') {
        final turn = Completer<void>();
        heard.add(turn);
        await turn.future;
      }
      return null;
    });
    addTearDown(() {
      messenger.setMockMethodCallHandler(channel, null);
      messenger.setMockMessageHandler('flutter/assets', null);
      rootBundle.evict('assets/voice/pack.json');
    });
    final pack = (await VoicePack.load())!;
    final script = Script(
      id: 'voice',
      title: '연습',
      sourceName: '대본',
      sourceFormat: 'txt',
      createdAt: DateTime(2026),
      paragraphs: const [],
      scenes: const [],
    );
    final session = Rehearsal();
    final running = session.start(pack, script, [
      (id: '1', name: '상대', text: '먼저', mine: false),
      (id: '2', name: '나', text: '둘', mine: true),
      (id: '3', name: '나', text: '셋', mine: true),
      (id: '4', name: '상대', text: '마지막', mine: false),
    ], preparedOptions: VoiceOptions(pack));
    Future<void> flush() async {
      for (var i = 0; i < 10; i++) {
        await Future<void>.delayed(Duration.zero);
      }
    }
    Future<void> detected(int id) async {
      await messenger.handlePlatformMessage(
        channel.name,
        const StandardMethodCodec().encodeMethodCall(
          MethodCall('voiceDetected', {'turnId': id}),
        ),
        null,
      );
    }

    await flush();
    expect(heard, hasLength(1));
    expect(session.current, '2');
    final firstId = calls.firstWhere((c) => c.method == 'listen').arguments['turnId'] as int;
    await detected(firstId + 1);
    expect(session.status, '내 차례');
    await detected(firstId);
    expect(session.status, '듣는 중');
    await session.pauseForSettings();
    expect(session.status, '일시정지');
    session.options = VoiceOptions(pack)..delay = 3000;
    session.resume();
    await flush();
    expect(heard, hasLength(2));
    expect(session.current, '2');
    final listens = calls.where((c) => c.method == 'listen').toList();
    final secondId = listens.last.arguments['turnId'] as int;
    expect(secondId, isNot(firstId));
    expect(listens.last.arguments['silenceMs'], 3000);
    await detected(firstId);
    expect(session.status, '내 차례');
    await detected(secondId);
    expect(session.status, '듣는 중');
    heard.first.complete();
    heard.last.complete();
    await running;
    await flush();
    expect(calls.where((c) => c.method == 'listen'), hasLength(2));
    expect(calls.where((c) => c.method == 'speak').map((c) => c.arguments['text']),
        ['먼저', '마지막']);
    expect(session.status, '연습을 마쳤어요.');
    session.dispose();
  });

  test(
    'verified voice files can be installed and reused without a download',
    () async {
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      final directory = await Directory.systemTemp.createTemp(
        'cue-voice-test-',
      );
      addTearDown(() async {
        messenger.setMockMethodCallHandler(
          const MethodChannel('cue/rehearsal'),
          null,
        );
        messenger.setMockMessageHandler('flutter/assets', null);
        await directory.delete(recursive: true);
      });
      final config = jsonDecode(
        File('assets/voice/pack.json').readAsStringSync(),
      ) as Map<String, dynamic>;
      final data = utf8.encode('abc');
      for (final file in config['files'] as List) {
        file['bytes'] = data.length;
        file['sha256'] = sha256.convert(data).toString();
        final target = File('${directory.path}/${file['path']}');
        await target.parent.create(recursive: true);
        await target.writeAsBytes(data);
      }
      messenger.setMockMessageHandler(
        'flutter/assets',
        (_) async => ByteData.sublistView(
          Uint8List.fromList(utf8.encode(jsonEncode(config))),
        ),
      );
      messenger.setMockMethodCallHandler(const MethodChannel('cue/rehearsal'), (
        call,
      ) async {
        if (call.method == 'supports') return true;
        if (call.method == 'modelDirectory') return directory.path;
        return null;
      });
      final pack = (await VoicePack.load())!;
      expect(await pack.isDownloaded(), isFalse);
      final progress = <double>[];
      await pack.download(onProgress: progress.add).done;
      expect(await pack.isDownloaded(), isTrue);
      expect(progress.last, 1);
      final cancelled = pack.download(onProgress: (_) {})..cancel();
      await expectLater(cancelled.done, throwsA(isA<VoiceDownloadCancelled>()));
      expect(await pack.isDownloaded(), isTrue);
      final damaged = File('${directory.path}/onnx/tts.json');
      await damaged.writeAsBytes(utf8.encode('bad'));
      await damaged.setLastModified(
        DateTime.now().add(const Duration(minutes: 1)),
      );
      expect(await pack.isDownloaded(), isFalse);
    },
  );

  test('resume waits for native stop before speaking again', () async {
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    final config = File('assets/voice/pack.json').readAsStringSync();
    messenger.setMockMessageHandler(
      'flutter/assets',
      (_) async =>
          ByteData.sublistView(Uint8List.fromList(utf8.encode(config))),
    );
    SharedPreferences.setMockInitialValues({'voice.auto': false});
    final stop = Completer<void>();
    final spoken = <Completer<void>>[];
    const channel = MethodChannel('cue/rehearsal');
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'supports') return true;
      if (call.method == 'speak') {
        final speech = Completer<void>();
        spoken.add(speech);
        await speech.future;
      }
      if (call.method == 'stop') await stop.future;
      return null;
    });
    addTearDown(() {
      messenger.setMockMethodCallHandler(channel, null);
      messenger.setMockMessageHandler('flutter/assets', null);
    });
    final pack = await VoicePack.load();
    expect(pack, isNotNull);
    final script = Script(
      id: 'voice',
      title: '연습',
      sourceName: '대본',
      sourceFormat: 'txt',
      createdAt: DateTime(2026),
      paragraphs: const [],
      scenes: const [],
    );
    final session = Rehearsal();
    final start = session.start(pack!, script, [
      (id: 'line', name: '상대역', text: '정말 안 갈 거야?', mine: false),
    ]);
    Future<void> flush() async {
      for (var i = 0; i < 5; i++) {
        await Future<void>.delayed(Duration.zero);
      }
    }

    await flush();
    expect(spoken, hasLength(1));
    session.pause();
    session.resume();
    await flush();
    expect(
      spoken,
      hasLength(1),
      reason: 'Pending stop must not cancel resumed speech.',
    );
    stop.complete();
    spoken.first.complete();
    await flush();
    expect(spoken, hasLength(2));
    spoken.last.complete();
    await start;
    await flush();
    expect(session.active, isFalse);
    session.dispose();
  });
}
