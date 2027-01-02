import 'dart:math';

import 'package:material_ui/material_ui.dart';
import 'package:pdfrx/pdfrx.dart';
import 'package:saber/components/canvas/_stroke.dart';
import 'package:saber/components/canvas/image/editor_image.dart';
import 'package:saber/data/editor/page.dart';
import 'package:saber/data/tools/highlighter.dart';

/// The text of a PDF that's shown on a page.
class PageText {
  @visibleForTesting
  new({required this.text, required this.charRects})
    : assert(text.length == charRects.length);

  final String text;

  /// Where each character of [text] is on the [EditorPage].
  final List<Rect> charRects;

  /// Loads the text of the PDF at [position] on the [page].
  /// Returns null if there's no PDF there, or if it doesn't have any text.
  static Future<PageText?> load(EditorPage page, Offset position) async {
    final pdf = findPdf(page, position);
    if (pdf == null) return null;

    final pdfPage = await pdf.loadPdfPage();
    if (pdfPage == null) return null;
    final pageText = await pdfPage.loadStructuredText();
    if (pageText.fullText.trim().isEmpty) return null;

    final isBackground = identical(pdf, page.backgroundImage);
    final bounds = isBackground ? Offset.zero & page.size : pdf.dstRect;
    final fitted = applyBoxFit(
      isBackground ? pdf.backgroundFit : .contain,
      pdfPage.size,
      bounds.size,
    );
    final pdfRect = fitted.source == pdfPage.size
        ? Alignment.center.inscribe(fitted.destination, bounds)
        : bounds;
    return PageText(
      text: pageText.fullText,
      charRects: [
        for (final rect in pageText.charRects)
          rect.toRectInDocument(page: pdfPage, pageRect: pdfRect),
      ],
    );
  }

  static PdfEditorImage? findPdf(EditorPage page, Offset position) {
    for (final image in page.images.reversed) {
      if (image is PdfEditorImage && image.dstRect.contains(position))
        return image;
    }
    final background = page.backgroundImage;
    return background is PdfEditorImage ? background : null;
  }

  /// The character at [position], or null if there isn't one nearby.
  int? charAt(Offset position, {double tolerance = 8}) {
    final index = nearestChar(position);
    if (index == null) return null;
    return charRects[index].inflate(tolerance).contains(position)
        ? index
        : null;
  }

  /// The character nearest to [position], preferring those on the same line.
  int? nearestChar(Offset position) {
    int? nearest;
    double nearestDistance = double.infinity;
    for (int i = 0; i < charRects.length; i++) {
      if (text[i].trim().isEmpty) continue;
      final rect = charRects[i];
      if (rect.isEmpty) continue;
      final dx = max(
        0.0,
        max(rect.left - position.dx, position.dx - rect.right),
      );
      final dy = max(
        0.0,
        max(rect.top - position.dy, position.dy - rect.bottom),
      );
      final distance = dx + dy * 20;
      if (distance < nearestDistance) {
        nearestDistance = distance;
        nearest = i;
      }
    }
    return nearest;
  }

  static final _wordChar = RegExp(r"[\p{L}\p{M}\p{N}'’\-]", unicode: true);

  /// The start and end of the word that includes the character at [index].
  (int start, int end) wordAt(int index) {
    if (!_wordChar.hasMatch(text[index])) return (index, index + 1);
    int start = index, end = index + 1;
    while (start > 0 && _wordChar.hasMatch(text[start - 1])) start--;
    while (end < text.length && _wordChar.hasMatch(text[end])) end++;
    return (start, end);
  }

  /// The area of the characters between [start] and [end], one per line.
  List<Rect> lineRects(int start, int end) {
    final lines = <Rect>[];
    for (int i = start; i < end; i++) {
      final rect = charRects[i];
      if (text[i].trim().isEmpty || rect.isEmpty) continue;

      if (lines.isNotEmpty) {
        final line = lines.last;
        final overlap = min(line.bottom, rect.bottom) - max(line.top, rect.top);
        final isSameLine =
            overlap > min(line.height, rect.height) / 2 &&
            // e.g. not in the next column
            rect.left >= line.left - rect.height &&
            rect.left <= line.right + rect.height * 3;
        if (isSameLine) {
          lines.last = line.expandToInclude(rect);
          continue;
        }
      }
      lines.add(rect);
    }
    return lines;
  }
}

/// Some text of a PDF that the user has selected.
class PageTextSelection {
  new({required this.page, required this.pageText, required int index}) {
    final (start, end) = pageText.wordAt(index);
    _anchorStart = this.start = start;
    _anchorEnd = this.end = end;
  }

  final EditorPage page;
  final PageText pageText;

  /// The word that was selected first.
  late final int _anchorStart, _anchorEnd;

  late int start, end;

  /// Selects all words between the first one and [position].
  void extendTo(Offset position) {
    final index = pageText.nearestChar(position);
    if (index == null) return;
    final (wordStart, wordEnd) = pageText.wordAt(index);
    start = min(_anchorStart, wordStart);
    end = max(_anchorEnd, wordEnd);
  }

  String get text => pageText.text
      .substring(start, end)
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim();

  List<Rect> get rects => pageText.lineRects(start, end);

  /// Highlighter strokes that cover the selected text.
  ///
  /// These are normal strokes, so they can also be erased, undone, exported...
  List<Stroke> toHighlight({required Color color, required int pageIndex}) => [
    for (final rect in rects)
      _highlight(rect, color: color, pageIndex: pageIndex),
  ];

  Stroke _highlight(Rect rect, {required Color color, required int pageIndex}) {
    final stroke = Stroke(
      color: color.withAlpha(Highlighter.alpha),
      pressureEnabled: false,
      options: .new(
        size: rect.height * 1.1,
        streamline: 0,
        simulatePressure: false,
        isComplete: true,
      ),
      pageIndex: pageIndex,
      page: page,
      toolId: .highlighter,
    );
    // The ends of the stroke are round, and go past its first and last points
    final inset = min(rect.height / 4, rect.width / 2);
    final end = Offset(rect.right - inset, rect.center.dy);
    return stroke
      ..addPoint(Offset(rect.left + inset, rect.center.dy))
      ..addPoint(end)
      ..addPoint(end);
  }
}
