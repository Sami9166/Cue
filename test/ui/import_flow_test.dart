import 'package:cue/app/app.dart';
import 'package:cue/app/router.dart';
import 'package:cue/data/providers.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

const demo = 'S#1. 연습실 / 늦은 오후\n서윤: 왔구나.\n유진: 기다렸어?\nS#2. 복도 / 해 질 녘\n서윤: 먼저 갈게.';

void main() {
  testWidgets('paste, split into scenes, saved script', (t) async {
    t.view.physicalSize = const Size(1170, 2532);
    t.view.devicePixelRatio = 3;
    addTearDown(t.view.reset);
    final c = ProviderContainer();
    addTearDown(c.dispose);
    await t.pumpWidget(UncontrolledProviderScope(container: c, child: const CueApp()));
    c.read(routerProvider).go('/import');
    await t.pumpAndSettle();
    await t.enterText(find.byKey(const Key('pasteTitle')), '여름이 끝나기 전에');
    await t.enterText(find.byKey(const Key('pasteText')), demo);
    await t.tap(find.text('이 글로 올리기'));
    await t.pumpAndSettle();
    await t.tap(find.text('씬 나누기'));
    await t.pumpAndSettle();
    await t.tap(find.text('씬 2개로 저장'));
    await t.pumpAndSettle();
    final list = await c.read(scriptRepositoryProvider).listScripts();
    expect((list.single.title, list.single.sceneCount), ('여름이 끝나기 전에', 2));
    expect(find.text('리딩'), findsOneWidget);
  });
}
