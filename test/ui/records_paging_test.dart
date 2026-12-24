import 'dart:async';

import 'package:cue/data/queries.dart';
import 'package:cue/data/records_page.dart';
import 'package:cue/domain/take.dart';
import 'package:cue/ui/shoot/common.dart';
import 'package:cue/ui/common/widgets.dart';
import 'package:cue/ui/records/records_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite/sqflite.dart';

class FailingPageStore extends RecordsPageStore {
  FailingPageStore() : super(Completer<Database>().future);
  int calls = 0;

  @override
  Future<List<NoteListEntry>> notes({int limit = 30, String search = '', DateTime? beforeDate, String? beforeId, bool byScript = false, String? beforeSource, String? beforeScriptId}) async => [];

  @override
  Future<List<TakeListEntry>> takes({
    int limit = 30,
    DateTime? beforeCreatedAt,
    String? beforeId,
    bool byScript = false,
    String? beforeSource,
    String? beforeScriptId,
  }) async {
    calls++;
    throw StateError('offline');
  }
}

class PagingStore extends FailingPageStore {
  @override
  Future<List<String>> takeIds() async => [for (var i = 0; i < 35; i++) '$i'];

  @override
  Future<List<TakeListEntry>> takes({int limit = 30, DateTime? beforeCreatedAt, String? beforeId, bool byScript = false, String? beforeSource, String? beforeScriptId}) async {
    calls++;
    final start = beforeId == null ? 0 : int.parse(beforeId) + 1;
    return [
      for (var i = start; i < (start + limit).clamp(0, 35); i++)
        TakeListEntry(Take(id: '$i', scriptId: i == 2 ? 's' : null, sceneId: i == 2 ? 'sc' : null, takeNo: i, fileName: '영상 $i', mediaUri: 'content://$i', durationMs: 1000, createdAt: DateTime(2026, 1, 1).subtract(Duration(seconds: i))), null, -1, 0),
    ];
  }
}

class _NoteStore extends FailingPageStore {
  @override
  Future<List<NoteListEntry>> notes({int limit = 30, String search = '', DateTime? beforeDate, String? beforeId, bool byScript = false, String? beforeSource, String? beforeScriptId}) async => [
    for (final kind in [0, 1])
      NoteListEntry({'kind': kind, 'date': 0, 'body': '메모 $kind', 'id': 'same-id'}),
  ];

  @override
  Future<List<({bool isMemo, String id})>> noteIds(String search) async =>
      [(isMemo: true, id: 'same-id'), (isMemo: false, id: 'same-id')];
}

void main() {
  testWidgets('long press selects notes, select all includes video notes, back cancels', (tester) async {
    SharedPreferences.setMockInitialValues({});
    await tester.pumpWidget(ProviderScope(
      overrides: [recordsPageStoreProvider.overrideWithValue(_NoteStore())],
      child: const MaterialApp(home: RecordsScreen()),
    ));
    await tester.pumpAndSettle();
    await tester.tap(find.text('확인'));
    await tester.pumpAndSettle();
    await tester.longPress(find.text('메모 0'));
    await tester.pumpAndSettle();
    expect(find.text('1개 선택'), findsOneWidget);
    await tester.tap(find.text('전체 선택'));
    await tester.pumpAndSettle();
    expect(find.text('2개 선택'), findsOneWidget);
    await tester.tap(find.byType(Checkbox).last);
    await tester.pumpAndSettle();
    expect(find.text('1개 선택'), findsOneWidget);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('삭제'), findsNothing);
    await tester.longPress(find.text('메모 1'));
    await tester.pumpAndSettle();
    expect(find.text('1개 선택'), findsOneWidget);
  });
  testWidgets('comparison keeps first selection while loading later pages', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final store = PagingStore();
    await tester.pumpWidget(ProviderScope(
      overrides: [
        recordsPageStoreProvider.overrideWithValue(store),
        videoExistsProvider.overrideWith((ref, uri) async => true),
      ],
      child: const MaterialApp(home: RecordsScreen()),
    ));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));
    await tester.tap(find.text('테이크'));
    await tester.pumpAndSettle();
    expect(find.text('영상 0'), findsOneWidget);
    await tester.tap(find.text('확인'));
    await tester.pumpAndSettle();
    await tester.longPress(find.text('영상 0'));
    await tester.pumpAndSettle();
    Finder action(String label) => find.byWidgetPredicate((w) => w is CueButton && w.label == label);
    bool enabled(String label) => tester.widget<CueButton>(action(label)).onPressed != null;
    expect(find.text('1개 선택'), findsOneWidget);
    expect(enabled('삭제'), isTrue);
    expect(enabled('비교하기'), isFalse);
    Future<void> tapBox(int i) async {
      final label = find.text('영상 $i');
      final scrollable = find.byType(Scrollable).first;
      tester.state<ScrollableState>(scrollable).position.jumpTo(0);
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(label, 120, scrollable: scrollable);
      await tester.pumpAndSettle();
      final row = find.ancestor(
        of: label,
        matching: find.byType(MergeSemantics),
      ).first;
      final box = find.descendant(of: row, matching: find.byType(Checkbox));
      expect(box, findsOneWidget);
      await tester.ensureVisible(box);
      await tester.pumpAndSettle();
      await tester.tap(box);
      await tester.pumpAndSettle();
    }
    await tapBox(2);
    expect(enabled('비교하기'), isFalse);
    expect(enabled('삭제'), isTrue);
    await tapBox(1);
    expect(find.text('3개 선택'), findsOneWidget);
    expect(enabled('비교하기'), isFalse);
    await tapBox(2);
    expect(enabled('비교하기'), isTrue);
    await tester.tap(find.text('전체 선택'));
    await tester.pumpAndSettle();
    expect(find.text('35개 선택'), findsOneWidget);
    await tester.tap(find.text('전체 해제'));
    await tester.pumpAndSettle();
    expect(enabled('삭제'), isFalse);
    await tapBox(0);
    expect(tester.widgetList<Checkbox>(find.byType(Checkbox)).any((box) => box.value == true), isTrue);
    await tester.dragUntilVisible(find.text('영상 34'), find.byType(ListView), const Offset(0, -450));
    await tester.pumpAndSettle();
    expect(store.calls, greaterThanOrEqualTo(2));
    expect(find.textContaining('선택'), findsWidgets);
    await tester.tapAt(tester.getCenter(find.text('영상 34')));
    await tester.pumpAndSettle();
    final compare = tester.widget<CueButton>(find.byWidgetPredicate(
      (widget) => widget is CueButton && widget.label == '비교하기',
    ));
    expect(compare.onPressed, isNotNull);
  });
  testWidgets('failed take page waits for explicit retry', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final store = FailingPageStore();
    await tester.pumpWidget(ProviderScope(
      overrides: [
        recordsPageStoreProvider.overrideWithValue(store),
        memoRecordsProvider.overrideWith((ref) async => []),
        takeNoteRecordsProvider.overrideWith((ref) async => []),
      ],
      child: const MaterialApp(home: RecordsScreen()),
    ));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));
    await tester.tap(find.text('테이크'));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(store.calls, 1);
    expect(find.text('다시 시도'), findsOneWidget);
    await tester.tap(find.text('다시 시도'));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(store.calls, 2);
  });
}
