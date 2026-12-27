import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:collection/collection.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:logging/logging.dart';
import 'package:material_ui/material_ui.dart';
import 'package:saber/data/drive/drive_store.dart';
import 'package:saber/data/file_manager/file_manager.dart';
import 'package:saber/data/prefs.dart';
import 'package:saber/pages/editor/editor.dart';

/// Syncs notes with Google Drive.
///
/// A note is made up of multiple files (the note itself, its images, and its
/// preview) which are always synced together.
///
/// [Stows.driveSyncIndex] records what each file looked like when it was last
/// synced, so we can tell which side has changed since then.
/// If both have, both versions of the note are kept.
class DriveSyncer {
  new(this._store);

  static final instance = DriveSyncer(GoogleDriveStore());
  static final log = Logger('DriveSyncer');

  final DriveStore _store;

  final isSyncing = ValueNotifier(false);
  final lastError = ValueNotifier<String?>(null);

  /// Returns the paths of the notes being edited.
  /// These won't be replaced until they're closed.
  static final openNotes = <String Function()>{};

  static const _viewStatesPath = '/.note_view_states.json';
  static const _labelsPath = '/.note_labels.json';
  static final _noteFileRegex = RegExp(r'^(.+\.sbn2?)(\.(\d+|p))?$');

  Timer? _timer;
  var _syncAgain = false;

  /// Starts syncing automatically.
  /// This doesn't depend on whether the user is logged in to Nextcloud.
  Future<void> start() async {
    await Future.wait([
      stows.driveSyncEnabled.waitUntilRead(),
      stows.driveSyncIndex.waitUntilRead(),
      stows.noteViewStates.waitUntilRead(),
      stows.noteLabels.waitUntilRead(),
    ]);
    FileManager.fileWriteStream.stream.listen((_) {
      if (!isSyncing.value) scheduleSync();
    });
    stows.noteLabels.addListener(() {
      if (!isSyncing.value) scheduleSync();
    });
    AppLifecycleListener(onResume: scheduleSync);
    scheduleSync(delay: const Duration(seconds: 1));
  }

  void scheduleSync({Duration delay = const Duration(seconds: 10)}) {
    if (!stows.driveSyncEnabled.value) return;
    _timer?.cancel();
    _timer = Timer(delay, sync);
  }

  Future<void> sync() async {
    if (!stows.driveSyncEnabled.value) return;
    if (isSyncing.value) {
      _syncAgain = true;
      return;
    }
    _timer?.cancel();
    isSyncing.value = true;
    try {
      await _syncNow();
      lastError.value = null;
    } catch (e, st) {
      log.warning('Drive sync failed: $e', e, st);
      lastError.value = '$e';
    } finally {
      isSyncing.value = false;
    }
    if (_syncAgain) {
      _syncAgain = false;
      scheduleSync();
    }
  }

  Map<String, dynamic> get _index => stows.driveSyncIndex.value;

  void _setIndex(String path, {required int modified, required String md5}) =>
      stows.driveSyncIndex.value = {
        ..._index,
        path: {'m': modified, 'h': md5},
      };
  void _removeFromIndex(String path) =>
      stows.driveSyncIndex.value = {..._index}..remove(path);

  Future<void> _syncNow() async {
    final remote = <String, DriveFile>{};
    for (final file in await _store.list()) {
      remote.putIfAbsent(file.path, () => file);
    }
    final viewStates = remote.remove(_viewStatesPath);
    final labels = remote.remove(_labelsPath);
    final local = await _listLocalFiles();

    // If one side has suddenly become empty (e.g. the data folder was changed
    // or the Drive folder was deleted), don't treat that as
    // the user deleting every note.
    if (_index.isNotEmpty && (local.isEmpty || remote.isEmpty)) {
      stows.driveSyncIndex.value = {};
    }

    final notes = <String>{
      for (final path in [...local.keys, ...remote.keys, ..._index.keys])
        ?_noteFileRegex.firstMatch(path)?.group(1),
    };
    Object? firstError;
    for (final note in notes) {
      try {
        await _syncNote(note, local, remote);
      } on FileSystemException catch (e, st) {
        // don't let one bad file stop the rest from syncing
        log.warning('Failed to sync $note: $e', e, st);
        firstError ??= e;
      }
    }
    await _syncJson(_viewStatesPath, viewStates, stows.noteViewStates);
    await _syncJson(_labelsPath, labels, stows.noteLabels);
    if (firstError != null) throw firstError;
  }

  /// Returns the last modified time of each file.
  static Future<Map<String, int>> _listLocalFiles() async {
    final root = FileManager.getRootDirectory();
    if (!root.existsSync()) return {};
    final files = <String, int>{};
    await for (final file in root.list(recursive: true)) {
      if (file is! File) continue;
      final path = file.path
          .substring(FileManager.documentsDirectory.length)
          .replaceAll(Platform.pathSeparator, '/');
      if (!_noteFileRegex.hasMatch(path)) continue;
      files[path] = _modified(path);
    }
    return files;
  }

  static int _modified(String path) =>
      FileManager.getFile(path).lastModifiedSync().millisecondsSinceEpoch;

  static bool _isPreview(String path) => path.endsWith('.p');

  /// Sorts the main file last, so a half-synced note
  /// is never mistaken for a complete one.
  static List<String> _mainFileLast(Iterable<String> paths, String note) => [
    ...paths.where((path) => path != note),
    if (paths.contains(note)) note,
  ];

  Future<void> _syncNote(
    String note,
    Map<String, int> allLocal,
    Map<String, DriveFile> allRemote,
  ) async {
    Map<String, T> filesOf<T>(Map<String, T> files) => {
      for (final entry in files.entries)
        if (_noteFileRegex.firstMatch(entry.key)?.group(1) == note)
          entry.key: entry.value,
    };
    final local = filesOf(allLocal);
    final remote = filesOf(allRemote);
    final base = filesOf(_index);

    // Previews are generated from the note, so changes to them don't matter
    Map<String, Object?> state<T>(
      Map<String, T> files,
      Object? Function(T file) of,
    ) => {
      for (final entry in files.entries)
        if (!_isPreview(entry.key)) entry.key: of(entry.value),
    };
    const equality = MapEquality<String, Object?>();
    final localChanged = !equality.equals(
      state(local, (modified) => modified),
      state(base, (entry) => entry['m']),
    );
    final remoteChanged = !equality.equals(
      state(remote, (file) => file.md5),
      state(base, (entry) => entry['h']),
    );
    if (!localChanged && !remoteChanged) return;

    final localExists = local.containsKey(note);
    final remoteExists = remote.containsKey(note);

    if (remoteChanged && openNotes.any((path) => path() == note)) {
      log.info('$note is open, so it will be synced later');
      return;
    }

    if (localChanged && remoteChanged && localExists && remoteExists) {
      if (await _isIdentical(local, remote)) {
        for (final MapEntry(key: path, value: modified) in local.entries) {
          final md5 = remote[path]?.md5;
          if (md5 != null) _setIndex(path, modified: modified, md5: md5);
        }
        return;
      }
      await _keepConflictedCopy(note, local.keys);
      await _pull(note, local, remote);
    } else if (localExists && (localChanged || !remoteChanged)) {
      await _push(note, local, remote);
    } else if (remoteExists && remoteChanged) {
      await _pull(note, local, remote);
    } else if (remoteExists) {
      log.info('Moving $note to the bin on Drive');
      for (final file in remote.values) await _store.trash(file);
      base.keys.forEach(_removeFromIndex);
    } else {
      if (localExists) {
        log.info('Deleting $note since it was deleted on Drive');
        await FileManager.deleteFile(note, alsoUpload: false);
      }
      base.keys.forEach(_removeFromIndex);
    }
  }

  static Future<bool> _isIdentical(
    Map<String, int> local,
    Map<String, DriveFile> remote,
  ) async {
    final localFiles = local.keys.whereNot(_isPreview).toSet();
    final remoteFiles = remote.keys.whereNot(_isPreview).toSet();
    if (!const SetEquality<String>().equals(localFiles, remoteFiles))
      return false;
    for (final path in localFiles) {
      final bytes = await FileManager.getFile(path).readAsBytes();
      if (md5.convert(bytes).toString() != remote[path]!.md5) return false;
    }
    return true;
  }

  /// Saves this device's version under a new name.
  static Future<void> _keepConflictedCopy(
    String note,
    Iterable<String> paths,
  ) async {
    final extension = note.endsWith(Editor.extension)
        ? Editor.extension
        : Editor.extensionOldJson;
    final now = DateTime.now().toIso8601String().substring(0, 16);
    final copy = await FileManager.suffixFilePathToMakeItUnique(
      '${note.substring(0, note.length - extension.length)}'
      ' (conflict ${now.replaceAll('T', ' ').replaceAll(':', '-')})$extension',
    );
    log.warning('$note changed on two devices, keeping a copy at $copy');
    for (final path in _mainFileLast(paths, note)) {
      await FileManager.writeFile(
        copy + path.substring(note.length),
        await FileManager.getFile(path).readAsBytes(),
        awaitWrite: true,
      );
    }
  }

  Future<void> _push(
    String note,
    Map<String, int> local,
    Map<String, DriveFile> remote,
  ) async {
    log.info('Uploading $note');
    for (final path in _mainFileLast(local.keys, note)) {
      final existing = remote[path];
      // Get this first, so changes during the upload are noticed next time
      final modified = _modified(path);
      final bytes = await FileManager.getFile(path).readAsBytes();
      final uploaded =
          existing != null && existing.md5 == md5.convert(bytes).toString()
          ? existing
          : await _store.upload(path, bytes, existing: existing);
      _setIndex(path, modified: modified, md5: uploaded.md5);
    }
    for (final MapEntry(key: path, value: file) in remote.entries) {
      if (local.containsKey(path)) continue;
      await _store.trash(file);
      _removeFromIndex(path);
    }
  }

  Future<void> _pull(
    String note,
    Map<String, int> local,
    Map<String, DriveFile> remote,
  ) async {
    log.info('Downloading $note');
    // Download everything first so a lost connection can't leave a mixed note
    final downloads = <String, Uint8List>{
      for (final MapEntry(key: path, value: file) in remote.entries)
        path: await _store.download(file),
    };
    for (final MapEntry(key: path, value: bytes) in downloads.entries) {
      if (md5.convert(bytes).toString() != remote[path]!.md5) {
        throw DriveException('Download of $path was incomplete');
      }
    }

    // The user may have edited the note in the meantime
    final file = FileManager.getFile(note);
    final modifiedNow = file.existsSync() ? _modified(note) : null;
    if (modifiedNow != local[note] || openNotes.any((path) => path() == note)) {
      _syncAgain = true;
      return;
    }

    for (final path in _mainFileLast(remote.keys, note)) {
      await FileManager.writeFile(
        path,
        downloads[path]!,
        awaitWrite: true,
        alsoUpload: false,
      );
      _setIndex(path, modified: _modified(path), md5: remote[path]!.md5);
    }
    for (final path in local.keys) {
      if (remote.containsKey(path)) continue;
      await FileManager.deleteFile(
        path,
        alsoUpload: false,
        alsoDeleteAssets: false,
      );
      _removeFromIndex(path);
    }
  }

  /// Syncs something that's stored for each note (e.g. where the user was),
  /// keeping the latest of each.
  Future<void> _syncJson(
    String drivePath,
    DriveFile? file,
    ValueNotifier<Map<String, dynamic>> stow,
  ) async {
    var remote = <String, dynamic>{};
    if (file != null) {
      try {
        remote = jsonDecode(
          utf8.decode(await _store.download(file)),
        ) as Map<String, dynamic>;
      } on FormatException catch (e) {
        log.warning('Ignoring corrupted $drivePath: $e');
      }
    }
    // Get this after downloading, so changes in the meantime aren't lost
    final local = stow.value;

    int time(Object? state) => (state as Map?)?['t'] as int? ?? -1;
    final merged = {...remote};
    var remoteIsOutdated = false, localIsOutdated = false;
    for (final MapEntry(key: path, value: state) in local.entries) {
      if (time(state) > time(remote[path])) {
        merged[path] = state;
        remoteIsOutdated = true;
      }
    }
    for (final MapEntry(key: path, value: state) in remote.entries) {
      if (time(state) > time(local[path])) localIsOutdated = true;
    }

    if (localIsOutdated) stow.value = merged;
    if (remoteIsOutdated) {
      await _store.upload(
        drivePath,
        utf8.encode(jsonEncode(merged)),
        existing: file,
      );
    }
  }
}
