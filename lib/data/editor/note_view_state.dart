import 'package:flutter/foundation.dart';
import 'package:saber/components/canvas/canvas_gesture_detector.dart';
import 'package:saber/data/editor/page.dart';
import 'package:saber/data/extensions/matrix4_extensions.dart';
import 'package:saber/data/prefs.dart';
import 'package:vector_math/vector_math_64.dart';

/// Where the user was in a note: the zoom level, the position,
/// and how far each infinite page was scrolled.
///
/// The position is stored relative to a page instead of in pixels,
/// so it still makes sense after rotating or resizing the screen.
@immutable
class NoteViewState {
  const new({
    required this.scale,
    required this.x,
    required this.pageIndex,
    required this.pageOffset,
    required this.pageScrolls,
  });

  final double scale;

  /// The horizontal translation, as a fraction of the screen's width.
  final double x;

  /// The page at the top of the screen.
  final int pageIndex;

  /// How far down [pageIndex] the top of the screen is,
  /// as a fraction of the page's height (including the gap below it).
  final double pageOffset;

  /// Maps the index of each scrolled infinite page to its scroll position.
  final Map<int, double> pageScrolls;

  static const _maxSavedNotes = 500;

  factory capture({
    required Matrix4 transform,
    required List<EditorPage> pages,
    required double screenWidth,
    required bool twoPages,
  }) {
    final scale = transform.approxScale;
    final translation = transform.getTranslation();
    final top = -translation.y / scale;
    final pageIndex = CanvasGestureDetector.getPageIndex(
      scrollY: top,
      pages: pages,
      screenWidth: screenWidth,
      twoPages: twoPages,
    );
    final (pageTop, pageBottom) = _pageBounds(
      pageIndex,
      pages,
      screenWidth,
      twoPages,
    );
    return NoteViewState(
      scale: scale,
      x: translation.x / screenWidth,
      pageIndex: pageIndex,
      pageOffset: (top - pageTop) / (pageBottom - pageTop),
      pageScrolls: {
        for (final (i, page) in pages.indexed)
          if (page.scrollNotifier.value > 0) i: page.scrollNotifier.value,
      },
    );
  }

  factory fromJson(Map<String, dynamic> json) => NoteViewState(
    scale: (json['s'] as num).toDouble(),
    x: (json['x'] as num).toDouble(),
    pageIndex: json['p'] as int,
    pageOffset: (json['o'] as num).toDouble(),
    pageScrolls: {
      for (final entry in (json['i'] as Map? ?? const {}).entries)
        int.parse(entry.key as String): (entry.value as num).toDouble(),
    },
  );

  Map<String, dynamic> toJson() => {
    's': scale,
    'x': x,
    'p': pageIndex,
    'o': pageOffset,
    if (pageScrolls.isNotEmpty)
      'i': pageScrolls.map((index, scroll) => MapEntry('$index', scroll)),
  };

  Matrix4 toTransform({
    required List<EditorPage> pages,
    required double screenWidth,
    required bool twoPages,
  }) {
    if (pages.isEmpty) return Matrix4.identity();
    final index = pageIndex.clamp(0, pages.length - 1);
    final (pageTop, pageBottom) = _pageBounds(
      index,
      pages,
      screenWidth,
      twoPages,
    );
    final top = pageTop + pageOffset * (pageBottom - pageTop);
    return Matrix4.translationValues(x * screenWidth, -top * scale, 0)
      ..scaleByDouble(scale, scale, scale, 1);
  }

  void restorePageScrolls(List<EditorPage> pages) {
    for (final MapEntry(key: index, value: scroll) in pageScrolls.entries) {
      if (index < 0 || index >= pages.length) continue;
      final page = pages[index];
      page.scrollBy(scroll - page.scrollNotifier.value);
    }
  }

  static (double top, double bottom) _pageBounds(
    int pageIndex,
    List<EditorPage> pages,
    double screenWidth,
    bool twoPages,
  ) => (
    CanvasGestureDetector.getTopOfPage(
      pageIndex: pageIndex,
      pages: pages,
      screenWidth: screenWidth,
      twoPages: twoPages,
    ),
    CanvasGestureDetector.getBottomOfPage(
      pageIndex: pageIndex,
      pages: pages,
      screenWidth: screenWidth,
      twoPages: twoPages,
    ),
  );

  static NoteViewState? load(String filePath) {
    final json = stows.noteViewStates.value[filePath];
    if (json is! Map<String, dynamic>) return null;
    try {
      return NoteViewState.fromJson(json);
    } catch (_) {
      return null; // corrupted, so start from the top
    }
  }

  void save(String filePath) {
    // reinsert so the least recently viewed notes are first
    final states = {...stows.noteViewStates.value}
      ..remove(filePath)
      ..[filePath] = {...toJson(), 't': DateTime.now().millisecondsSinceEpoch};
    while (states.length > _maxSavedNotes) {
      states.remove(states.keys.first);
    }
    stows.noteViewStates.value = states;
  }

  /// Call this when a note is renamed or moved.
  static void onNoteMoved(String fromPath, String toPath) {
    final states = stows.noteViewStates.value;
    if (!states.containsKey(fromPath)) return;
    stows.noteViewStates.value = {
      for (final MapEntry(:key, :value) in states.entries)
        if (key == fromPath) toPath: value else if (key != toPath) key: value,
    };
  }
}
