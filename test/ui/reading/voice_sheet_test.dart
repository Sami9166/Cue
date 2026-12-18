import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:cue/app/theme.dart';
import 'package:cue/ui/reading/rehearsal.dart';
import 'package:cue/ui/reading/voice_pack.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('cue/rehearsal');
  const turns = <Turn>[
    (id: '1', name: '상대', text: '여기서 기다렸어?', mine: false),
    (id: '2', name: '나', text: '응, 방금 왔어.', mine: true),
  ];
  late VoicePack pack;
  late List<MethodCall> calls;
  Completer<void>? speech;
  var failSpeech = false;
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  setUp(() async {
    calls = [];
    speech = null;
    failSpeech = false;
    final config = File('assets/voice/pack.json').readAsStringSync();
    messenger.setMockMessageHandler(
      'flutter/assets',
      (_) async =>
          ByteData.sublistView(Uint8List.fromList(utf8.encode(config))),
    );
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'supports') return true;
      calls.add(call);
      if (call.method == 'speak') {
        if (failSpeech) throw PlatformException(code: 'unavailable');
        speech = Completer<void>();
        await speech!.future;
      }
      if (call.method == 'stop' && speech != null && !speech!.isCompleted) {
        speech!.complete();
      }
      return null;
    });
    pack = (await VoicePack.load())!;
  });

  tearDown(() {
    messenger.setMockMethodCallHandler(channel, null);
    messenger.setMockMessageHandler('flutter/assets', null);
    rootBundle.evict('assets/voice/pack.json');
  });

  Future<void> openSheet(
    WidgetTester tester,
    VoiceOptions options,
    void Function(bool?) onResult, {
    bool recording = false,
    bool editing = false,
  }) async {
    tester.view.physicalSize = const Size(640, 360);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      MaterialApp(
        theme: cueTheme(),
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () async => onResult(
                await voiceSheet(
                  context,
                  options,
                  turns,
                  false,
                  recording: recording,
                  editing: editing,
                ),
              ),
              child: const Text('열기'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('열기'));
    await tester.pumpAndSettle();
  }

  testWidgets('camera sheet previews without choosing and cancels changes', (
    tester,
  ) async {
    final options = VoiceOptions(pack)..choices['상대'] = 'M1';
    bool? result;
    var closed = false;
    await openSheet(tester, options, (value) {
      closed = true;
      result = value;
    }, recording: true, editing: true);

    expect(find.text('촬영 음성 설정'), findsOneWidget);
    expect(find.text('적용하기'), findsOneWidget);
    expect(find.text('대사 자동 넘기기'), findsNothing);
    expect(find.text('내 대사 가리기'), findsNothing);
    expect(find.text('씬 반복'), findsNothing);
    expect(find.text('내 대사 후 대기'), findsOneWidget);
    await tester.tap(find.text('남성 1'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('미리 듣기').at(1));
    await tester.pumpAndSettle();
    expect(calls.first.method, 'speak');
    expect(calls.first.arguments, {'voice': 'F1', 'text': '여기서 기다렸어?'});
    expect(find.byTooltip('미리 듣기 중지'), findsOneWidget);
    expect(options.choices['상대'], 'M1');

    await tester.tap(find.text('여성 1'));
    await tester.pumpAndSettle();
    expect(calls.where((call) => call.method == 'stop'), hasLength(1));
    expect(find.text('여성 1'), findsOneWidget);
    await tester.tap(find.byTooltip('닫기'));
    await tester.pumpAndSettle();
    expect(closed, isTrue);
    expect(result, isNull);
    expect(options.choices['상대'], 'M1');
  });

  testWidgets('reading applies settings and hides delay for manual advance', (
    tester,
  ) async {
    final options = VoiceOptions(pack)..choices['상대'] = 'M1';
    bool? result;
    await openSheet(tester, options, (value) => result = value, editing: true);
    expect(find.text('음성 설정'), findsOneWidget);
    await tester.tap(find.text('대사 자동 넘기기'));
    await tester.pumpAndSettle();
    expect(find.text('내 대사 후 대기'), findsNothing);
    await tester.ensureVisible(find.text('내 대사 가리기'));
    await tester.tap(find.text('내 대사 가리기'));
    await tester.ensureVisible(find.text('적용하기'));
    await tester.tap(find.text('적용하기'));
    await tester.pumpAndSettle();
    expect(result, isTrue);
    expect(options.automatic, isFalse);
  });

  testWidgets('preview reports playback failure without choosing a voice', (
    tester,
  ) async {
    failSpeech = true;
    final options = VoiceOptions(pack)..choices['상대'] = 'M1';
    bool? result;
    await openSheet(
      tester,
      options,
      (value) => result = value,
      recording: true,
    );
    await tester.tap(find.text('남성 1'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('미리 듣기').at(0));
    await tester.pumpAndSettle();
    expect(calls.where((call) => call.method == 'speak'), hasLength(1));
    expect(calls.where((call) => call.method == 'stop'), hasLength(1));
    expect(find.text('목소리를 재생하지 못했어요.'), findsOneWidget);
    await tester.tap(
      find.descendant(of: find.byType(Dialog), matching: find.byTooltip('닫기')),
    );
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('음성 켜기'));
    await tester.tap(find.text('음성 켜기'));
    await tester.pumpAndSettle();
    expect(result, isTrue);
    expect(options.choices['상대'], 'M1');
  });
}
