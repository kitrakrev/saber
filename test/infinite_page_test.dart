import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:saber/components/canvas/interactive_canvas.dart';
import 'package:saber/data/editor/note_view_state.dart';
import 'package:saber/data/editor/page.dart';
import 'package:saber/data/extensions/matrix4_extensions.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('Infinite page', () {
    test('has a blank frame below the content', () {
      final page = EditorPage(isInfinite: true);
      expect(page.contentHeight, page.size.height);
      expect(page.maxScroll, 0);
    });

    test('scrolls within its bounds and returns the leftover', () {
      final page = EditorPage(isInfinite: true);
      page.contentHeightNotifier.value = page.size.height + 500;
      expect(page.scrollBy(200), 0);
      expect(page.visibleRect.top, 200);
      expect(page.scrollBy(400), 100);
      expect(page.scrollNotifier.value, 500);
      expect(page.scrollBy(-600), -100);
      expect(page.scrollNotifier.value, 0);
    });

    test('normal pages never scroll', () {
      final page = EditorPage();
      expect(page.scrollBy(50), 50);
      expect(page.visibleRect, Offset.zero & page.size);
    });
  });

  group('NoteViewState', () {
    final pages = [
      EditorPage(),
      EditorPage(isInfinite: true)..contentHeightNotifier.value = 9000,
      EditorPage(),
    ];

    test('survives a round trip', () {
      pages[1].scrollNotifier.value = 1234;
      final transform = Matrix4.translationValues(-120, -2500, 0)
        ..scaleByDouble(1.5, 1.5, 1.5, 1);
      final state = NoteViewState.fromJson(
        NoteViewState.capture(
          transform: transform,
          pages: pages,
          screenWidth: 800,
          twoPages: false,
        ).toJson(),
      );
      final restored = state.toTransform(
        pages: pages,
        screenWidth: 800,
        twoPages: false,
      );
      expect(restored.approxScale, closeTo(1.5, 1e-6));
      expect(restored.getTranslation().x, closeTo(-120, 1e-6));
      expect(restored.getTranslation().y, closeTo(-2500, 1e-6));

      pages[1].scrollNotifier.value = 0;
      state.restorePageScrolls(pages);
      expect(pages[1].scrollNotifier.value, 1234);
    });
  });

  testWidgets('A pan that starts on an inner scrollable stays inside it', (
    tester,
  ) async {
    final controller = TransformationController();
    addTearDown(controller.dispose);
    double inner = 0;
    var atEnd = false;
    await tester.pumpWidget(
      MaterialApp(
        home: InteractiveCanvasViewer.builder(
          transformationController: controller,
          onInnerPanStart: (_) => true,
          onInnerPanUpdate: (dy) {
            if (atEnd) return dy;
            inner += dy;
            return 0;
          },
          builder: (_, _) => const SizedBox(width: 800, height: 5000),
        ),
      ),
    );

    await tester.drag(
      find.byType(InteractiveCanvasViewer),
      const Offset(0, -200),
    );
    await tester.pumpAndSettle();
    expect(inner, lessThan(-100));
    expect(controller.value.getTranslation().y, 0);

    // once it can't scroll any further, a new pan scrolls the whole note
    atEnd = true;
    await tester.drag(
      find.byType(InteractiveCanvasViewer),
      const Offset(0, -200),
    );
    await tester.pumpAndSettle();
    expect(controller.value.getTranslation().y, lessThan(-100));
  });
}
