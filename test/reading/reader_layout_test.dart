import 'package:cue/domain/annotation.dart';
import 'package:cue/domain/script.dart';
import 'package:cue/ui/reading/ink_canvas.dart';
import 'package:cue/ui/reading/reading_controller.dart';
import 'package:cue/ui/reading/reading_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

class _Reader extends ReadingController {
  _Reader(this.initial) : super(initial.script.id);
  final ReadingState initial;

  @override
  Future<ReadingState> build() async => initial;

  @override
  Future<void> goToScene(int index) async {
    await Future<void>.value();
    state = AsyncData(state.requireValue.copyWith(sceneIndex: index));
  }

  void removeInk() {
    state = AsyncData(state.requireValue.copyWith(inks: const []));
  }
}

void main() {
  testWidgets(
    'text marks reflow; ink and its fixed page scale together with text size',
    (tester) async {
      tester.view.reset();
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(390, 844);
      addTearDown(tester.view.reset);
      const text = '지아: 정말 여기까지 혼자 걸어왔다는 말이야?';
      final initial = ReadingState(
        script: Script(
          id: 'script',
          title: '연습',
          sourceName: '연습.txt',
          sourceFormat: 'txt',
          createdAt: DateTime(2026),
          paragraphs: const [
            Paragraph(id: 'p1', seq: 0, text: text),
            Paragraph(id: 'p2', seq: 1, text: text),
          ],
          scenes: const [
            Scene(id: 's1', seq: 0, name: '입구', startParagraphId: 'p1'),
            Scene(id: 's2', seq: 1, name: '복도', startParagraphId: 'p2'),
          ],
        ),
        sceneIndex: 0,
        highlights: [
          for (final underline in [false, true])
            Highlight(
              id: '$underline',
              scriptId: 'script',
              paragraphId: 'p1',
              start: 4,
              end: 6,
              underline: underline,
              createdAt: DateTime(2026),
            ),
        ],
        inks: [
          InkStroke(
            id: 'ink',
            scriptId: 'script',
            paragraphId: 'p2',
            points: const [InkPoint(.1, .2), InkPoint(.3, .2)],
            colorValue: 0xff20221f,
            width: 2.1,
            canvasWidth: 346,
            fontSize: 18,
            lineSpacing: 1.9,
            createdAt: DateTime(2026),
          ),
        ],
      );
      final reader = _Reader(initial);
      final container = ProviderContainer(
        overrides: [readingProvider('script').overrideWith(() => reader)],
      );
      addTearDown(container.dispose);
      var scale = 1.0;
      Future<void> showReader() async {
        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: container,
            child: MaterialApp(
              builder: (context, child) => MediaQuery(
                data: MediaQuery.of(context)
                    .copyWith(textScaler: TextScaler.linear(scale)),
                child: child!,
              ),
              home: const ReadingScreen(scriptId: 'script', sceneIndex: 0),
            ),
          ),
        );
        await tester.pumpAndSettle();
      }

      InkCanvas canvas() => tester.widget<InkCanvas>(find.byType(InkCanvas));
      TextScaler textScaler() =>
          MediaQuery.textScalerOf(tester.element(find.byType(InkCanvas)));
      Rect bounds(Finder finder) {
        final box = tester.renderObject<RenderBox>(finder);
        return Rect.fromPoints(
          box.localToGlobal(Offset.zero),
          box.localToGlobal(box.size.bottomRight(Offset.zero)),
        );
      }

      Rect textBounds() => bounds(find.byType(SelectableText));
      void expectTextMark() {
        final rich = tester.widget<SelectableText>(find.byType(SelectableText));
        final marked = rich.textSpan!.children!
            .whereType<TextSpan>()
            .singleWhere((span) => span.style?.backgroundColor != null);
        expect(marked.text, '정말');
        expect(marked.style!.decoration, TextDecoration.underline);
      }

      await showReader();
      expect(find.byType(InteractiveViewer), findsNothing);
      expectTextMark();
      final original = textBounds();
      scale = 1.5;
      tester.view.physicalSize = const Size(330, 844);
      await showReader();
      expect(textScaler().scale(10), 15);
      expect(textBounds().height, greaterThan(original.height));
      expectTextMark();

      // Choosing a pen without writing must not permanently lock the text.
      await tester.tap(find.byTooltip('필기 도구'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('손필기'));
      await tester.pumpAndSettle();
      expect(find.byType(InteractiveViewer), findsOneWidget);
      expect(canvas().fontSize, 16.5);
      await tester.tap(find.byTooltip('밑줄'));
      await tester.pumpAndSettle();
      expect(find.byType(InteractiveViewer), findsNothing);
      expectTextMark();

      await reader.goToScene(1);
      await tester.pumpAndSettle();
      expect(canvas().canvasWidth, 346);
      expect(canvas().fontSize, 18);
      expect(canvas().lineSpacing, 1.9);
      expect(textScaler().scale(10), 10);
      final fixedBounds = textBounds();
      final fixedInkBounds = bounds(find.byType(InkCanvas));
      scale = 2;
      await showReader();
      expect(textScaler().scale(10), 10);
      const ratio = 2 / 1.5;
      expect(textBounds().width, closeTo(fixedBounds.width * ratio, .01));
      expect(textBounds().height, closeTo(fixedBounds.height * ratio, .01));
      final enlargedInkBounds = bounds(find.byType(InkCanvas));
      expect(
        enlargedInkBounds.width,
        closeTo(fixedInkBounds.width * ratio, .01),
      );
      expect(
        enlargedInkBounds.height,
        closeTo(fixedInkBounds.height * ratio, .01),
      );
      expect(canvas().strokes.single.points.first.x, .1);
      await tester.dragFrom(
        enlargedInkBounds.bottomLeft + const Offset(200, -10),
        const Offset(-140, 0),
      );
      await tester.pumpAndSettle();
      expect(
        bounds(find.byType(InkCanvas)).left,
        lessThan(enlargedInkBounds.left),
      );

      // Shrinking and reopening must use the same saved page, without
      // compounding the system scale into the stored font size.
      scale = 1;
      await showReader();
      expect(textBounds().width, closeTo(fixedBounds.width / 1.5, .01));
      expect(canvas().fontSize, 18);
      await tester.pumpWidget(const SizedBox.shrink());
      await showReader();
      await reader.goToScene(1);
      await tester.pumpAndSettle();
      expect(textBounds().width, closeTo(fixedBounds.width / 1.5, .01));
      expect(canvas().strokes.single.points.first.x, .1);

      // Removing the last stroke releases the fixed layout too.
      reader.removeInk();
      await tester.pumpAndSettle();
      expect(find.byType(InteractiveViewer), findsNothing);
      expect(textScaler().scale(10), 10);
      expect(tester.takeException(), isNull);
    },
  );
}
