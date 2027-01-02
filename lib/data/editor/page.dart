import 'dart:async';
import 'dart:math';
import 'dart:typed_data';
import 'dart:ui' show FragmentShader;

import 'package:flutter_quill/flutter_quill.dart';
import 'package:material_ui/material_ui.dart';
import 'package:saber/components/canvas/_asset_cache.dart';
import 'package:saber/components/canvas/_stroke.dart';
import 'package:saber/components/canvas/image/editor_image.dart';
import 'package:saber/components/canvas/inner_canvas.dart';
import 'package:saber/components/canvas/pencil_shader.dart';
import 'package:saber/data/editor/editor_exporter.dart';
import 'package:saber/data/tools/laser_pointer.dart';
import 'package:sbn/has_size.dart';

typedef CanvasKey = GlobalKey<State<InnerCanvas>>;

class EditorPage extends ChangeNotifier implements HasSize {
  static const double defaultWidth = 1000;
  static const double defaultHeight = defaultWidth * 1.4;
  static const defaultSize = Size(defaultWidth, defaultHeight);
  static const _defaultArea = defaultWidth * defaultHeight;

  /// Adjusts the given dimensions to have roughly the same area as [defaultSize].
  static Size normalizePageSize(double width, double height) {
    final prospectiveArea = width * height;
    if (prospectiveArea <= 0 || !prospectiveArea.isFinite) return defaultSize;

    final sf = sqrt(_defaultArea / prospectiveArea);
    return Size(width * sf, height * sf);
  }

  /// The size of the page as laid out in the note.
  ///
  /// If [isInfinite], this is only the size of the visible frame:
  /// the content inside is [contentHeight] tall.
  @override
  final Size size;

  /// Whether this page scrolls (endlessly) within its own frame.
  final bool isInfinite;

  /// How far an infinite page is scrolled, in page units.
  final scrollNotifier = ValueNotifier<double>(0);

  /// The height of the page's content, in page units.
  ///
  /// Infinite pages always have a blank frame below the lowest content,
  /// so there's always more room to write.
  double get contentHeight => contentHeightNotifier.value;
  late final contentHeightNotifier = ValueNotifier<double>(
    isInfinite ? _contentBottom() + size.height : size.height,
  );

  /// The part of the content that is visible through the page's frame.
  Rect get visibleRect => Offset(0, scrollNotifier.value) & size;

  double get maxScroll => max(0, contentHeight - size.height);

  /// Makes room for any content added since the last time this was called.
  /// Never shrinks the page, so that the content doesn't jump around.
  void growToFitContent() {
    if (!isInfinite) return;
    contentHeightNotifier.value = max(
      contentHeight,
      _contentBottom() + size.height,
    );
  }

  /// Scrolls the content of an infinite page by [delta] page units.
  /// Returns the part of [delta] that was left over
  /// after reaching the top or bottom.
  double scrollBy(double delta) {
    if (!isInfinite) return delta;
    final before = scrollNotifier.value;
    final after = (before + delta).clamp(0.0, maxScroll);
    scrollNotifier.value = after;
    return delta - (after - before);
  }

  late final CanvasKey innerCanvasKey = CanvasKey();
  RenderBox? _renderBox;
  RenderBox? get renderBox {
    // e.g. if this page was deleted and then restored
    if (!(_renderBox?.attached ?? true)) _renderBox = null;
    return _renderBox ??=
        innerCanvasKey.currentState?.context.findRenderObject() as RenderBox?;
  }

  var _isRendered = false;
  bool get isRendered => _isRendered;
  set isRendered(bool isRendered) {
    if (isRendered == _isRendered) return;
    _isRendered = isRendered;

    // reset renderBox as renderObject has changed
    _renderBox = null;
  }

  FragmentShader get pencilShader => _pencilShader ??= PencilShader.create();
  FragmentShader? _pencilShader;

  final List<Stroke> strokes;
  final List<LaserStroke> laserStrokes;
  final List<EditorImage> images;
  final QuillStruct quill;

  EditorImage? backgroundImage;

  /// The title of this page, which is empty until the user fills it in.
  /// This is null if the page doesn't have any space for a title.
  String? title;

  /// How much space there is for the [title] at the top of the page.
  /// This is a whole number of lines, to line up with the background.
  double titleHeight({required int lineHeight}) =>
      title == null ? 0 : (100 / lineHeight).ceil() * lineHeight.toDouble();

  /// The name of this page's bookmark, or null if it isn't bookmarked.
  /// This is empty if the bookmark doesn't have a name.
  String? bookmark;

  /// The areas of this page where text is currently selected.
  List<Rect> selectedTextRects = const [];

  bool get isEmpty =>
      bookmark == null &&
      (title ?? '').isEmpty &&
      strokes.isEmpty &&
      images.isEmpty &&
      quill.controller.document.isEmpty() &&
      backgroundImage == null;
  bool get isNotEmpty => !isEmpty;

  /// The height of the canvas cropped to the content.
  double previewHeight({required int lineHeight}) {
    // avoid dividing by zero (this should never happen)
    assert(size.height != 0);
    assert(size.width != 0);
    if (size.height == 0 || size.width == 0) {
      return 0;
    }

    // if we have a background image, show full height
    if (backgroundImage != null) {
      return size.height;
    }

    final maxY = _contentBottom(lineHeight: lineHeight);

    /// The uncropped height of the page.
    /// In lots of cases, this is [Editor.defaultHeight].
    final fullHeight = size.height;

    /// The height of the canvas (cropped),
    /// adjusted to be between 10% and 100% of the full height.
    final croppedHeight = min(fullHeight, max(maxY, 0) + (0.1 * fullHeight));

    return croppedHeight;
  }

  /// The maximum y value of any stroke, image, or text.
  double _contentBottom({int lineHeight = 40}) {
    final titleHeight = this.titleHeight(lineHeight: lineHeight);
    double maxY = (title ?? '').isEmpty ? 0 : titleHeight;
    for (final stroke in strokes) {
      maxY = max(maxY, stroke.maxY);
    }
    for (final image in images) {
      maxY = max(maxY, image.dstRect.bottom);
    }
    if (!quill.controller.document.isEmpty()) {
      // this does not account for text that wraps to the next line
      final int linesOfText = quill.controller.document
          .toPlainText()
          .split('\n')
          .length;
      maxY = max(
        maxY,
        titleHeight + linesOfText * lineHeight * 1.5, // ×1.5 fudge factor
      );
    }
    return maxY;
  }

  /// The number of frame-sized slices needed to show all the content,
  /// e.g. when exporting an infinite page to a PDF.
  int exportSliceCount({required int lineHeight}) {
    if (!isInfinite) return 1;
    return max(
      1,
      (_contentBottom(lineHeight: lineHeight) / size.height).ceil(),
    );
  }

  new({
    Size? size,
    double? width,
    double? height,
    List<Stroke>? strokes,
    List<EditorImage>? images,
    QuillStruct? quill,
    this.backgroundImage,
    this.title,
    this.bookmark,
    this.isInfinite = false,
  }) : assert(
         (size == null) || (width == null && height == null),
         "size and width/height shouldn't both be specified",
       ),
       size = size ?? Size(width ?? defaultWidth, height ?? defaultHeight),
       strokes = strokes ?? [],
       laserStrokes = [],
       images = images ?? [],
       quill =
           quill ??
           QuillStruct(
             controller: QuillController.basic(),
             focusNode: FocusNode(debugLabel: 'Quill Focus Node'),
           );

  factory fromJson(
    Map<String, dynamic> json, {
    required List<Uint8List>? inlineAssets,
    required bool readOnly,
    required int fileVersion,
    required String sbnPath,
    required AssetCache assetCache,
  }) {
    final size = Size(json['w'] ?? defaultWidth, json['h'] ?? defaultHeight);
    return EditorPage(
      size: size,
      isInfinite: json['inf'] == true,
      title: json['ti'] as String?,
      bookmark: json['bm'] as String?,
      strokes: parseStrokesJson(
        json['s'] as List?,
        page: HasSize(size),
        onlyFirstPage: false,
        fileVersion: fileVersion,
      ),
      images: parseImagesJson(
        json['i'] as List?,
        inlineAssets: inlineAssets,
        isThumbnail: readOnly,
        onlyFirstPage: false,
        sbnPath: sbnPath,
        assetCache: assetCache,
      ),
      quill: QuillStruct(
        controller: json['q'] != null
            ? QuillController(
                document: Document.fromJson(json['q'] as List),
                selection: const TextSelection.collapsed(offset: 0),
              )
            : QuillController.basic(),
        focusNode: FocusNode(debugLabel: 'Quill Focus Node'),
      ),
      backgroundImage: json['b'] != null
          ? parseImageJson(
              json['b'],
              inlineAssets: inlineAssets,
              isThumbnail: false,
              sbnPath: sbnPath,
              assetCache: assetCache,
            )
          : null,
    );
  }

  Map<String, dynamic> toJson(OrderedAssetCache assets) => {
    'w': size.width,
    'h': size.height,
    if (isInfinite) 'inf': true,
    'ti': ?title,
    'bm': ?bookmark,
    if (strokes.isNotEmpty)
      's': strokes.map((stroke) => stroke.toJson()).toList(),
    if (images.isNotEmpty)
      'i': images.map((image) => image.toJson(assets)).toList(),
    if (!quill.controller.document.isEmpty())
      'q': quill.controller.document.toDelta().toJson(),
    if (backgroundImage != null) 'b': backgroundImage?.toJson(assets),
  };

  /// Compares two strokes by pen type, then highlighter color.
  static int compareStrokes(Stroke a, Stroke b) {
    final penTypeComparison = a.toolId.id.compareTo(b.toolId.id);
    if (penTypeComparison != 0) return penTypeComparison;
    if (a.toolId != .highlighter) return 0;
    return a.color.toARGB32().compareTo(b.color.toARGB32());
  }

  /// Inserts a stroke, while keeping the strokes sorted by
  /// [compareStrokes].
  void insertStroke(Stroke newStroke) {
    int index = 0;
    for (final stroke in strokes) {
      if (compareStrokes(stroke, newStroke) > 0) {
        break; // this stroke comes after the new stroke
      }
      index++;
    }
    strokes.insert(index, newStroke);

    if (isInfinite) {
      contentHeightNotifier.value = max(
        contentHeight,
        newStroke.maxY + size.height,
      );
    }
  }

  /// Sorts the strokes by [compareStrokes].
  void sortStrokes() => strokes.sort(compareStrokes);

  static List<Stroke> parseStrokesJson(
    List<dynamic>? strokes, {
    required HasSize page,
    required bool onlyFirstPage,
    required int fileVersion,
  }) => (strokes ?? [])
      .map((dynamic stroke) {
        final map = stroke as Map<String, dynamic>;
        final pageIndex = map['i'] ?? 0;
        if (onlyFirstPage && pageIndex > 0) return null;
        return Stroke.fromJson(
          map,
          fileVersion: fileVersion,
          pageIndex: pageIndex,
          page: page,
        );
      })
      .where((element) => element != null)
      .cast<Stroke>()
      .toList();

  static List<EditorImage> parseImagesJson(
    List<dynamic>? images, {
    required List<Uint8List>? inlineAssets,
    required bool isThumbnail,
    required bool onlyFirstPage,
    required String sbnPath,
    required AssetCache assetCache,
  }) =>
      images
          ?.cast<Map<String, dynamic>>()
          .map((Map<String, dynamic> image) {
            if (onlyFirstPage && image['i'] > 0) return null;
            return parseImageJson(
              image,
              inlineAssets: inlineAssets,
              isThumbnail: isThumbnail,
              sbnPath: sbnPath,
              assetCache: assetCache,
            );
          })
          .where((element) => element != null)
          .cast<EditorImage>()
          .toList() ??
      [];

  static EditorImage parseImageJson(
    Map<String, dynamic> json, {
    required List<Uint8List>? inlineAssets,
    required bool isThumbnail,
    required String sbnPath,
    required AssetCache assetCache,
  }) => EditorImage.fromJson(
    json,
    inlineAssets: inlineAssets,
    isThumbnail: isThumbnail,
    sbnPath: sbnPath,
    assetCache: assetCache,
  );

  /// Triggers a redraw of the strokes. If you need to redraw images,
  /// call [setState] instead.
  void redrawStrokes() {
    notifyListeners();
  }

  /// Updates the `pageIndex` fields of this page's strokes/images.
  void updatePageIndex(int pageIndex) {
    for (final stroke in strokes) stroke.pageIndex = pageIndex;
    for (final stroke in laserStrokes) stroke.pageIndex = pageIndex;
    for (final image in images) image.pageIndex = pageIndex;
    backgroundImage?.pageIndex = pageIndex;
  }

  @override
  void dispose() {
    quill.dispose();
    _pencilShader?.dispose();
    isRendered = false;
    for (final image in images) {
      image.dispose();
    }
    backgroundImage?.dispose();
    scrollNotifier.dispose();
    contentHeightNotifier.dispose();
    super.dispose();
  }

  /// [cloneForRasterization] creates some new resources that need to be
  /// disposed, but it also contains some resources from the original page
  /// that should not be disposed since they are still in use.
  ///
  /// Call this method instead of [dispose] to dispose only the resources
  /// exclusive to the cloned page.
  void disposeClonedData() {
    quill.dispose();
    _pencilShader?.dispose();
    isRendered = false;
    scrollNotifier.dispose();
    contentHeightNotifier.dispose();
    super.dispose();
  }

  EditorPage copyWith({
    Size? size,
    List<Stroke>? strokes,
    List<EditorImage>? images,
    QuillStruct? quill,
    EditorImage? backgroundImage,
  }) => EditorPage(
    size: size ?? this.size,
    isInfinite: isInfinite,
    title: title,
    strokes: strokes ?? this.strokes,
    images: images ?? this.images,
    quill: quill ?? this.quill,
    backgroundImage: backgroundImage ?? this.backgroundImage,
  );

  /// Clones this page for use in a screenshot.
  ///
  /// Avoids bugs caused by the quill editor being attached to multiple
  /// contexts, and filters out strokes that shouldn't be rasterized.
  ///
  /// Make sure to call [disposeClonedData] on the returned page when
  /// you're done with it.
  EditorPage cloneForRasterization({bool rasterizeAllStrokes = false}) {
    return copyWith(
      strokes: rasterizeAllStrokes
          ? strokes
          : strokes.where(EditorExporter.shouldRasterizeStroke).toList(),
      quill: quill.cloneForScreenshot(),
    );
  }
}

class QuillStruct {
  final QuillController controller;
  late final FocusNode focusNode;
  StreamSubscription? changeSubscription;

  new({required this.controller, required this.focusNode});

  void dispose() {
    changeSubscription?.cancel();
    focusNode.dispose();
    controller.dispose();
  }

  QuillStruct cloneForScreenshot() => QuillStruct(
    controller: QuillController(
      document: Document.fromDelta(controller.document.toDelta()),
      selection: const TextSelection.collapsed(offset: 0),
    ),
    focusNode: FocusNode(debugLabel: 'Screenshot Quill Focus Node'),
  );
}
