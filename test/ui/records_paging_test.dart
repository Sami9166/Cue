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
  Future<Map<(String?, String?), int>> comparisonGroups() async => {(null, null): 35};

  @override
  Future<List<TakeListEntry>> takes({int limit = 30, DateTime? beforeCreatedAt, String? beforeId, bool byScript = false, String? beforeSource, String? beforeScriptId}) async {
    calls++;
    final start = beforeId == null ? 0 : int.parse(beforeId) + 1;
    return [
      for (var i = start; i < (start + limit).clamp(0, 35); i++)
        TakeListEntry(Take(id: '$i', takeNo: i, fileName: '영상 $i', mediaUri: 'content://$i', durationMs: 1000, createdAt: DateTime(2026, 1, 1).subtract(Duration(seconds: i))), null, -1, 0),
    ];
  }
}

void main() {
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
    await tester.tap(find.text('비교하기').first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('영상 0'));
    await tester.pumpAndSettle();
    expect(find.textContaining('선택'), findsWidgets);
    expect(tester.widgetList<Checkbox>(find.byType(Checkbox)).any((box) => box.value == true), isTrue);
    await tester.dragUntilVisible(find.text('영상 34'), find.byType(ListView), const Offset(0, -450));
    await tester.pumpAndSettle();
    expect(store.calls, greaterThanOrEqualTo(2));
    expect(find.textContaining('선택'), findsWidgets);
    await tester.tap(find.text('영상 34'));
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
