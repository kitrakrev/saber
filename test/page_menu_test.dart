import 'package:flutter/gestures.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:golden_screenshot/golden_screenshot.dart';
import 'package:saber/components/canvas/canvas_gesture_detector.dart';
import 'package:saber/data/editor/page.dart';
import 'package:saber/data/file_manager/file_manager.dart';
import 'package:saber/data/flavor_config.dart';
import 'package:saber/data/prefs.dart';
import 'package:saber/data/tools/_tool.dart';
import 'package:saber/data/tools/eraser.dart';
import 'package:saber/data/tools/pen.dart';
import 'package:saber/i18n/strings.g.dart';
import 'package:saber/pages/editor/editor.dart';

import 'utils/test_editor.dart';
import 'utils/test_mock_channel_handlers.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setupMockPathProvider();
  setupMockPrinting();
  FlavorConfig.setup();

  Future<EditorState> openEditor(WidgetTester tester) async {
    await tester.runAsync(FileManager.init);
    // Don't restore the scroll position from the previous test
    CanvasTransformCache.clear();
    stows.noteViewStates.value = {};
    stows.editorTwoPageView.value = false;
    stows.editorFingerDrawing.value = true;
    await tester.pumpWidget(
      TranslationProvider(
        child: ScreenshotApp(
          device: GoldenScreenshotDevices.androidPhone.device,
          home: Editor(),
        ),
      ),
    );
    final state = tester.state<EditorState>(find.byType(Editor));
    addTearDown(state.cancelAutosaveAndMarkSaved);
    state.currentTool = Pen.currentPen;
    for (int i = 0; i < 50 && state.coreInfo.readOnly; ++i) {
      await tester.runAsync(
        () => Future.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump();
    }
    expect(state.coreInfo.readOnly, isFalse, reason: 'The note should load');
    await tester.pump();
    return state;
  }

  Offset onPage(EditorPage page, [Offset? offset]) =>
      page.renderBox!.localToGlobal(
        page.visibleRect.topLeft + (offset ?? const Offset(300, 300)),
      );

  final menu = find.text(t.editor.menu.duplicatePage);

  testWidgets('Holding a finger still opens the menu without leaving a dot', (
    tester,
  ) async {
    final state = await openEditor(tester);
    state.drawTestStroke();
    state.undo();
    expect(state.history.canRedo, isTrue);
    await tester.pump();

    await tester.longPressAt(onPage(state.coreInfo.pages.first));
    await tester.pumpAndSettle();

    expect(menu, findsOneWidget);
    expect(find.text(t.editor.menu.goToTop), findsNothing);
    expect(Pen.currentStroke, isNull);
    expect(state.coreInfo.pages.first.strokes, isEmpty);
    expect(state.history.canUndo, isFalse);
    expect(state.history.canRedo, isTrue);

    await tester.tap(menu);
    await tester.pumpAndSettle();
    expect(menu, findsNothing);
    expect(state.history.canUndo, isTrue);
  });

  testWidgets('Holding the eraser on a stroke does not erase it', (
    tester,
  ) async {
    final state = await openEditor(tester);
    final page = state.coreInfo.pages.first;
    final point = onPage(page);
    await tester.timedDragFrom(
      point,
      const Offset(50, 0),
      const Duration(milliseconds: 100),
    );
    expect(page.strokes, hasLength(1));

    state.currentTool = Eraser();
    final gesture = await tester.startGesture(point);
    await tester.pump(const Duration(milliseconds: 100));
    expect(page.strokes, isEmpty, reason: 'The eraser should hit the stroke');
    await tester.pump(kLongPressTimeout);
    await gesture.up();
    await tester.pumpAndSettle();
    expect(menu, findsOneWidget);
    expect(page.strokes, hasLength(1));
  });

  testWidgets('Taps, slow handwriting and the stylus do not open the menu', (
    tester,
  ) async {
    final state = await openEditor(tester);
    final page = state.coreInfo.pages.first;

    await tester.tapAt(onPage(page));
    await tester.pump(const Duration(seconds: 1));
    expect(menu, findsNothing);
    expect(page.strokes, hasLength(1), reason: 'A tap should draw a dot');

    // small letters that never go far from where they started
    final gesture = await tester.startGesture(onPage(page));
    for (int i = 0; i < 10; ++i) {
      await gesture.moveBy(Offset(i.isEven ? 8 : -8, 0));
      await tester.pump(const Duration(milliseconds: 100));
    }
    await gesture.up();
    await tester.pump();
    expect(menu, findsNothing);
    expect(page.strokes, hasLength(2));

    final stylus = await tester.startGesture(
      onPage(page),
      kind: PointerDeviceKind.stylus,
    );
    await tester.pump(const Duration(seconds: 1));
    await stylus.up();
    // a palm that's resting on the screen after writing
    final palm = await tester.startGesture(onPage(page));
    await tester.pump(const Duration(milliseconds: 700));
    await palm.up();
    await tester.pump();
    expect(menu, findsNothing);
  });

  testWidgets('Text editing keeps its own long press', (tester) async {
    final state = await openEditor(tester);
    state.currentTool = Tool.textEditing;
    expect(state.onLongPress(onPage(state.coreInfo.pages.first)), isFalse);
  });

  testWidgets('Go to top of an infinite page', (tester) async {
    final state = await openEditor(tester);
    state.insertPageAfter(0, isInfinite: true);
    state.deletePage(0);
    await tester.pump();
    final page = state.coreInfo.pages.first;
    expect(page.isInfinite, isTrue);
    page.contentHeightNotifier.value = 9000;
    page.scrollBy(5000);
    await tester.pump();

    await tester.longPressAt(onPage(page));
    await tester.pumpAndSettle();
    await tester.tap(find.text(t.editor.menu.goToTop));
    await tester.pumpAndSettle();
    expect(page.scrollNotifier.value, 0);
    await tester.pump(const Duration(seconds: 2)); // saves the position
  });

  testWidgets('Undo restores a deleted page and later strokes', (tester) async {
    final state = await openEditor(tester);
    final pages = state.coreInfo.pages;
    state.drawTestStroke();
    state.duplicatePage(0);
    state.duplicatePage(1);
    await tester.pump();
    List<List<int>> indices() => [
      for (final page in pages) [for (final s in page.strokes) s.pageIndex],
    ];
    expect(indices(), [
      [0],
      [1],
      [2],
      <int>[],
    ]);
    final middle = pages[1];

    await tester.longPressAt(onPage(pages.first));
    await tester.pumpAndSettle();
    await tester.tap(find.text(t.editor.menu.deletePage));
    await tester.pumpAndSettle();
    expect(pages.first, middle);
    expect(indices(), [
      [0],
      [1],
      <int>[],
    ]);

    state.undo();
    expect(pages[1], middle);
    expect(indices(), [
      [0],
      [1],
      [2],
      <int>[],
    ]);

    // the restored page should still respond to touch
    await tester.pumpAndSettle();
    expect(state.onWhichPageIsFocalPoint(onPage(pages.first)), 0);
    await tester.timedDragFrom(
      onPage(pages.first),
      const Offset(50, 0),
      const Duration(milliseconds: 100),
    );
    expect(indices().first, [0, 0]);
    await tester.pump();
  });
}
