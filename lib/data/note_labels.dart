import 'package:collection/collection.dart';
import 'package:saber/data/file_manager/file_manager.dart';
import 'package:saber/data/prefs.dart';
import 'package:saber/pages/editor/editor.dart';

/// Favorites and tags.
///
/// These are stored in [Stows.noteLabels], which maps each note's path
/// (without the extension) to a map of:
/// - `f`: whether it's a favorite
/// - `g`: its tags
/// - `t`: when this was last changed, used when syncing.
///
/// Notes that no longer have labels are kept in the map with only a `t`,
/// so that syncing doesn't bring the old labels back.
abstract class NoteLabels {
  static const maxTagLength = 30;

  static Map<String, dynamic> get _labels => stows.noteLabels.value;

  static bool isFavorite(String path) =>
      (_labels[path] as Map?)?['f'] as bool? ?? false;

  static List<String> tagsOf(String path) =>
      ((_labels[path] as Map?)?['g'] as List?)?.cast<String>() ?? const [];

  static void setFavorite(Iterable<String> paths, bool favorite) => _update({
    for (final path in paths) path: _labelsOf(tagsOf(path), favorite),
  });

  /// Adds and removes tags from each of the [paths],
  /// leaving any other tags as they are.
  static void changeTags(
    Iterable<String> paths, {
    Set<String> add = const {},
    Set<String> remove = const {},
  }) => _update({
    for (final path in paths)
      path: _labelsOf(
        {...tagsOf(path), ...add}.difference(remove),
        isFavorite(path),
      ),
  });

  /// All the tags that are in use.
  static List<String> get allTags => {
    for (final path in _labels.keys)
      if (tagsOf(path).isNotEmpty && _exists(path)) ...tagsOf(path),
  }.sortedBy((tag) => tag.toLowerCase());

  static bool get hasFavorites =>
      _labels.keys.any((path) => isFavorite(path) && _exists(path));

  /// Finds notes in any folder which have all of the [tags]
  /// (and are favorites, if [favorite] is true). The newest are first.
  static List<String> find({
    required bool favorite,
    required Set<String> tags,
  }) => _labels.keys
      .where(
        (path) =>
            (!favorite || isFavorite(path)) &&
            tagsOf(path).toSet().containsAll(tags) &&
            _exists(path),
      )
      .sortedBy((path) => FileManager.lastModified(path + _extensionOf(path)))
      .reversed
      .toList();

  /// Tidies up a tag that the user typed, or returns null if it's blank.
  /// If the same tag exists with different capitalization, that's returned.
  static String? normalizeTag(String input, {Iterable<String>? existing}) {
    final tag = input
        .trim()
        .replaceFirst(RegExp('^#+'), '')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
    if (tag.isEmpty) return null;
    return (existing ?? allTags).firstWhereOrNull(
          (other) => other.toLowerCase() == tag.toLowerCase(),
        ) ??
        tag;
  }

  /// Call this when a note is renamed or moved.
  static void onNoteMoved(String fromPath, String toPath) {
    final favorite = isFavorite(fromPath);
    final tags = tagsOf(fromPath);
    if (!favorite && tags.isEmpty && !_labels.containsKey(toPath)) return;
    _update({fromPath: const {}, toPath: _labelsOf(tags, favorite)});
  }

  /// Call this when a note is deleted.
  static void onNoteDeleted(String path) {
    if (_labels.containsKey(path)) _update({path: const {}});
  }

  static Map<String, dynamic> _labelsOf(Iterable<String> tags, bool favorite) =>
      {if (favorite) 'f': true, if (tags.isNotEmpty) 'g': tags.toList()};

  static void _update(Map<String, Map<String, dynamic>> changes) {
    final now = DateTime.now().millisecondsSinceEpoch;
    stows.noteLabels.value = {
      ..._labels,
      for (final MapEntry(key: path, value: labels) in changes.entries)
        path: {...labels, 't': now},
    };
  }

  static String _extensionOf(String path) =>
      FileManager.doesFileExist(path + Editor.extension)
      ? Editor.extension
      : Editor.extensionOldJson;

  static bool _exists(String path) =>
      FileManager.doesFileExist(path + _extensionOf(path));
}
