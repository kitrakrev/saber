import 'package:flutter_test/flutter_test.dart';
import 'package:golden_screenshot/golden_screenshot.dart';
import 'package:material_ui/material_ui.dart';
import 'package:saber/components/canvas/_asset_cache.dart';
import 'package:saber/components/canvas/canvas_gesture_detector.dart';
import 'package:saber/data/editor/page.dart';
import 'package:saber/data/editor/page_text.dart';
import 'package:saber/data/file_manager/file_manager.dart';
import 'package:saber/data/flavor_config.dart';
import 'package:saber/data/prefs.dart';
import 'package:saber/data/tools/pen.dart';
import 'package:saber/i18n/strings.g.dart';
import 'package:saber/pages/editor/editor.dart';

import 'utils/test_mock_channel_handlers.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setupMockPathProvider();
  setupMockPrinting();
  FlavorConfig.setup();

  /// Each character is 10 wide and 20 tall, with 30 between lines.
  PageText textOf(String text) {
    double x = 0, y = 0;
    final rects = <Rect>[];
    for (final char in text.split('')) {
      if (char == '\n') {
        rects.add(Rect.fromLTWH(x, y, 0, 20));
        x = 0;
        y += 30;
      } else {
        rects.add(Rect.fromLTWH(x, y, 10, 20));
        x += 10;
      }
    }
    return PageText(text: text, charRects: rects);
  }

  group('Selecting the text of a PDF', () {
    final pageText = textOf('Plato yawned.\nShe told him.');

    test('starts with a whole word', () {
      final index = pageText.charAt(const Offset(75, 10))!;
      final selection = PageTextSelection(
        page: EditorPage(),
        pageText: pageText,
        index: index,
      );
      expect(selection.text, 'yawned');
      expect(selection.rects, [const Rect.fromLTWH(60, 0, 60, 20)]);
    });

    test('ignores presses that are far from any text', () {
      expect(pageText.charAt(const Offset(500, 500)), isNull);
      expect(pageText.nearestChar(const Offset(500, 500)), isNotNull);
    });

    test('extends in both directions and across lines', () {
      final selection = PageTextSelection(
        page: EditorPage(),
        pageText: pageText,
        index: pageText.charAt(const Offset(75, 10))!,
      )..extendTo(const Offset(45, 40));
      expect(selection.text, 'yawned. She told');
      expect(selection.rects, [
        const Rect.fromLTWH(60, 0, 70, 20),
        const Rect.fromLTWH(0, 30, 80, 20),
      ]);

      selection.extendTo(const Offset(5, 10));
      expect(selection.text, 'Plato yawned');
    });

    test('highlights each line with a highlighter stroke', () {
      final page = EditorPage();
      final selection = PageTextSelection(
        page: page,
        pageText: pageText,
        index: 6,
      )..extendTo(const Offset(45, 40));
      final strokes = selection.toHighlight(color: Colors.yellow, pageIndex: 3);
      expect(strokes, hasLength(2));
      for (final (i, stroke) in strokes.indexed) {
        expect(stroke.toolId.id, 'Highlighter');
        expect(stroke.pageIndex, 3);
        final bounds = stroke.highQualityPath.getBounds();
        final rect = selection.rects[i];
        expect(bounds.left, closeTo(rect.left, 8));
        expect(bounds.right, closeTo(rect.right, 8));
        expect(bounds.top, closeTo(rect.top, 3));
        expect(bounds.bottom, closeTo(rect.bottom, 3));
      }
    });
  });

  test('Titles and bookmarks are saved', () {
    EditorPage reload(EditorPage page) => EditorPage.fromJson(
      page.toJson(OrderedAssetCache()),
      inlineAssets: null,
      readOnly: false,
      fileVersion: 19,
      sbnPath: '/test',
      assetCache: AssetCache(),
    );
    final page = reload(EditorPage(title: 'Chapter 1', bookmark: ''));
    expect(page.title, 'Chapter 1');
    expect(page.bookmark, '');
    final plainPage = reload(EditorPage());
    expect(plainPage.title, isNull);
    expect(plainPage.bookmark, isNull);
  });

  Future<EditorState> openEditor(WidgetTester tester) async {
    await tester.runAsync(FileManager.init);
    CanvasTransformCache.clear();
    stows.noteViewStates.value = {};
    stows.editorTwoPageView.value = false;
    stows.editorFingerDrawing.value = false;
    await tester.pumpWidget(
      TranslationProvider(
        child: ScreenshotApp(
          device: GoldenScreenshotDevices.androidTablet.device,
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

  testWidgets('An inserted page has an optional title', (tester) async {
    final state = await openEditor(tester);
    final firstPage = state.coreInfo.pages.first;
    expect(firstPage.title, isNull);
    state.insertPageAfter(0);
    final page = state.coreInfo.pages[1];
    expect(page.title, '');
    expect(page.isEmpty, isTrue);
    await tester.pumpAndSettle();

    // tapping a page without space for a title does nothing
    await tester.tapAt(
      firstPage.renderBox!.localToGlobal(const Offset(300, 50)),
    );
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsNothing);

    await tester.tap(find.byTooltip(t.editor.pages));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.widgetWithText(TextField, t.editor.bookmarks.goToPage),
      '2',
    );
    await tester.testTextInput.receiveAction(.go);
    await tester.pumpAndSettle();
    await tester.tapAt(page.renderBox!.localToGlobal(const Offset(300, 50)));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).last, 'Chapter 1');
    await tester.tap(find.text(t.editor.bookmarks.save));
    await tester.pumpAndSettle();
    expect(page.title, 'Chapter 1');
    expect(page.isEmpty, isFalse);

    state.undo();
    await tester.pumpAndSettle();
    expect(page.title, '');
  });

  testWidgets('Going to a page and a bookmark', (tester) async {
    final state = await openEditor(tester);
    for (int i = 0; i < 30; i++) state.insertPageAfter(0);
    await tester.pumpAndSettle();

    Future<void> openPages() async {
      await tester.tap(find.byTooltip(t.editor.pages));
      await tester.pumpAndSettle();
    }

    final pageNumber = find.widgetWithText(
      TextField,
      t.editor.bookmarks.goToPage,
    );

    await openPages();
    await tester.enterText(pageNumber, '99');
    await tester.testTextInput.receiveAction(.go);
    await tester.pumpAndSettle();
    expect(
      find.text(t.editor.bookmarks.invalidPage(totalPages: 31)),
      findsOneWidget,
    );
    await tester.enterText(pageNumber, '20');
    await tester.testTextInput.receiveAction(.go);
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsNothing);
    expect(state.currentPageIndex, 19);
    expect(find.text('20 / 31'), findsOneWidget);

    // The list starts at the current page
    await openPages();
    expect(
      find.descendant(
        of: find.byType(AlertDialog),
        matching: find.text('20 / 31'),
      ),
      findsOneWidget,
    );

    await tester.tap(find.text(t.editor.bookmarks.bookmarks));
    await tester.pumpAndSettle();
    await tester.tap(find.text(t.editor.menu.addBookmark));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).last, 'Good quote');
    await tester.tap(find.text(t.editor.bookmarks.save));
    await tester.pumpAndSettle();
    expect(state.coreInfo.pages[19].bookmark, 'Good quote');
    expect(state.history.isCurrentStateSaved, isFalse);

    await tester.enterText(pageNumber, '2');
    await tester.testTextInput.receiveAction(.go);
    await tester.pumpAndSettle();
    expect(state.currentPageIndex, 1);

    await openPages();
    await tester.tap(find.text(t.editor.bookmarks.bookmarks));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Good quote'));
    await tester.pumpAndSettle();
    expect(state.currentPageIndex, 19);

    // Wait for the HUD to fade out, and for the scroll position to be saved
    state.cancelAutosaveAndMarkSaved();
    await tester.pump(const Duration(seconds: 10));
  });
}
