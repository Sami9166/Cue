import 'package:cue/data/providers.dart';
import 'package:cue/domain/new_script.dart';
import 'package:cue/ui/reading/reading_controller.dart';
import 'package:cue/ui/reading/speaker_editor.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/test_store.dart';

void main() {
  testWidgets('대본 전체 배역 변경은 직접 고친 줄을 보존하고 한 줄씩 되돌릴 수 있다', (tester) async {
    final store = (await tester.runAsync(() async => TestStore()))!;
    final script = (await tester.runAsync(
      () => store.scripts.createScript(
        const NewScript(
          title: '연습',
          sourceName: '연습.txt',
          sourceFormat: 'txt',
          paragraphs: [
            '민호: 왔어?',
            '지아: 응.',
            '민호: 왜?',
            '지아: 그냥.',
            '민수: 그래.',
            '현수: 알겠어.',
          ],
          scenes: [
            NewScene(name: '방', startIndex: 0),
            NewScene(name: '길', startIndex: 2),
          ],
        ),
      ),
    ))!;
    final lines = script.paragraphs;
    await tester.runAsync(
      () => store.scripts.setSpeaker(script.id, {lines.last.id}, '민호'),
    );
    final c = ProviderContainer(
      overrides: [databaseProvider.overrideWithValue(store.db)],
    );
    addTearDown(c.dispose);
    final provider = readingProvider(script.id);
    await tester.runAsync(() async {
      c.listen(provider, (_, _) {});
      await c.read(provider.future);
    });
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: c,
        child: MaterialApp(home: SpeakerEditor(scriptId: script.id)),
      ),
    );
    Future<void> tap(String text) async {
      await tester.tap(find.text(text).last);
      await tester.pumpAndSettle();
      if (text == '왔어?' || text == '민호: 왔어?') {
        // Opening the editor fetches the full script asynchronously.
        for (var i = 0; i < 100 && find.text('배역 선택').evaluate().isEmpty; i++) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 10)),
          );
          await tester.pumpAndSettle();
        }
        expect(find.text('배역 선택'), findsOneWidget);
      }
    }

    Future<void> save(String action, String? expected) async {
      await tester.tap(find.text(action));
      for (var i = 0; i < 100; i++) {
        await tester.pump(const Duration(milliseconds: 50));
        if (c.read(provider).requireValue.paragraphs.first.speakerOverride ==
            expected)
          break;
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 10)),
        );
      }
      expect(
        c.read(provider).requireValue.paragraphs.first.speakerOverride,
        expected,
      );
      await tester.runAsync(() async {
        final saved = (await store.scripts.getScript(script.id))!.paragraphs;
        expect(saved.first.speakerOverride, expected);
        expect(saved[2].speakerOverride, '지아');
        expect(saved.last.speakerOverride, '민호');
      });
      await tester.pumpAndSettle();
    }

    await tap('왔어?');
    expect(find.textContaining('대본 전체'), findsNothing);
    expect(find.byType(TextField), findsNothing);
    expect(find.text('민수'), findsNothing);
    await tap('＋ 직접 입력');
    await tester.enterText(find.byType(TextField), '민');
    await tester.pumpAndSettle();
    expect(find.text('다른 씬'), findsOneWidget);
    await tap('민수');
    expect(
      tester.widget<TextField>(find.byType(TextField)).controller!.text,
      '민수',
    );
    await tap('지아');
    expect(find.byType(TextField), findsNothing);
    await tap('＋ 직접 입력');
    await tester.tap(find.byTooltip('직접 입력 닫기'));
    await tester.pumpAndSettle();
    expect(find.byType(TextField), findsNothing);
    await tap('대본 전체에서 ‘민호’ 대사 2줄 변경');
    await save('2줄 변경', '지아');
    await tap('왔어?');
    await tap('지문');
    await save('저장', '');
    await tap('민호: 왔어?');
    await save('자동 인식으로 되돌리기', null);
  });
}
