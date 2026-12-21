import 'package:cue/app/app.dart';
import 'package:cue/app/router.dart';
import 'package:cue/data/providers.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../support/test_store.dart';

const demo = 'S#1. 연습실 / 늦은 오후\n서윤: 왔구나.\n유진: 기다렸어?\nS#2. 복도 / 해 질 녘\n서윤: 먼저 갈게.';

void main() {
  testWidgets('paste route previews the two proposed scenes', (t) async {
    SharedPreferences.setMockInitialValues({});
    t.view.physicalSize = const Size(1170, 2532);
    t.view.devicePixelRatio = 3;
    addTearDown(t.view.reset);
    // Skips the launch wordmark, which waits for a native surface tests do not have.
    t.platformDispatcher.accessibilityFeaturesTestValue = const FakeAccessibilityFeatures(disableAnimations: true);
    addTearDown(t.platformDispatcher.clearAccessibilityFeaturesTestValue);
    final store = TestStore();
    final c = ProviderContainer(overrides: [databaseProvider.overrideWithValue(store.db)]);
    addTearDown(c.dispose);
    await t.pumpWidget(UncontrolledProviderScope(container: c, child: const CueApp()));
    c.read(routerProvider).go('/import');
    await t.pumpAndSettle();
    await t.enterText(find.byKey(const Key('pasteTitle')), '여름이 끝나기 전에');
    await t.enterText(find.byKey(const Key('pasteText')), demo);
    await t.tap(find.text('씬 나누기'));
    await t.pumpAndSettle();
    // Saving the script and scene data is covered by import_queue_test.dart.
    expect(find.text('씬 2개로 저장'), findsOneWidget);
    expect(find.text('대본 수정하기'), findsOneWidget);
    await t.tap(find.text('다음'));
    await t.pumpAndSettle();
    expect(find.text('문단 사이를 누르면 새 씬이 시작돼요.'), findsOneWidget);
    await t.tap(find.text('다음'));
    await t.pumpAndSettle();
    expect(find.text('두 씬 합치기'), findsOneWidget);
    await t.tap(find.text('확인'));
    await t.pumpAndSettle();
    expect(find.byTooltip('안내 닫기'), findsNothing);
    expect(find.text('씬 2개로 저장').hitTestable(), findsOneWidget);
    c.read(routerProvider).pop();
    await t.pumpAndSettle();
    expect(find.text(demo), findsOneWidget);
    expect(t.testTextInput.isVisible, isFalse);
    await t.pump(const Duration(seconds: 11)); // let the toast and sqflite's 10 s lock warning timer run out
    await t.pumpWidget(const SizedBox()); // disposes screens and their timers
  });
}
