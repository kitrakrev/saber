import 'dart:math';

import 'package:material_ui/material_ui.dart';
import 'package:saber/data/editor/page.dart';

/// A page-sized window onto the (taller) content of an infinite page.
class InfinitePageFrame extends StatelessWidget {
  const new({super.key, required this.page, required this.builder});

  final EditorPage page;

  /// Builds the page's content with the given height.
  final Widget Function(double contentHeight) builder;

  @override
  Widget build(BuildContext context) {
    return CustomPaint(
      foregroundPainter: _InfinitePageScrollbarPainter(
        page: page,
        color: ColorScheme.of(context).primary,
      ),
      child: ClipRect(
        child: ValueListenableBuilder(
          valueListenable: page.contentHeightNotifier,
          builder: (context, contentHeight, _) => ValueListenableBuilder(
            valueListenable: page.scrollNotifier,
            builder: (context, scroll, child) => OverflowBox(
              alignment: Alignment.topLeft,
              minHeight: contentHeight,
              maxHeight: contentHeight,
              child: Transform.translate(
                offset: Offset(0, -scroll),
                child: child,
              ),
            ),
            child: builder(contentHeight),
          ),
        ),
      ),
    );
  }
}

/// Outlines the page and shows how far it's scrolled,
/// so it can be told apart from a normal page.
class _InfinitePageScrollbarPainter extends CustomPainter {
  new({required this.page, required this.color})
    : super(
        repaint: Listenable.merge([
          page.scrollNotifier,
          page.contentHeightNotifier,
        ]),
      );

  final EditorPage page;
  final Color color;

  static const _thickness = 8.0;
  static const _padding = 6.0;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawRect(
      (Offset.zero & size).deflate(1.5),
      Paint()
        ..color = color.withValues(alpha: 0.4)
        ..style = .stroke
        ..strokeWidth = 3,
    );

    if (page.maxScroll <= 0) return;
    final trackHeight = size.height - _padding * 2;
    final thumbHeight = max(
      40.0,
      trackHeight * size.height / page.contentHeight,
    );
    final top =
        _padding +
        (trackHeight - thumbHeight) *
            (page.scrollNotifier.value / page.maxScroll).clamp(0.0, 1.0);
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromLTWH(
          size.width - _padding - _thickness,
          top,
          _thickness,
          thumbHeight,
        ),
        const Radius.circular(_thickness / 2),
      ),
      Paint()..color = color.withValues(alpha: 0.5),
    );
  }

  @override
  bool shouldRepaint(_InfinitePageScrollbarPainter oldDelegate) =>
      oldDelegate.page != page || oldDelegate.color != color;
}
