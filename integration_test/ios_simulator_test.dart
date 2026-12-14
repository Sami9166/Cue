import 'dart:convert';
import 'dart:io';

import 'package:cue/app/app.dart';
import 'package:cue/app/router.dart';
import 'package:cue/data/providers.dart';
import 'package:cue/media/cue_media.dart';
import 'package:cue/shoot/take_saver.dart';
import 'package:cue/ui/onboarding/onboarding_screen.dart';
import 'package:cue/ui/reading/ink_canvas.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:video_player/video_player.dart';

const _scriptText =
    'S#1. 세탁방 / 밤\n민서: 아직 안 갔어?\n준: 기다리고 있었어.\n'
    'S#2. 가게 앞 / 밤\n민서: 이번엔 내가 갈게.';

Future<void> _until(WidgetTester t, Finder finder) async {
  for (var i = 0; i < 120; i++) {
    await t.pump(const Duration(milliseconds: 50));
    if (finder.evaluate().isNotEmpty) return;
    await t.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 50)),
    );
  }
  expect(finder, findsWidgets);
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets(
    'iOS simulator: read, annotate, reopen, and compare sample takes',
    (t) async {
      t.platformDispatcher.accessibilityFeaturesTestValue =
          const FakeAccessibilityFeatures(disableAnimations: true);
      addTearDown(t.platformDispatcher.clearAccessibilityFeaturesTestValue);
      final c = ProviderContainer(
        overrides: [onboardedProvider.overrideWithValue(true)],
      );
      addTearDown(c.dispose);
      await t.pumpWidget(
        UncontrolledProviderScope(container: c, child: const CueApp()),
      );
      final router = c.read(routerProvider);
      router.go('/import?paste=1');
      await _until(t, find.byKey(const Key('pasteTitle')));
      final title = 'Cue iOS ${DateTime.now().microsecondsSinceEpoch}';
      await t.enterText(find.byKey(const Key('pasteTitle')), title);
      await t.enterText(find.byKey(const Key('pasteText')), _scriptText);
      await t.tap(find.text('이 글로 올리기'));
      await _until(t, find.text('씬 나누기'));
      await t.tap(find.text('씬 나누기'));
      await _until(t, find.text('씬 2개로 저장'));
      await t.tap(find.text('씬 2개로 저장'));
      await _until(t, find.text(title));
      final scripts = c.read(scriptRepositoryProvider);
      final summary = (await scripts.listScripts()).singleWhere(
        (s) => s.title == title,
      );
      final script = (await scripts.getScript(summary.id))!;
      expect(script.scenes, hasLength(2));
      final readerPath = '/script/${script.id}/read/0';
      router.go(readerPath);

      final tools = find.byTooltip('필기 도구');
      await _until(t, tools);
      await t.tap(tools);
      final line = find.byWidgetPredicate(
        (w) =>
            w is SelectableText &&
            (w.textSpan?.toPlainText() ?? w.data ?? '').contains('아직 안 갔어?'),
      );
      await _until(t, line);
      await t.tap(line);
      await t.pumpAndSettle();
      final annotations = c.read(annotationRepositoryProvider);
      expect(await annotations.highlightsFor(script.id), hasLength(1));

      await t.tap(find.byTooltip('손필기'));
      await t.pumpAndSettle();
      final canvas = find.byWidgetPredicate(
        (w) =>
            w is InkCanvas &&
            w.paragraphId ==
                script.paragraphs
                    .firstWhere((p) => p.text.contains('아직 안 갔어?'))
                    .id,
      );
      final box = t.getRect(canvas);
      final gesture = await t.startGesture(
        box.topLeft + Offset(box.width * .70, box.height * .75),
        kind: PointerDeviceKind.stylus,
      );
      await gesture.moveBy(const Offset(32, -5));
      await gesture.up();
      await t.pumpAndSettle();
      final ink = (await annotations.inksFor(script.id)).single;

      router.go('/library');
      await _until(t, find.text(title));
      router.go(readerPath);
      await _until(t, canvas);
      await t.pumpAndSettle();
      expect(t.widget<InkCanvas>(canvas).strokes.single.id, ink.id);
      expect(await annotations.highlightsFor(script.id), hasLength(1));
      debugPrint('CUE_SIM_READER: import, highlight, ink and reopen passed');

      final tmp = await Directory.systemTemp.createTemp('cue-ios-');
      addTearDown(() => tmp.delete(recursive: true));
      final file = File('${tmp.path}/clip.mp4');
      const clip = String.fromEnvironment('CUE_TEST_CLIP');
      expect(clip, isNotEmpty);
      await file.writeAsBytes(base64Decode(clip));

      final media = c.read(cueMediaProvider);
      final duration = await media.durationMs(file.path);
      expect(duration, greaterThan(1000));
      final takes = c.read(takeRepositoryProvider);
      final saver = TakeSaver(media, takes);
      final ids = <String>[];
      for (final n in [1, 2]) {
        final result = await saver.save(
          SaveRequest(
            tempPath: file.path,
            name: 'Cue test $n',
            takeNo: n,
            durationMs: duration,
            scriptId: script.id,
            sceneId: script.scenes.first.id,
            description: '샘플 $n',
          ),
        );
        expect(
          result,
          isA<TakeSaved>(),
          reason: result is FileSaveFailed ? result.message : null,
        );
        ids.add((result as TakeSaved).take.id);
      }
      expect(await takes.takesForScene(script.scenes.first.id), hasLength(2));
      router.go('/compare/${ids[0]}/${ids[1]}');
      final players = find.byType(VideoPlayer);
      await _until(t, players);
      expect(players, findsNWidgets(2));
      final controllers = t
          .widgetList<VideoPlayer>(players)
          .map((p) => p.controller)
          .toList();
      await Future.wait(controllers.map((p) => p.play()));
      await t.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 600)),
      );
      for (final p in controllers) {
        expect((await p.position)!.inMilliseconds, greaterThan(0));
        await p.pause();
      }
      debugPrint(
        'CUE_SIM_MEDIA: Photos save, reopen and two-player playback passed',
      );

      router.go('/shoot');
      final unavailable = find.byWidgetPredicate(
        (w) =>
            w is Text &&
            (w.data == '카메라를 열지 못했어요.' || w.data == '카메라와 마이크 권한이 필요해요.'),
      );
      await _until(t, unavailable);
      debugPrint('CUE_SIM_CAMERA: missing/denied camera handled without crash');
      expect(t.takeException(), isNull);
      await t.pumpWidget(const SizedBox.shrink());
    },
  );
}
