import 'dart:async';
import 'dart:collection';
import 'dart:math';
import 'dart:ui';

import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:keybinder/keybinder.dart';
import 'package:material_ui/material_ui.dart';
import 'package:saber/components/canvas/hud/canvas_hud.dart';
import 'package:saber/components/canvas/interactive_canvas.dart';
import 'package:saber/data/editor/note_view_state.dart';
import 'package:saber/data/editor/page.dart';
import 'package:saber/data/extensions/change_notifier_extensions.dart';
import 'package:saber/data/extensions/matrix4_extensions.dart';
import 'package:saber/data/prefs.dart';
import 'package:saber/pages/editor/editor.dart';
import 'package:vector_math/vector_math_64.dart';

class CanvasGestureDetector extends StatefulWidget {
  new({
    super.key,
    required this.filePath,
    required this.isDrawGesture,
    this.onInteractionEnd,
    this.onLongPress,
    this.onLongPressUpdate,
    this.onTap,
    required this.onDrawStart,
    required this.onDrawUpdate,
    required this.onDrawEnd,
    required this.updatePointerData,
    required this.onHovering,
    required this.onHoveringEnd,
    required this.onStylusButtonChanged,
    required this.undo,
    required this.redo,
    required this.pages,
    required this.initialPageIndex,
    required this.twoPages,
    required this.pageBuilder,
    required this.placeholderPageBuilder,
    required this.isTextEditing,
    TransformationController? transformationController,
  }) : _transformationController =
           transformationController ?? TransformationController();

  final String filePath;

  final bool Function(ScaleStartDetails scaleDetails) isDrawGesture;
  final ValueChanged<ScaleEndDetails>? onInteractionEnd;

  /// Called when a finger is held still at the given global position.
  /// Returns whether this was handled.
  final bool Function(Offset globalPosition)? onLongPress;

  /// Called when the finger moves after [onLongPress] was handled.
  final ValueChanged<Offset>? onLongPressUpdate;

  /// Called when a finger taps the canvas without drawing on it.
  final ValueChanged<Offset>? onTap;
  final ValueChanged<ScaleStartDetails> onDrawStart;
  final ValueChanged<ScaleUpdateDetails> onDrawUpdate;
  final ValueChanged<ScaleEndDetails> onDrawEnd;

  /// Called when the pressure of the stylus changes.
  /// The [pressure] value is normalized into a range of 0 to 1.
  final void Function(PointerDeviceKind kind, double? pressure)
  updatePointerData;
  final VoidCallback onHovering;
  final VoidCallback onHoveringEnd;
  final ValueChanged<bool> onStylusButtonChanged;

  final VoidCallback undo;
  final VoidCallback redo;

  final List<EditorPage> pages;
  final int? initialPageIndex;

  /// Whether pages are shown in pairs, like an open book.
  final bool twoPages;
  final Widget Function(BuildContext context, int pageIndex) pageBuilder;
  final Widget Function(BuildContext context, int pageIndex)
  placeholderPageBuilder;

  final bool Function() isTextEditing;

  late final TransformationController _transformationController;

  @override
  State<CanvasGestureDetector> createState() => CanvasGestureDetectorState();

  static const kMinScale = 0.3;
  static const kMaxScale = 10.0;

  /// How wide [page] is on screen before zooming.
  static double getFittedPageWidth({
    required EditorPage page,
    required double screenWidth,
    required bool twoPages,
  }) => min(
    page.size.width,
    twoPages ? (screenWidth - Editor.gapBetweenPages) / 2 : screenWidth,
  );

  /// How tall the row starting at [firstPageIndex] is on screen before zooming.
  static double getRowHeight({
    required int firstPageIndex,
    required List<EditorPage> pages,
    required double screenWidth,
    required bool twoPages,
  }) {
    double height = 0;
    final end = min(firstPageIndex + (twoPages ? 2 : 1), pages.length);
    for (int i = firstPageIndex; i < end; i++) {
      final pageSize = pages[i].size;
      final fittedWidth = getFittedPageWidth(
        page: pages[i],
        screenWidth: screenWidth,
        twoPages: twoPages,
      );
      height = max(height, pageSize.height * (fittedWidth / pageSize.width));
    }
    return height;
  }

  /// If [twoPages] is true, both pages in a row have the same top.
  static double getTopOfPage({
    required int pageIndex,
    required List<EditorPage> pages,
    required double screenWidth,
    required bool twoPages,
  }) {
    if (pageIndex <= 0) return 0;

    final pagesPerRow = twoPages ? 2 : 1;
    // An index past the last page means the bottom of the whole note
    final end = pageIndex >= pages.length
        ? pages.length
        : pageIndex - pageIndex % pagesPerRow;

    double top = 0;
    for (int i = 0; i < end; i += pagesPerRow) {
      top += Editor.gapBetweenPages;
      top += getRowHeight(
        firstPageIndex: i,
        pages: pages,
        screenWidth: screenWidth,
        twoPages: twoPages,
      );
    }
    return top;
  }

  /// The top of the row after [pageIndex].
  static double getBottomOfPage({
    required int pageIndex,
    required List<EditorPage> pages,
    required double screenWidth,
    required bool twoPages,
  }) => getTopOfPage(
    pageIndex: twoPages ? pageIndex - pageIndex % 2 + 2 : pageIndex + 1,
    pages: pages,
    screenWidth: screenWidth,
    twoPages: twoPages,
  );

  static void scrollToPage({
    required int pageIndex,
    required List<EditorPage> pages,
    required double screenWidth,
    required bool twoPages,
    required TransformationController transformationController,
  }) {
    final topOfPage = -CanvasGestureDetector.getTopOfPage(
      pageIndex: pageIndex,
      pages: pages,
      screenWidth: screenWidth,
      twoPages: twoPages,
    );
    transformationController.value = Matrix4.translationValues(
      0,
      // Slight upwards offset so that the page is not flush with the top of the screen
      topOfPage + 50,
      0,
    );
  }

  /// The page at [scrollY]. If [twoPages] is true, this is the left page.
  static int getPageIndex({
    required double scrollY,
    required List<EditorPage> pages,
    required double screenWidth,
    required bool twoPages,
  }) {
    if (scrollY <= 0 || pages.isEmpty) return 0;

    final pagesPerRow = twoPages ? 2 : 1;
    double top = 0;
    for (int i = 0; i < pages.length; i += pagesPerRow) {
      top += Editor.gapBetweenPages;
      top += getRowHeight(
        firstPageIndex: i,
        pages: pages,
        screenWidth: screenWidth,
        twoPages: twoPages,
      );
      if (top > scrollY) return i;
    }

    final lastPageIndex = pages.length - 1;
    return lastPageIndex - lastPageIndex % pagesPerRow;
  }
}

class CanvasGestureDetectorState extends State<CanvasGestureDetector> {
  late var containerBounds = const BoxConstraints();

  /// If zooming is locked, this is the zoom level.
  /// Otherwise, this is null.
  late double? zoomLockedValue = stows.lastZoomLock.value
      ? widget._transformationController.value.approxScale
      : null;

  /// Whether single-finger panning is locked.
  /// Two-finger panning is always enabled.
  late bool singleFingerPanLock = stows.lastSingleFingerPanLock.value;

  /// Whether panning is locked to being horizontal or vertical.
  /// Otherwise, panning can be done in any (i.e. diagonal) direction.
  late bool axisAlignedPanLock = stows.lastAxisAlignedPanLock.value;

  void zoomIn() => widget._transformationController.value =
      setZoom(
        scaleDelta: 0.1,
        transformation: widget._transformationController.value,
        containerBounds: containerBounds,
      ) ??
      widget._transformationController.value;
  void zoomOut() => widget._transformationController.value =
      setZoom(
        scaleDelta: -0.1,
        transformation: widget._transformationController.value,
        containerBounds: containerBounds,
      ) ??
      widget._transformationController.value;
  @visibleForTesting
  static Matrix4? setZoom({
    required double scaleDelta,
    required Matrix4 transformation,
    required BoxConstraints containerBounds,
  }) {
    final oldScale = transformation.approxScale;
    final newScale = oldScale + scaleDelta;

    if (newScale < CanvasGestureDetector.kMinScale) return null;
    if (newScale > CanvasGestureDetector.kMaxScale) return null;

    final center = Vector3(
      containerBounds.maxWidth / 2,
      containerBounds.maxHeight / 2,
      0,
    );
    final translation =
        (transformation.getTranslation() - center) * (newScale / oldScale) +
        center;

    return Matrix4.translation(translation)
      ..scaleByDouble(newScale, newScale, newScale, 1);
  }

  final Map<AxisDirection, Timer> _arrowKeyPanTimers = {};
  void arrowKeyPan(AxisDirection direction, bool pressed) {
    _arrowKeyPanTimers.remove(direction)?.cancel();
    if (!pressed) return;

    // arrow keys are used to navigate around text
    if (widget.isTextEditing()) return;

    _arrowKeyPanNow(direction);

    // Wait for 200ms, then pan every 100ms
    const ms100 = Duration(milliseconds: 100);
    const ms200 = Duration(milliseconds: 200);
    _arrowKeyPanTimers[direction] = Timer(ms200, () {
      _arrowKeyPanTimers[direction] = Timer.periodic(ms100, (_) {
        _arrowKeyPanNow(direction);
      });
    });
  }

  void _arrowKeyPanNow(AxisDirection direction) {
    final transformation = widget._transformationController.value;
    const panAmount = 50.0;

    transformation.leftTranslateByDouble(
      switch (direction) {
        .left => panAmount,
        .right => -panAmount,
        .up => 0.0,
        .down => 0.0,
      },
      switch (direction) {
        .left => 0.0,
        .right => 0.0,
        .up => panAmount,
        .down => -panAmount,
      },
      0,
      1,
    );
    widget._transformationController.notifyListenersPlease();
  }

  var _setupKeybindings = false;
  late Keybinding _ctrlPlus, _ctrlEquals, _ctrlMinus;
  late Keybinding _leftKey, _rightKey, _upKey, _downKey;
  void _assignKeybindings() {
    _ctrlPlus = Keybinding([
      KeyCode.ctrl,
      KeyCode.from(LogicalKeyboardKey.add),
    ], inclusive: true);
    _ctrlEquals = Keybinding([
      KeyCode.ctrl,
      KeyCode.from(LogicalKeyboardKey.equal),
    ], inclusive: true);
    _ctrlMinus = Keybinding([
      KeyCode.ctrl,
      KeyCode.from(LogicalKeyboardKey.minus),
    ], inclusive: true);
    Keybinder.bind(_ctrlPlus, zoomIn);
    Keybinder.bind(_ctrlEquals, zoomIn);
    Keybinder.bind(_ctrlMinus, zoomOut);

    _leftKey = Keybinding([
      KeyCode.from(LogicalKeyboardKey.arrowLeft),
    ], inclusive: true);
    _rightKey = Keybinding([
      KeyCode.from(LogicalKeyboardKey.arrowRight),
    ], inclusive: true);
    _upKey = Keybinding([
      KeyCode.from(LogicalKeyboardKey.arrowUp),
    ], inclusive: true);
    _downKey = Keybinding([
      KeyCode.from(LogicalKeyboardKey.arrowDown),
    ], inclusive: true);
    Keybinder.bind(_leftKey, (bool pressed) => arrowKeyPan(.left, pressed));
    Keybinder.bind(_rightKey, (bool pressed) => arrowKeyPan(.right, pressed));
    Keybinder.bind(_upKey, (bool pressed) => arrowKeyPan(.up, pressed));
    Keybinder.bind(_downKey, (bool pressed) => arrowKeyPan(.down, pressed));

    _setupKeybindings = true;
  }

  void _removeKeybindings() {
    if (!_setupKeybindings) return;
    _setupKeybindings = false;

    Keybinder.remove(_ctrlPlus);
    Keybinder.remove(_ctrlEquals);
    Keybinder.remove(_ctrlMinus);

    Keybinder.remove(_leftKey);
    Keybinder.remove(_rightKey);
    Keybinder.remove(_upKey);
    Keybinder.remove(_downKey);
    _arrowKeyPanTimers.forEach((_, timer) => timer.cancel());
  }

  @override
  void initState() {
    setInitialTransform();
    widget._transformationController.addListener(onTransformChanged);
    _assignKeybindings();
    _lifecycleListener; // start listening
    super.initState();
  }

  /// When the widget is created, we still have an empty coreInfo.
  /// Wait for note to be loaded before setting the initial transform.
  @override
  void didUpdateWidget(CanvasGestureDetector oldWidget) {
    if (oldWidget.initialPageIndex != widget.initialPageIndex ||
        oldWidget.filePath != widget.filePath) {
      setInitialTransform();
    }
    super.didUpdateWidget(oldWidget);
  }

  /// Sets the initial transform so that we're scrolled to the correct page.
  /// Has no effect if note hasn't yet loaded or if the user has already scrolled.
  void setInitialTransform() {
    // wait for note to be loaded
    if (widget.filePath.isEmpty) return;

    // don't override user's scroll
    if (!widget._transformationController.value.isIdentity()) return;

    final transformCacheItem = CanvasTransformCache.get(widget.filePath);
    final viewState = NoteViewState.load(widget.filePath);
    viewState?.restorePageScrolls(widget.pages);

    if (transformCacheItem != null) {
      // if we're opening the same note, restore the last transform
      widget._transformationController.value = transformCacheItem.transform;
      if (zoomLockedValue != null) {
        zoomLockedValue = transformCacheItem.transform.approxScale;
      }
    } else if (viewState != null) {
      // we've opened this note before, so go back to the same place
      final transform = viewState.toTransform(
        pages: widget.pages,
        screenWidth: MediaQuery.sizeOf(context).width,
        twoPages: widget.twoPages,
      );
      widget._transformationController.value = transform;
      if (zoomLockedValue != null) zoomLockedValue = transform.approxScale;
    } else if (widget.initialPageIndex != null) {
      // if we're opening a different note, scroll to the last recorded page
      CanvasGestureDetector.scrollToPage(
        pageIndex: widget.initialPageIndex!,
        pages: widget.pages,
        screenWidth: MediaQuery.sizeOf(context).width,
        twoPages: widget.twoPages,
        transformationController: widget._transformationController,
      );
    }
  }

  /// The infinite page that's currently being scrolled.
  EditorPage? _innerPanPage;

  bool _onInnerPanStart(Offset globalPosition) {
    _innerPanPage = null;
    for (final page in widget.pages) {
      if (!page.isInfinite || !page.isRendered) continue;
      final renderBox = page.renderBox;
      if (renderBox == null || !renderBox.attached) continue;
      if (!page.visibleRect.contains(renderBox.globalToLocal(globalPosition)))
        continue;
      page.growToFitContent();
      _innerPanPage = page;
      return true;
    }
    return false;
  }

  double _onInnerPanUpdate(double sceneDeltaY) {
    final page = _innerPanPage;
    if (page == null || !widget.pages.contains(page)) return sceneDeltaY;

    // because of FittedBox
    final fit =
        CanvasGestureDetector.getFittedPageWidth(
          page: page,
          screenWidth: containerBounds.maxWidth,
          twoPages: widget.twoPages,
        ) /
        page.size.width;
    final leftover = -page.scrollBy(-sceneDeltaY / fit) * fit;
    _saveViewStateAfterDelay();
    return leftover;
  }

  /// When the stylus last touched or hovered over the screen.
  DateTime? _lastStylusTime;

  /// If so, a touch is probably from the palm of the hand
  /// that's holding the stylus.
  bool get _isNearStylusActivity {
    final lastStylusTime = _lastStylusTime;
    return lastStylusTime != null &&
        DateTime.now().difference(lastStylusTime) < const Duration(seconds: 1);
  }

  bool _onLongPress(Offset globalPosition) {
    if (_isNearStylusActivity) return false;

    return widget.onLongPress?.call(globalPosition) ?? false;
  }

  void _onTap(Offset globalPosition) {
    if (_isNearStylusActivity) return;
    widget.onTap?.call(globalPosition);
  }

  /// Scrolls to the top of the content of an infinite [page].
  void scrollToTopOfInfinitePage(EditorPage page) {
    final pageBox = page.renderBox;
    final canvasBox = context.findRenderObject() as RenderBox?;
    if (pageBox != null && pageBox.attached && canvasBox != null) {
      final topOfFrame = canvasBox
          .globalToLocal(pageBox.localToGlobal(page.visibleRect.topLeft))
          .dy;
      if (topOfFrame < 0) {
        // The top of the frame is off screen, so scroll the note too
        widget._transformationController.value.leftTranslateByDouble(
          0,
          Editor.gapBetweenPages - topOfFrame,
          0,
          1,
        );
        widget._transformationController.notifyListenersPlease();
      }
    }

    page.scrollNotifier.value = 0;
    _saveViewStateAfterDelay();
  }

  Timer? _saveViewStateTimer;
  late double _screenWidth;
  late final _lifecycleListener = AppLifecycleListener(
    onHide: _saveViewStateNow,
  );

  void _saveViewStateAfterDelay() {
    _saveViewStateTimer?.cancel();
    _saveViewStateTimer = Timer(const Duration(seconds: 1), _saveViewStateNow);
  }

  /// Remembers where the user is in this note, even after restarting the app.
  void _saveViewStateNow() {
    _saveViewStateTimer?.cancel();
    if (widget.filePath.isEmpty || widget.pages.isEmpty) return;
    // the user hasn't gone anywhere yet
    if (widget._transformationController.value.isIdentity() &&
        widget.pages.every((page) => page.scrollNotifier.value == 0))
      return;
    NoteViewState.capture(
      transform: widget._transformationController.value,
      pages: widget.pages,
      screenWidth: _screenWidth,
      twoPages: widget.twoPages,
    ).save(widget.filePath);
  }

  @override
  void didChangeDependencies() {
    _screenWidth = MediaQuery.sizeOf(context).width;
    super.didChangeDependencies();
  }

  Timer? _snapZoomTimer;

  /// Corrects the transform if it's out of bounds.
  /// If the scale is less than 1, centers the pages horizontally.
  /// Otherwise, prevents the user from scrolling past the edges.
  void onTransformChanged() {
    _saveViewStateAfterDelay();

    final scale = widget._transformationController.value.approxScale;
    final translation = widget._transformationController.value.getTranslation();

    double adjustmentX = 0;
    double adjustmentY = 0;

    // snap to 1.0x zoom
    _snapZoomTimer?.cancel();
    final diffFrom1 = (scale - 1).abs();
    // allow 0.001 leeway for floating point error
    if (diffFrom1 < 0.05 && diffFrom1 > 0.001)
      _snapZoomTimer = Timer(const Duration(milliseconds: 200), resetZoom);

    if (scale < 1) {
      // horizontally center pages if zoomed out
      final center = containerBounds.maxWidth * (1 - scale) / 2;
      adjustmentX = center - translation.x;
    } else {
      // if zoomed in, don't allow scrolling past the edges
      late final minX = containerBounds.maxWidth * (1 - scale);
      if (translation.x > 0) {
        adjustmentX = -translation.x;
      } else if (translation.x < minX) {
        adjustmentX = minX - translation.x;
      }

      if (translation.y > 0) {
        adjustmentY = -translation.y;
      }
    }

    if (adjustmentX.abs() > 0.1 || adjustmentY.abs() > 0.1) {
      widget._transformationController.value.leftTranslateByDouble(
        adjustmentX,
        adjustmentY,
        0,
        1,
      );
    }
  }

  /// Resets the zoom level to 1.0x
  void resetZoom() {
    final transformation = widget._transformationController.value;
    final scale = transformation.approxScale;
    if (scale == 1) return;

    widget._transformationController.value =
        setZoom(
          scaleDelta: 1 - scale,
          transformation: transformation,
          containerBounds: containerBounds,
        ) ??
        transformation;
  }

  void _listenerPointerEvent(PointerEvent event) {
    final isStylus =
        event.kind == PointerDeviceKind.stylus ||
        event.kind == PointerDeviceKind.invertedStylus;
    if (isStylus) _lastStylusTime = DateTime.now();
    if (isStylus && event is PointerDownEvent) {
      _detectStylusButton(event);
    }

    final double? pressure;
    if (isStylus) {
      if (event.pressureMin != event.pressureMax) {
        pressure = _inverseLerp(
          event.pressure,
          min: event.pressureMin,
          max: event.pressureMax,
        );
      } else {
        // Detected as stylus, but no pressure values
        pressure = null;
      }
    } else {
      pressure = null;
    }
    widget.updatePointerData(event.kind, pressure);

    if (isStylus &&
        stows.autoDisableFingerDrawingWhenStylusDetected.value &&
        // Don't change if the user has a fixed value for finger drawing
        !stows.hideFingerDrawingToggle.value) {
      stows.editorFingerDrawing.value = false;
    }
  }

  var stylusButtonWasPressed = false;

  void _listenerPointerHoverEvent(PointerEvent event) {
    if (event.kind != .stylus && event.kind != .invertedStylus) return;
    _lastStylusTime = DateTime.now();

    // Apparently flutter synthesizes a hover event on pointer down,
    // so these are used to detect when hovering ends
    if (event.synthesized) {
      widget.onHoveringEnd();
    } else {
      widget.onHovering();
    }

    _detectStylusButton(event);
  }

  void _detectStylusButton(PointerEvent event) {
    final pressed =
        event.buttons == kSecondaryButton || event.kind == .invertedStylus;
    if (stylusButtonWasPressed != pressed) {
      stylusButtonWasPressed = pressed;
      widget.onStylusButtonChanged(pressed);
    }
  }

  void _listenerPointerUpEvent(PointerEvent event) {
    widget.updatePointerData(event.kind, null);
    if (stylusButtonWasPressed) {
      stylusButtonWasPressed = false;
      widget.onStylusButtonChanged(false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final screenSize = MediaQuery.sizeOf(context);

    return Stack(
      children: [
        Listener(
          onPointerDown: _listenerPointerEvent,
          onPointerMove: _listenerPointerEvent,
          onPointerUp: _listenerPointerUpEvent,
          onPointerHover: _listenerPointerHoverEvent,
          child: GestureDetector(
            child: LayoutBuilder(
              builder: (BuildContext context, BoxConstraints containerBounds) {
                this.containerBounds = containerBounds;

                return InteractiveCanvasViewer.builder(
                  minScale: zoomLockedValue ?? CanvasGestureDetector.kMinScale,
                  maxScale: zoomLockedValue ?? CanvasGestureDetector.kMaxScale,
                  panEnabled: !singleFingerPanLock,
                  panAxis: axisAlignedPanLock ? .aligned : .free,

                  // Smoother scrolling fling gesture than the default
                  interactionEndFrictionCoefficient: 0.1,

                  // we need a non-zero boundary margin so we can zoom out
                  // past the size of the page (for minScale < 1)
                  boundaryMargin: .symmetric(
                    vertical: 0,
                    horizontal: screenSize.width * 2,
                  ),

                  transformationController: widget._transformationController,

                  isDrawGesture: widget.isDrawGesture,
                  onInteractionEnd: widget.onInteractionEnd,
                  onInnerPanStart: _onInnerPanStart,
                  onInnerPanUpdate: _onInnerPanUpdate,
                  onLongPress: _onLongPress,
                  onLongPressUpdate: widget.onLongPressUpdate,
                  onTap: _onTap,
                  onDrawStart: widget.onDrawStart,
                  onDrawUpdate: widget.onDrawUpdate,
                  onDrawEnd: widget.onDrawEnd,

                  builder: (BuildContext context, Quad viewport) {
                    return _PagesBuilder(
                      pages: widget.pages,
                      pageBuilder: widget.pageBuilder,
                      placeholderPageBuilder: widget.placeholderPageBuilder,
                      boundingBox: _axisAlignedBoundingBox(viewport),
                      containerWidth: containerBounds.maxWidth,
                      twoPages: widget.twoPages,
                    );
                  },
                );
              },
            ),
          ),
        ),
        Positioned.fill(
          child: CanvasHud(
            transformationController: widget._transformationController,
            zoomLock: zoomLockedValue != null,
            setZoomLock: (bool zoomLock) => setState(() {
              zoomLockedValue = zoomLock
                  ? widget._transformationController.value.approxScale
                  : null;
              stows.lastZoomLock.value = zoomLock;
            }),
            resetZoom: zoomLockedValue != null ? null : resetZoom,
            singleFingerPanLock: singleFingerPanLock,
            setSingleFingerPanLock: (bool singleFingerPanLock) => setState(() {
              this.singleFingerPanLock = singleFingerPanLock;
              stows.lastSingleFingerPanLock.value = singleFingerPanLock;
            }),
            axisAlignedPanLock: axisAlignedPanLock,
            setAxisAlignedPanLock: (bool axisAlignedPanLock) => setState(() {
              this.axisAlignedPanLock = axisAlignedPanLock;
              stows.lastAxisAlignedPanLock.value = axisAlignedPanLock;
            }),
          ),
        ),
      ],
    );
  }

  @override
  void dispose() {
    _saveViewStateNow();
    _lifecycleListener.dispose();
    CanvasTransformCache.add(
      widget.filePath,
      widget._transformationController.value,
    );
    widget._transformationController.removeListener(onTransformChanged);
    widget._transformationController.dispose();
    _removeKeybindings();
    super.dispose();
  }

  /// Returns the axis aligned bounding box for the given Quad,
  /// which might not be axis aligned.
  /// From https://api.flutter.dev/flutter/widgets/InteractiveViewer/builder.html
  static Rect _axisAlignedBoundingBox(Quad quad) {
    final List<Vector3> points = [
      quad.point0,
      quad.point1,
      quad.point2,
      quad.point3,
    ];

    final left = points.map((point) => point.x).reduce(min);
    final right = points.map((point) => point.x).reduce(max);
    final top = points.map((point) => point.y).reduce(min);
    final bottom = points.map((point) => point.y).reduce(max);

    return .fromLTRB(left, top, right, bottom);
  }
}

class _PagesBuilder extends StatelessWidget {
  const new({
    required this.pages,
    required this.pageBuilder,
    required this.placeholderPageBuilder,
    required this.boundingBox,
    required this.containerWidth,
    required this.twoPages,
  });

  final List<EditorPage> pages;
  final Widget Function(BuildContext context, int pageIndex) pageBuilder;
  final Widget Function(BuildContext context, int pageIndex)
  placeholderPageBuilder;
  final Rect boundingBox;
  final double containerWidth;
  final bool twoPages;

  @override
  Widget build(BuildContext context) {
    const gap = SizedBox.square(dimension: Editor.gapBetweenPages);
    final pagesPerRow = twoPages ? 2 : 1;
    final children = <Widget>[gap, gap];

    double topOfRow = Editor.gapBetweenPages * 2;
    for (int rowStart = 0; rowStart < pages.length; rowStart += pagesPerRow) {
      final bottomOfRow =
          topOfRow +
          CanvasGestureDetector.getRowHeight(
            firstPageIndex: rowStart,
            pages: pages,
            screenWidth: containerWidth,
            twoPages: twoPages,
          );
      final isInViewport =
          boundingBox.bottom >= topOfRow && boundingBox.top <= bottomOfRow;

      Widget buildPage(int pageIndex) {
        final page = pages[pageIndex];
        final isFocused = page.quill.focusNode.hasFocus;
        page.isRendered = isFocused || isInViewport;
        return page.isRendered
            ? pageBuilder(context, pageIndex)
            : placeholderPageBuilder(context, pageIndex);
      }

      children
        ..add(
          twoPages
              ? SizedBox(
                  width: containerWidth,
                  child: Row(
                    crossAxisAlignment: .start,
                    children: [
                      Expanded(child: buildPage(rowStart)),
                      gap,
                      Expanded(
                        child: rowStart + 1 < pages.length
                            ? buildPage(rowStart + 1)
                            : const SizedBox.shrink(),
                      ),
                    ],
                  ),
                )
              : buildPage(rowStart),
        )
        ..add(gap);

      topOfRow = bottomOfRow + Editor.gapBetweenPages;
    }

    children.add(gap);
    return Column(children: children);
  }
}

class CanvasTransformCache {
  static const _maxCacheSize = 5;
  static final _cache = LinkedList<CanvasTransformCacheItem>();

  new _();

  static void add(String filePath, Matrix4 transform) {
    for (final entry in _cache) {
      if (entry.filePath != filePath) continue;
      entry.unlink();
      break;
    }
    _cache.add(CanvasTransformCacheItem(filePath, transform));

    if (_cache.length > _maxCacheSize) {
      _cache.first.unlink();
    }
  }

  static CanvasTransformCacheItem? get(String filePath) {
    try {
      return _cache.firstWhere((item) => item.filePath == filePath);
    } on StateError {
      return null;
    }
  }

  static void clear() {
    _cache.clear();
  }
}

@visibleForTesting
base class CanvasTransformCacheItem
    extends LinkedListEntry<CanvasTransformCacheItem> {
  final String filePath;
  final Matrix4 transform;

  new(this.filePath, this.transform);
}

double _inverseLerp(num value, {required num min, required num max}) {
  assert(max >= min, 'Max ($max) must be >= min ($min)');
  assert(
    value >= min && value <= max,
    'Value ($value) must be between $min and $max',
  );
  return (value - min) / (max - min);
}
