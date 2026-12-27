import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:saber/components/home/preview_card.dart';
import 'package:saber/data/file_manager/file_manager.dart';
import 'package:saber/data/file_manager/recycle_bin.dart';
import 'package:saber/data/flavor_config.dart';
import 'package:saber/data/note_labels.dart';
import 'package:saber/data/prefs.dart';
import 'package:saber/i18n/strings.g.dart';
import 'package:saber/pages/home/recent_notes.dart';

import 'utils/test_mock_channel_handlers.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setupMockPathProvider();
  FlavorConfig.setup();

  testWidgets('Favorite, tag, filter, delete and restore from home', (
    tester,
  ) async {
    tester.view
      ..physicalSize = const Size(1200, 1000)
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    final dir = Directory.systemTemp.createTempSync('home_labels_test');
    addTearDown(() => dir.deleteSync(recursive: true));
    RecycleBin.overrideDirectory = Directory('${dir.path}/bin');
    stows.noteLabels.value = {};
    stows.recentFiles.value = [];
    await tester.runAsync(() async {
      await FileManager.init(
        documentsDirectory: '${dir.path}/notes',
        shouldWatchRootDirectory: false,
      );
      for (final name in ['alpha', 'beta']) {
        await FileManager.writeFile(
          '/$name.sbn2',
          utf8.encode(name),
          awaitWrite: true,
          alsoUpload: false,
        );
      }
    });

    /// Lets real file operations finish
    Future<void> settle() async {
      for (int i = 0; i < 40; ++i) {
        await tester.runAsync(
          () => Future.delayed(const Duration(milliseconds: 10)),
        );
        await tester.pumpAndSettle();
      }
    }

    await tester.pumpWidget(
      TranslationProvider(
        child: MaterialApp.router(
          routerConfig: GoRouter(
            initialLocation: '/home/recent',
            routes: [
              GoRoute(
                path: '/home/recent',
                builder: (context, state) => const RecentPage(),
              ),
            ],
          ),
        ),
      ),
    );
    await settle();

    Finder card(String name) => find.byKey(ValueKey('PreviewCard/$name'));
    expect(find.byType(PreviewCard), findsNWidgets(2));
    expect(find.byType(FilterChip), findsNothing);

    // favorite
    await tester.longPress(card('alpha'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip(t.home.labels.addFavorite));
    await settle();
    expect(NoteLabels.isFavorite('/alpha'), isTrue);
    expect(find.byTooltip(t.home.labels.addFavorite), findsNothing);

    // tag
    await tester.longPress(card('beta'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip(t.home.labels.tags));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), '#maths');
    await tester.tap(find.text(t.home.labels.save));
    await settle();
    expect(NoteLabels.tagsOf('/beta'), ['maths']);

    // filter
    final favorites = find.widgetWithText(FilterChip, t.home.labels.favorites);
    final maths = find.widgetWithText(FilterChip, '#maths');
    await tester.tap(favorites);
    await tester.pumpAndSettle();
    expect(card('alpha'), findsOneWidget);
    expect(card('beta'), findsNothing);
    await tester.tap(maths);
    await tester.pumpAndSettle();
    expect(find.text(t.home.labels.noMatches), findsOneWidget);
    await tester.tap(favorites);
    await tester.pumpAndSettle();
    expect(card('beta'), findsOneWidget);
    await tester.tap(maths);
    await tester.pumpAndSettle();
    expect(find.byType(PreviewCard), findsNWidgets(2));

    // delete
    await tester.longPress(card('alpha'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip(t.home.deleteNote));
    await tester.pumpAndSettle();
    await tester.tap(find.text(t.home.deleteNoteDialog.delete));
    await settle();
    expect(card('alpha'), findsNothing);

    // restore
    await tester.tap(find.byTooltip(t.home.recycleBin.recycleBin));
    await settle();
    expect(find.text('alpha'), findsOneWidget);
    await tester.tap(find.byTooltip(t.home.recycleBin.restore));
    await settle();
    expect(find.text(t.home.recycleBin.noNotes), findsOneWidget);
    await tester.pageBack();
    await settle();
    expect(card('alpha'), findsOneWidget);
    expect(NoteLabels.isFavorite('/alpha'), isTrue);
  });
}
