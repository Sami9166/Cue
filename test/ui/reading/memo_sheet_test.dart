import 'package:cue/app/theme.dart';
import 'package:cue/ui/reading/sheets.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('새 메모는 촬영 전 확인이 꺼져 있고 선택하면 저장된다', (tester) async {
    MemoSheetResult? result;
    await tester.pumpWidget(
      MaterialApp(
        theme: cueTheme(),
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () async {
                result = await showMemoSheet(context, quote: '안녕');
              },
              child: const Text('메모 열기'),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('메모 열기'));
    await tester.pumpAndSettle();
    expect(tester.widget<Checkbox>(find.byType(Checkbox)).value, isFalse);
    await tester.tap(find.text('저장'));
    await tester.pumpAndSettle();
    expect((result as MemoSaved).input.remind, isFalse);

    await tester.tap(find.text('메모 열기'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('촬영 전에 다시 보기'));
    await tester.pumpAndSettle();
    expect(tester.widget<Checkbox>(find.byType(Checkbox)).value, isTrue);
    await tester.tap(find.text('저장'));
    await tester.pumpAndSettle();
    expect((result as MemoSaved).input.remind, isTrue);
  });
}
