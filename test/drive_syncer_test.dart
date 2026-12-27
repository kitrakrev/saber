import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:saber/data/drive/drive_store.dart';
import 'package:saber/data/drive/drive_syncer.dart';
import 'package:saber/data/file_manager/file_manager.dart';
import 'package:saber/data/file_manager/recycle_bin.dart';
import 'package:saber/data/flavor_config.dart';
import 'package:saber/data/note_labels.dart';
import 'package:saber/data/prefs.dart';

class _FakeStore implements DriveStore {
  final files = <String, (DriveFile, Uint8List)>{};
  var _nextId = 0;

  void put(String path, String content) {
    final bytes = utf8.encode(content);
    files[path] = (
      DriveFile(
        id: '${_nextId++}',
        path: path,
        md5: md5.convert(bytes).toString(),
      ),
      bytes,
    );
  }

  String? read(String path) =>
      files[path] == null ? null : utf8.decode(files[path]!.$2);

  @override
  Future<List<DriveFile>> list() async => [for (final f in files.values) f.$1];
  @override
  Future<Uint8List> download(DriveFile file) async => files[file.path]!.$2;
  @override
  Future<DriveFile> upload(
    String path,
    Uint8List bytes, {
    required DriveFile? existing,
  }) async {
    put(path, utf8.decode(bytes));
    return files[path]!.$1;
  }

  @override
  Future<void> trash(DriveFile file) async => files.remove(file.path);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  FlavorConfig.setup();

  late Directory dir;
  late _FakeStore store;
  late DriveSyncer syncer;
  var clock = DateTime(2026);

  Future<void> write(String path, String content) => FileManager.writeFile(
    path,
    utf8.encode(content),
    awaitWrite: true,
    alsoUpload: false,
    lastModified: clock = clock.add(const Duration(minutes: 1)),
  );
  String? read(String path) {
    final file = FileManager.getFile(path);
    return file.existsSync() ? file.readAsStringSync() : null;
  }

  Future<void> sync() async {
    await syncer.sync();
    expect(syncer.lastError.value, isNull);
  }

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('drive_syncer_test');
    await FileManager.init(
      documentsDirectory: dir.path,
      shouldWatchRootDirectory: false,
    );
    stows.driveSyncEnabled.value = true;
    stows.driveSyncIndex.value = {};
    stows.noteViewStates.value = {};
    stows.noteLabels.value = {};
    RecycleBin.overrideDirectory = Directory('${dir.path}_bin');
    store = _FakeStore();
    syncer = DriveSyncer(store);
    // an unrelated note so neither side is ever empty
    await write('/other.sbn2', 'other');
    await sync();
  });
  tearDown(() {
    DriveSyncer.openNotes.clear();
    dir.deleteSync(recursive: true);
    final bin = RecycleBin.overrideDirectory!;
    if (bin.existsSync()) bin.deleteSync(recursive: true);
  });

  test('uploads a note with its assets', () async {
    await write('/a.sbn2', 'v1');
    await write('/a.sbn2.0', 'image');
    await sync();
    expect(store.read('/a.sbn2'), 'v1');
    expect(store.read('/a.sbn2.0'), 'image');
  });

  test('syncs automatically after a note is saved', () async {
    await syncer.start();
    await Future.delayed(const Duration(seconds: 2)); // the sync at startup
    await write('/a.sbn2', 'v1');
    await Future.delayed(const Duration(seconds: 11));
    expect(store.read('/a.sbn2'), 'v1');
  });

  test('downloads new and changed notes', () async {
    store.put('/folder/b.sbn2', 'v1');
    await sync();
    expect(read('/folder/b.sbn2'), 'v1');
    store.put('/folder/b.sbn2', 'v2');
    await sync();
    expect(read('/folder/b.sbn2'), 'v2');
  });

  test('syncs deletions both ways', () async {
    await write('/a.sbn2', 'a');
    await write('/b.sbn2', 'b');
    await sync();
    await FileManager.deleteFile('/a.sbn2', alsoUpload: false);
    store.files.remove('/b.sbn2');
    await sync();
    expect(store.read('/a.sbn2'), isNull);
    expect(read('/b.sbn2'), isNull);
  });

  test('an edit wins over a deletion', () async {
    await write('/a.sbn2', 'a');
    await write('/b.sbn2', 'b');
    await sync();
    await FileManager.deleteFile('/a.sbn2', alsoUpload: false);
    store.put('/a.sbn2', 'a edited');
    store.files.remove('/b.sbn2');
    await write('/b.sbn2', 'b edited');
    await sync();
    expect(read('/a.sbn2'), 'a edited');
    expect(store.read('/b.sbn2'), 'b edited');
  });

  test('keeps both versions of a conflict', () async {
    await write('/a.sbn2', 'v1');
    await sync();
    await write('/a.sbn2', 'mine');
    store.put('/a.sbn2', 'theirs');
    await sync();
    expect(read('/a.sbn2'), 'theirs');
    await sync();
    final copy = store.files.keys.singleWhere((p) => p.contains('conflict'));
    expect(store.read(copy), 'mine');
    expect(read(copy), 'mine');
  });

  test('never deletes everything when one side is empty', () async {
    await write('/a.sbn2', 'a');
    await sync();
    store.files.clear();
    await sync();
    expect(read('/a.sbn2'), 'a');
    expect(store.read('/a.sbn2'), 'a');
  });

  test("doesn't replace a note that's open", () async {
    await write('/a.sbn2', 'v1');
    await sync();
    DriveSyncer.openNotes.add(() => '/a.sbn2');
    store.put('/a.sbn2', 'v2');
    await sync();
    expect(read('/a.sbn2'), 'v1');
    DriveSyncer.openNotes.clear();
    await sync();
    expect(read('/a.sbn2'), 'v2');
  });

  test('keeps the latest view state of each note', () async {
    stows.noteViewStates.value = {
      '/a': {'t': 2},
      '/b': {'t': 1},
    };
    store.put('/.note_view_states.json', '{"/a":{"t":1},"/b":{"t":5}}');
    await sync();
    const expected = {
      '/a': {'t': 2},
      '/b': {'t': 5},
    };
    expect(stows.noteViewStates.value, expected);
    expect(jsonDecode(store.read('/.note_view_states.json')!), expected);
  });

  test('syncs labels, including removed ones', () async {
    NoteLabels.setFavorite(['/other'], true);
    await sync();
    expect(store.read('/.note_labels.json'), contains('"f":true'));

    // removed on another device
    final later = DateTime.now().millisecondsSinceEpoch + 1000;
    store.put('/.note_labels.json', '{"/other":{"t":$later}}');
    await sync();
    expect(NoteLabels.isFavorite('/other'), isFalse);
  });

  test('the recycle bin stays on this device, and restoring uploads', () async {
    await write('/a.sbn2', 'v1');
    await write('/a.sbn2.0', 'image');
    await sync();
    await RecycleBin.addNote('/a');
    await sync();
    expect(store.files.keys.where((path) => path.contains('/a')), isEmpty);
    expect(read('/a.sbn2'), isNull);

    await RecycleBin.restore((await RecycleBin.list()).single);
    await sync();
    expect(store.read('/a.sbn2'), 'v1');
    expect(store.read('/a.sbn2.0'), 'image');
    expect(read('/a.sbn2'), 'v1');
  });
}
