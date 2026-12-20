import 'package:cue/data/providers.dart';
import 'package:cue/data/trash.dart';
import 'package:cue/data/queries.dart';
import 'package:cue/domain/script.dart';
import 'package:cue/domain/take.dart';
import 'package:cue/ui/library/library_screen.dart';
import 'package:cue/ui/records/records_screen.dart';
import 'package:cue/ui/shoot/common.dart';
import 'package:cue/ui/common/trash_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

class _TrashFixture implements Trash {
  final entries = <TrashEntry>[
    (
      kind: TrashKind.script,
      id: '1',
      title: '연습 대본',
      expires: DateTime(2099, 12, 28, 9, 5),
    ),
    (
      kind: TrashKind.take,
      id: '2',
      title: '첫 테이크',
      expires: DateTime(2099, 12, 29),
    ),
  ];

  @override
  Future<List<TrashEntry>> list() async => List.of(entries);

  @override
  Future<bool> restore(TrashEntry entry) async => entries.remove(entry);

  @override
  Future<void> empty() async => entries.clear();

  final moved = <TrashTarget>{};

  @override
  Future<void> moveAll(Set<TrashTarget> targets) async => moved.addAll(targets);

  @override
  Future<void> move(TrashKind kind, String id) async =>
      throw UnsupportedError('Not used by this test');
}

void main() {
  for (final kind in [TrashKind.script, TrashKind.take]) {
    testWidgets('${kind.label} 선택 삭제는 확인한 항목만 옮긴다', (tester) async {
      final trash = _TrashFixture();
      final scripts = kind == TrashKind.script;
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            trashProvider.overrideWithValue(trash),
            scriptListProvider.overrideWith(
              (_) async => [
                for (var i = 1; i <= 3; i++)
                  ScriptSummary(
                    id: '$i',
                    title: '대본 $i',
                    sceneCount: 1,
                    memoCount: 0,
                    createdAt: DateTime(2026),
                  ),
              ],
            ),
            memoRecordsProvider.overrideWith((_) async => []),
            takeNoteRecordsProvider.overrideWith((_) async => []),
            videoExistsProvider.overrideWith((_, uri) async => uri != '1'),
            takeRecordsProvider.overrideWith(
              (_) async => [
                for (var i = 1; i <= 3; i++)
                  TakeRecord(
                    Take(
                      id: '$i',
                      takeNo: i,
                      fileName: '영상 $i',
                      mediaUri: '$i',
                      durationMs: 1000,
                      createdAt: DateTime(2026),
                    ),
                    null,
                    0,
                    0,
                  ),
              ],
            ),
          ],
          child: MaterialApp(
            home: scripts ? const LibraryScreen() : const RecordsScreen(),
          ),
        ),
      );
      Future<void> tap(Finder f) async {
        await tester.tap(f);
        await tester.pumpAndSettle();
      }

      await tester.pumpAndSettle();
      if (!scripts) await tap(find.text('테이크'));
      await tap(find.byTooltip('${kind.label} 삭제'));
      expect(find.text('비교하기'), findsNothing);
      await tester.tapAt(
        tester.getCenter(find.text(scripts ? '대본 1' : '영상 1')),
      );
      await tester.pumpAndSettle();
      await tap(find.byType(Checkbox).at(1));
      await tap(find.text('삭제'));
      expect(trash.moved, isEmpty);
      await tap(find.text('취소').last);
      expect(trash.moved, isEmpty);
      await tap(find.text('삭제'));
      await tap(find.text('옮기기'));
      expect(trash.moved, {(kind, '1'), (kind, '2')});
      expect(find.byType(Checkbox), findsNothing);
    });
  }

  testWidgets('휴지통에서 개별 복원하고, 확인 후 남은 항목을 비운다', (tester) async {
    final trash = _TrashFixture();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [trashProvider.overrideWithValue(trash)],
        child: const MaterialApp(home: TrashScreen()),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.textContaining('12월 28일 09:05까지'), findsOneWidget);
    await tester.tap(
      find.descendant(
        of: find.widgetWithText(ListTile, '연습 대본'),
        matching: find.text('복원'),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('연습 대본'), findsNothing);
    expect(find.text('첫 테이크'), findsOneWidget);

    await tester.tap(find.text('비우기'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('취소'));
    await tester.pumpAndSettle();
    expect(find.text('첫 테이크'), findsOneWidget);

    await tester.tap(find.text('비우기'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('영구 삭제'));
    await tester.pumpAndSettle();
    expect(find.text('휴지통이 비어 있어요.'), findsOneWidget);
    expect(find.text('비우기'), findsNothing);
  });
}
