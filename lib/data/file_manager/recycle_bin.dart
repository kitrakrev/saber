import 'dart:convert';
import 'dart:io';

import 'package:collection/collection.dart';
import 'package:flutter/foundation.dart';
import 'package:logging/logging.dart';
import 'package:path_provider/path_provider.dart';
import 'package:saber/data/file_manager/file_manager.dart';
import 'package:saber/data/note_labels.dart';
import 'package:saber/pages/editor/editor.dart';

/// Keeps deleted notes for [keepFor], in case the user wants them back.
///
/// Each deleted note has its own folder in [directory] with a copy of its files
/// and an `info.json`. This is outside of the folder with the user's notes,
/// so other devices only see that the note was deleted.
abstract class RecycleBin {
  static final log = Logger('RecycleBin');

  static const keepFor = Duration(days: 30);

  static const _infoFile = 'info.json';
  static const _noteFile = 'note';

  /// Notifies listeners when a note is added or removed.
  static final changes = ValueNotifier(0);

  @visibleForTesting
  static Directory? overrideDirectory;
  static Future<Directory> get directory async =>
      overrideDirectory ??
      Directory(
        '${(await getApplicationDocumentsDirectory()).path}/SaberRecycleBin',
      );

  static var _lastId = 0;

  /// Moves a note to the recycle bin.
  /// The [path] should not include the extension.
  static Future<void> addNote(String path) async {
    final extension =
        FileManager.doesFileExist(path + Editor.extensionOldJson) &&
            !FileManager.doesFileExist(path + Editor.extension)
        ? Editor.extensionOldJson
        : Editor.extension;
    final note = FileManager.getFile(path + extension);
    if (!note.existsSync()) return;

    final now = DateTime.now().millisecondsSinceEpoch;
    // Multiple notes might be deleted at the same time
    _lastId = now > _lastId ? now : _lastId + 1;
    final entry = Directory('${(await directory).path}/$_lastId');
    await entry.create(recursive: true);

    try {
      await note.copy('${entry.path}/$_noteFile');
      for (int i = 0; true; i++) {
        final asset = File('${note.path}.$i');
        if (!asset.existsSync()) break;
        await asset.copy('${entry.path}/$_noteFile.$i');
      }
      final preview = File('${note.path}.p');
      if (preview.existsSync()) {
        await preview.copy('${entry.path}/$_noteFile.p');
      }
      await File('${entry.path}/$_infoFile').writeAsString(
        jsonEncode({
          'path': path,
          'extension': extension,
          'deleted': now,
          'favorite': NoteLabels.isFavorite(path),
          'tags': NoteLabels.tagsOf(path),
        }),
        flush: true,
      );
    } catch (_) {
      // Keep the original instead
      await entry.delete(recursive: true);
      rethrow;
    }

    await FileManager.deleteFile(path + extension);
    NoteLabels.onNoteDeleted(path);
    changes.value++;
  }

  /// Deletes a folder after moving all the notes inside it to the recycle bin.
  static Future<void> addDirectory(String directoryPath) async {
    final directory = Directory(FileManager.documentsDirectory + directoryPath);
    if (!directory.existsSync()) return;
    final notes = <String>{
      await for (final file in directory.list(recursive: true))
        if (file is File)
          for (final extension in const [
            Editor.extension,
            Editor.extensionOldJson,
          ])
            if (file.path.endsWith(extension))
              file.path
                  .substring(
                    FileManager.documentsDirectory.length,
                    file.path.length - extension.length,
                  )
                  .replaceAll(Platform.pathSeparator, '/'),
    };
    for (final note in notes) {
      await addNote(note);
    }
    await FileManager.deleteDirectory(directoryPath);
  }

  /// Returns the deleted notes, with the most recently deleted first.
  /// Any that have been there for too long are deleted forever.
  static Future<List<DeletedNote>> list() async {
    final root = await directory;
    if (!root.existsSync()) return [];

    final notes = <DeletedNote>[];
    await for (final entry in root.list()) {
      if (entry is! Directory) continue;
      final info = File('${entry.path}/$_infoFile');
      if (!info.existsSync()) continue; // still being added
      try {
        final note = DeletedNote._fromJson(
          entry,
          jsonDecode(await info.readAsString()) as Map<String, dynamic>,
        );
        if (DateTime.now().difference(note.deleted) >= keepFor) {
          log.info('Deleting ${note.path} forever');
          await entry.delete(recursive: true);
        } else {
          notes.add(note);
        }
      } catch (e, st) {
        log.warning('Failed to read ${entry.path}: $e', e, st);
      }
    }
    return notes.sortedBy((note) => note.deleted).reversed.toList();
  }

  /// Puts a note back where it was, and returns its path.
  /// If there's another note with the same name, a number is added.
  static Future<String> restore(DeletedNote note) async {
    final path = await FileManager.suffixFilePathToMakeItUnique(note.path);

    final files = <String>[
      for (int i = 0; note._file('.$i').existsSync(); i++) '.$i',
      if (note.preview.existsSync()) '.p',
      '', // the note itself is last so it's never without its images
    ];
    for (final suffix in files) {
      await FileManager.writeFile(
        '$path${note.extension}$suffix',
        await note._file(suffix).readAsBytes(),
        awaitWrite: true,
      );
    }
    if (note.favorite) NoteLabels.setFavorite([path], true);
    if (note.tags.isNotEmpty) {
      NoteLabels.changeTags([path], add: note.tags.toSet());
    }

    await deleteForever([note]);
    return path;
  }

  static Future<void> deleteForever(Iterable<DeletedNote> notes) async {
    for (final note in notes) {
      if (note._directory.existsSync()) {
        await note._directory.delete(recursive: true);
      }
    }
    changes.value++;
  }
}

class DeletedNote {
  new _fromJson(this._directory, Map<String, dynamic> json)
    : path = json['path'] as String,
      extension = json['extension'] as String,
      deleted = DateTime.fromMillisecondsSinceEpoch(json['deleted'] as int),
      favorite = json['favorite'] as bool,
      tags = (json['tags'] as List).cast<String>();

  final Directory _directory;

  /// Where the note was, without the extension.
  final String path;
  final String extension;
  final DateTime deleted;
  final bool favorite;
  final List<String> tags;

  String get name => path.substring(path.lastIndexOf('/') + 1);
  String get folder => path.substring(0, path.lastIndexOf('/') + 1);

  File _file(String suffix) =>
      File('${_directory.path}/${RecycleBin._noteFile}$suffix');
  File get preview => _file('.p');

  /// How many days until this is deleted forever, rounded up.
  int get daysLeft {
    final left = RecycleBin.keepFor - DateTime.now().difference(deleted);
    return (left.inMinutes / Duration.minutesPerDay).ceil().clamp(
      0,
      RecycleBin.keepFor.inDays,
    );
  }
}
