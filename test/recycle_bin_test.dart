import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:saber/data/file_manager/file_manager.dart';
import 'package:saber/data/file_manager/recycle_bin.dart';
import 'package:saber/data/flavor_config.dart';
import 'package:saber/data/note_labels.dart';
import 'package:saber/data/prefs.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  FlavorConfig.setup();

  late Directory dir;

  Future<void> write(String path, String content) => FileManager.writeFile(
    path,
    utf8.encode(content),
    awaitWrite: true,
    alsoUpload: false,
  );
  String? read(String path) {
    final file = FileManager.getFile(path);
    return file.existsSync() ? file.readAsStringSync() : null;
  }

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('recycle_bin_test');
    await FileManager.init(
      documentsDirectory: '${dir.path}/notes',
      shouldWatchRootDirectory: false,
    );
    RecycleBin.overrideDirectory = Directory('${dir.path}/bin');
    stows.noteLabels.value = {};
    stows.noteViewStates.value = {};
  });
  tearDown(() => dir.deleteSync(recursive: true));

  group('RecycleBin', () {
    test('restores a note with its images and labels', () async {
      await write('/work/a.sbn2', 'note');
      await write('/work/a.sbn2.0', 'image 0');
      await write('/work/a.sbn2.1', 'image 1');
      await write('/work/a.sbn2.p', 'preview');
      NoteLabels.setFavorite(['/work/a'], true);
      NoteLabels.changeTags(['/work/a'], add: {'todo'});

      await RecycleBin.addNote('/work/a');
      for (final suffix in ['', '.0', '.1', '.p']) {
        expect(read('/work/a.sbn2$suffix'), isNull);
      }
      expect(NoteLabels.isFavorite('/work/a'), isFalse);

      final note = (await RecycleBin.list()).single;
      expect(note.name, 'a');
      expect(note.folder, '/work/');
      expect(note.daysLeft, 30);

      expect(await RecycleBin.restore(note), '/work/a');
      expect(read('/work/a.sbn2'), 'note');
      expect(read('/work/a.sbn2.0'), 'image 0');
      expect(read('/work/a.sbn2.1'), 'image 1');
      expect(read('/work/a.sbn2.p'), 'preview');
      expect(NoteLabels.isFavorite('/work/a'), isTrue);
      expect(NoteLabels.tagsOf('/work/a'), ['todo']);
      expect(await RecycleBin.list(), isEmpty);
    });

    test('does not replace a newer note with the same name', () async {
      await write('/a.sbn2', 'old');
      await RecycleBin.addNote('/a');
      await write('/a.sbn2', 'new');
      final note = (await RecycleBin.list()).single;
      expect(await RecycleBin.restore(note), '/a (2)');
      expect(read('/a.sbn2'), 'new');
      expect(read('/a (2).sbn2'), 'old');
    });

    test('keeps every note from a deleted folder', () async {
      await write('/f/a.sbn2', 'a');
      await write('/f/a.sbn2.0', 'image');
      await write('/f/g/b.sbn2', 'b');
      await write('/f/old.sbn', 'old');
      await write('/keep.sbn2', 'keep');
      await RecycleBin.addDirectory('/f');
      expect(FileManager.isDirectory('/f'), isFalse);
      expect(read('/keep.sbn2'), 'keep');

      final notes = await RecycleBin.list();
      expect(notes.map((note) => note.path).toSet(), {
        '/f/a',
        '/f/g/b',
        '/f/old',
      });
      for (final note in notes) await RecycleBin.restore(note);
      expect(read('/f/a.sbn2.0'), 'image');
      expect(read('/f/g/b.sbn2'), 'b');
      expect(read('/f/old.sbn'), 'old');
    });

    test('only deletes notes forever after 30 days', () async {
      for (final name in ['a', 'b']) {
        await write('/$name.sbn2', name);
        await RecycleBin.addNote('/$name');
      }
      final old = (await RecycleBin.list()).last;
      expect(old.path, '/a');
      final info = RecycleBin.overrideDirectory!
          .listSync(recursive: true)
          .whereType<File>()
          .firstWhere(
            (file) =>
                file.path.endsWith('info.json') &&
                file.readAsStringSync().contains('"/a"'),
          );
      Future<void> setAge(Duration age) async => info.writeAsString(
        jsonEncode({
          ...jsonDecode(info.readAsStringSync()) as Map,
          'deleted': DateTime.now().subtract(age).millisecondsSinceEpoch,
        }),
      );
      await setAge(const Duration(days: 29, hours: 12));
      expect((await RecycleBin.list()).last.daysLeft, 1);
      await setAge(const Duration(days: 30, minutes: 1));
      expect((await RecycleBin.list()).single.path, '/b');
    });
  });

  group('NoteLabels', () {
    test('finds notes by favorite and tags', () async {
      for (final name in ['a', 'b', 'c']) await write('/$name.sbn2', name);
      NoteLabels.setFavorite(['/a', '/b', '/missing'], true);
      NoteLabels.changeTags(['/b', '/c'], add: {'work', 'Maths'});
      NoteLabels.changeTags(['/c'], remove: {'Maths'});

      Set<String> find({bool favorite = false, Set<String> tags = const {}}) =>
          NoteLabels.find(favorite: favorite, tags: tags).toSet();
      expect(find(favorite: true), {'/a', '/b'});
      expect(find(tags: {'work'}), {'/b', '/c'});
      expect(find(tags: {'work', 'Maths'}), {'/b'});
      expect(NoteLabels.allTags, ['Maths', 'work']);
      expect(NoteLabels.normalizeTag(' #maths '), 'Maths');
      expect(NoteLabels.normalizeTag(' # '), isNull);
    });

    test('follow notes that are renamed or in a renamed folder', () async {
      await write('/f/a.sbn2', 'a');
      NoteLabels.setFavorite(['/f/a'], true);
      await FileManager.moveFile('/f/a.sbn2', '/f/b.sbn2');
      expect(NoteLabels.isFavorite('/f/a'), isFalse);
      expect(NoteLabels.isFavorite('/f/b'), isTrue);
      await FileManager.renameDirectory('/f', 'g');
      expect(NoteLabels.isFavorite('/f/b'), isFalse);
      expect(NoteLabels.isFavorite('/g/b'), isTrue);
    });
  });
}
