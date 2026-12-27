import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:saber/components/canvas/canvas_gesture_detector.dart';
import 'package:saber/data/editor/note_view_state.dart';
import 'package:saber/data/editor/page.dart';
import 'package:saber/data/flavor_config.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  FlavorConfig.setup();

  // Each column is 1000 wide, so pages aren't scaled.
  const screenWidth = 2016.0;
  final pages = [
    EditorPage(size: const Size(1000, 100)),
    EditorPage(size: const Size(1000, 300)),
    EditorPage(size: const Size(1000, 200)),
    EditorPage(size: const Size(1000, 200)),
    EditorPage(size: const Size(1000, 500)),
  ];

  double topOf(int pageIndex) => CanvasGestureDetector.getTopOfPage(
    pageIndex: pageIndex,
    pages: pages,
    screenWidth: screenWidth,
    twoPages: true,
  );
  int pageAt(double scrollY) => CanvasGestureDetector.getPageIndex(
    scrollY: scrollY,
    pages: pages,
    screenWidth: screenWidth,
    twoPages: true,
  );

  test('Pages in a row share the same top', () {
    expect(
      [for (var i = 0; i <= 5; i++) topOf(i)],
      [
        0, 0, 316, 316, 532, //
        1048, // the bottom of the note, even though the last row isn't full
      ],
    );
  });

  test('Finds the left page of the row at a scroll position', () {
    expect(pageAt(-10), 0);
    expect(pageAt(200), 0);
    expect(pageAt(400), 2);
    expect(pageAt(600), 4);
    expect(pageAt(99999), 4);
  });

  test('Pages shrink to fit half of the screen', () {
    expect(
      CanvasGestureDetector.getFittedPageWidth(
        page: pages.first,
        screenWidth: 816,
        twoPages: true,
      ),
      400,
    );
  });

  test('The position in a note survives a round trip', () {
    final transform = Matrix4.translationValues(0, -400, 0);
    final state = NoteViewState.capture(
      transform: transform,
      pages: pages,
      screenWidth: screenWidth,
      twoPages: true,
    );
    expect(state.pageIndex, 2);
    final restored = state.toTransform(
      pages: pages,
      screenWidth: screenWidth,
      twoPages: true,
    );
    expect(restored.getTranslation().y, closeTo(-400, 1e-6));
  });

  testWidgets('Pages are laid out in pairs', (tester) async {
    tester.view
      ..physicalSize = const Size(2016, 1200)
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      MaterialApp(
        home: Material(
          child: CanvasGestureDetector(
            filePath: '',
            isDrawGesture: (_) => false,
            onDrawStart: (_) {},
            onDrawUpdate: (_) {},
            onDrawEnd: (_) {},
            updatePointerData: (_, _) {},
            onHovering: () {},
            onHoveringEnd: () {},
            onStylusButtonChanged: (_) {},
            undo: () {},
            redo: () {},
            pages: pages,
            initialPageIndex: null,
            twoPages: true,
            isTextEditing: () => false,
            pageBuilder: (_, i) =>
                SizedBox.fromSize(key: ValueKey(i), size: pages[i].size),
            placeholderPageBuilder: (_, i) =>
                SizedBox.fromSize(key: ValueKey(i), size: pages[i].size),
          ),
        ),
      ),
    );

    Offset at(int i) => tester.getTopLeft(find.byKey(ValueKey(i)));
    expect(at(0), const Offset(0, 32));
    expect(at(1), const Offset(1016, 32));
    expect(at(2), const Offset(0, 32 + 316));
    expect(at(3), const Offset(1016, 32 + 316));
    expect(at(4), const Offset(0, 32 + 532));
    expect(tester.takeException(), isNull);
  });
}
