import 'package:material_ui/material_ui.dart';
import 'package:saber/components/canvas/inner_canvas.dart';
import 'package:saber/data/editor/editor_core_info.dart';
import 'package:saber/data/editor/page.dart';
import 'package:saber/data/extensions/list_extensions.dart';
import 'package:saber/data/prefs.dart';

class CanvasPreview extends StatelessWidget implements PreferredSizeWidget {
  new({
    super.key,
    this.pageIndex = 0,
    required this.height,
    required this.coreInfo,
    this.contentTop = 0,
  });

  final int pageIndex;
  final double? height;
  final EditorCoreInfo coreInfo;

  /// Where in an infinite page to start the preview from.
  final double contentTop;

  late final pageSize =
      coreInfo.pages.getOrNull(pageIndex)?.size ?? EditorPage.defaultSize;
  @override
  late final preferredSize = Size(pageSize.width, height ?? pageSize.height);

  @override
  Widget build(BuildContext context) {
    if (contentTop <= 0) return _buildInnerCanvas(preferredSize.height);

    final fullHeight = contentTop + preferredSize.height;
    return SizedBox.fromSize(
      size: preferredSize,
      child: ClipRect(
        child: OverflowBox(
          alignment: Alignment.topLeft,
          minHeight: fullHeight,
          maxHeight: fullHeight,
          child: Transform.translate(
            offset: Offset(0, -contentTop),
            child: _buildInnerCanvas(fullHeight),
          ),
        ),
      ),
    );
  }

  Widget _buildInnerCanvas(double height) {
    return InnerCanvas(
      pageIndex: pageIndex,
      width: preferredSize.width,
      height: height,
      showPageIndicator: stows.printPageIndicators.value,
      coreInfo: coreInfo,
      currentStroke: null,
      currentStrokeDetectedShape: null,
      currentSelection: null,
      currentToolIsSelect: false,
      currentScale: double.maxFinite,
    );
  }
}
