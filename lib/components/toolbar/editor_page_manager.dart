import 'dart:math';

import 'package:cupertino_ui/cupertino_ui.dart' show CupertinoIcons;
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:saber/components/canvas/canvas_gesture_detector.dart';
import 'package:saber/components/canvas/canvas_preview.dart';
import 'package:saber/components/theming/adaptive_icon.dart';
import 'package:saber/components/theming/saber_theme.dart';
import 'package:saber/data/editor/editor_core_info.dart';
import 'package:saber/data/editor/page.dart';
import 'package:saber/data/prefs.dart';
import 'package:saber/i18n/strings.g.dart';

class EditorPageManager extends StatefulWidget {
  const new({
    super.key,
    required this.coreInfo,
    required this.currentPageIndex,
    required this.redrawAndSave,
    required this.insertPageAfter,
    required this.duplicatePage,
    required this.clearPage,
    required this.deletePage,
    required this.editBookmark,
    required this.transformationController,
  });

  final EditorCoreInfo coreInfo;
  final int? currentPageIndex;
  final VoidCallback redrawAndSave;

  final void Function(int, {bool isInfinite}) insertPageAfter;
  final void Function(int) duplicatePage;
  final void Function(int) clearPage;
  final void Function(int) deletePage;
  final Future<void> Function(EditorPage) editBookmark;

  final TransformationController transformationController;

  @override
  State<EditorPageManager> createState() => _EditorPageManagerState();
}

class _EditorPageManagerState extends State<EditorPageManager> {
  void scrollToPage(int pageIndex) => CanvasGestureDetector.scrollToPage(
    pageIndex: pageIndex,
    pages: widget.coreInfo.pages,
    screenWidth: MediaQuery.sizeOf(context).width,
    twoPages: stows.editorTwoPageView.value,
    transformationController: widget.transformationController,
  );

  /// Closes this dialog to show the page.
  void goToPage(int pageIndex) {
    scrollToPage(pageIndex);
    Navigator.pop(context);
  }

  /// Every page in the list is this tall,
  /// so that we can start at the current page.
  static const _itemExtent = 330.0;

  late final _scrollController = ScrollController(
    initialScrollOffset: max(0, widget.currentPageIndex ?? 0) * _itemExtent,
  );
  final _pageNumberController = TextEditingController();
  var _isPageNumberInvalid = false;
  var _showBookmarks = false;

  @override
  void dispose() {
    _scrollController.dispose();
    _pageNumberController.dispose();
    super.dispose();
  }

  void _submitPageNumber() {
    final pageNumber = int.tryParse(_pageNumberController.text);
    if (pageNumber == null ||
        pageNumber < 1 ||
        pageNumber > widget.coreInfo.pages.length) {
      setState(() => _isPageNumberInvalid = true);
      return;
    }
    goToPage(pageNumber - 1);
  }

  @override
  Widget build(BuildContext context) {
    final platform = Theme.of(context).platform;
    final cupertino = platform.isCupertino;
    return SizedBox(
      width: cupertino ? null : 300,
      height: cupertino ? 600 : null,
      child: Column(
        children: [
          TextField(
            controller: _pageNumberController,
            keyboardType: .number,
            inputFormatters: [FilteringTextInputFormatter.digitsOnly],
            textInputAction: .go,
            decoration: InputDecoration(
              labelText: t.editor.bookmarks.goToPage,
              hintText: '${(widget.currentPageIndex ?? 0) + 1}',
              errorText: _isPageNumberInvalid
                  ? t.editor.bookmarks.invalidPage(
                      totalPages: widget.coreInfo.pages.length,
                    )
                  : null,
              suffixText: '/ ${widget.coreInfo.pages.length}',
              suffixIcon: IconButton(
                tooltip: t.editor.bookmarks.goToPage,
                icon: const Icon(Icons.arrow_forward),
                onPressed: _submitPageNumber,
              ),
            ),
            onSubmitted: (_) => _submitPageNumber(),
          ),
          const SizedBox(height: 12),
          SegmentedButton(
            showSelectedIcon: false,
            segments: [
              ButtonSegment(
                value: false,
                label: Text(t.editor.bookmarks.pages),
              ),
              ButtonSegment(
                value: true,
                label: Text(t.editor.bookmarks.bookmarks),
              ),
            ],
            selected: {_showBookmarks},
            onSelectionChanged: (selected) =>
                setState(() => _showBookmarks = selected.single),
          ),
          const SizedBox(height: 8),
          Expanded(
            child: _showBookmarks ? _buildBookmarks() : _buildPages(cupertino),
          ),
        ],
      ),
    );
  }

  Widget _buildBookmarks() {
    final pages = widget.coreInfo.pages;
    final currentPageIndex = widget.currentPageIndex;
    final currentPage =
        currentPageIndex != null && currentPageIndex < pages.length
        ? pages[currentPageIndex]
        : null;
    final bookmarks = [
      for (final (pageIndex, page) in pages.indexed)
        if (page.bookmark != null) (pageIndex, page),
    ];

    Future<void> edit(EditorPage page) async {
      await widget.editBookmark(page);
      if (mounted) setState(() {});
    }

    return Column(
      children: [
        if (currentPage != null &&
            currentPage.bookmark == null &&
            !widget.coreInfo.readOnly)
          ListTile(
            leading: const Icon(Icons.bookmark_add_outlined),
            title: Text(t.editor.menu.addBookmark),
            subtitle: Text(
              t.editor.bookmarks.page(page: currentPageIndex! + 1),
            ),
            onTap: () => edit(currentPage),
          ),
        Expanded(
          child: bookmarks.isEmpty
              ? Center(
                  child: Text(t.editor.bookmarks.empty, textAlign: .center),
                )
              : ListView.builder(
                  itemCount: bookmarks.length,
                  itemBuilder: (context, i) {
                    final (pageIndex, page) = bookmarks[i];
                    final pageLabel = t.editor.bookmarks.page(
                      page: pageIndex + 1,
                    );
                    final name = [
                      page.bookmark!,
                      page.title ?? '',
                    ].where((name) => name.isNotEmpty).firstOrNull;
                    return ListTile(
                      leading: const Icon(Icons.bookmark),
                      title: Text(name ?? pageLabel),
                      subtitle: name == null ? null : Text(pageLabel),
                      onTap: () => goToPage(pageIndex),
                      trailing: widget.coreInfo.readOnly
                          ? null
                          : IconButton(
                              tooltip: t.editor.menu.editBookmark,
                              icon: const Icon(Icons.edit),
                              onPressed: () => edit(page),
                            ),
                    );
                  },
                ),
        ),
      ],
    );
  }

  Widget _buildPages(bool cupertino) => ReorderableListView.builder(
    scrollController: _scrollController,
    itemExtent: _itemExtent,
    buildDefaultDragHandles: false,
    itemCount: widget.coreInfo.pages.length,
    itemBuilder: (context, pageIndex) {
      final isEmptyLastPage =
          pageIndex == widget.coreInfo.pages.length - 1 &&
          widget.coreInfo.pages[pageIndex].isEmpty &&
          !widget.coreInfo.pages[pageIndex].isInfinite;
      return InkWell(
        key: ValueKey(pageIndex),
        onTap: () => goToPage(pageIndex),
        child: Padding(
          padding: const .all(8),
          child: Column(
            children: [
              Row(
                mainAxisAlignment: .spaceAround,
                children: [
                  Flexible(
                    child: Text(
                      [
                        '${pageIndex + 1} / ${widget.coreInfo.pages.length}',
                        ?widget.coreInfo.pages[pageIndex].title,
                      ].join('\n').trim(),
                      textAlign: .center,
                      maxLines: 6,
                      overflow: .ellipsis,
                    ),
                  ),
                  ConstrainedBox(
                    constraints: BoxConstraints(
                      maxWidth: cupertino ? 100 : 150,
                      maxHeight: 250,
                    ),
                    child: FittedBox(
                      child: CanvasPreview(
                        pageIndex: pageIndex,
                        height: null,
                        coreInfo: widget.coreInfo,
                      ),
                    ),
                  ),
                  MouseRegion(
                    cursor: SystemMouseCursors.resizeUpDown,
                    child: ReorderableDragStartListener(
                      index: pageIndex,
                      child: const Padding(
                        padding: .all(8),
                        child: Icon(Icons.drag_handle),
                      ),
                    ),
                  ),
                ],
              ),
              Row(
                mainAxisAlignment: .center,
                children: [
                  for (final isInfinite in const [false, true])
                    IconButton(
                      tooltip: isInfinite
                          ? t.editor.menu.insertInfinitePage
                          : t.editor.menu.insertPage,
                      icon: AdaptiveIcon(
                        icon: isInfinite
                            ? Icons.all_inclusive
                            : Icons.insert_page_break,
                        cupertinoIcon: isInfinite
                            ? CupertinoIcons.infinite
                            : CupertinoIcons.add,
                      ),
                      onPressed: () => setState(() {
                        widget.insertPageAfter(
                          pageIndex,
                          isInfinite: isInfinite,
                        );
                        scrollToPage(pageIndex + 1);
                      }),
                    ),
                  IconButton(
                    tooltip: t.editor.menu.duplicatePage,
                    icon: const AdaptiveIcon(
                      icon: Icons.content_copy,
                      cupertinoIcon: CupertinoIcons.doc_on_clipboard,
                    ),
                    onPressed: () => setState(() {
                      widget.duplicatePage(pageIndex);
                      scrollToPage(pageIndex + 1);
                    }),
                  ),
                  IconButton(
                    tooltip: t.editor.menu.clearPage(
                      page: pageIndex + 1,
                      totalPages: widget.coreInfo.pages.length,
                    ),
                    icon: const Icon(Icons.cleaning_services),
                    onPressed: isEmptyLastPage
                        ? null
                        : () => setState(() {
                            widget.clearPage(pageIndex);
                            scrollToPage(pageIndex);
                          }),
                  ),
                  IconButton(
                    tooltip: t.editor.menu.deletePage,
                    icon: const AdaptiveIcon(
                      icon: Icons.delete,
                      cupertinoIcon: CupertinoIcons.delete,
                    ),
                    onPressed: isEmptyLastPage
                        ? null
                        : () => setState(() {
                            widget.deletePage(pageIndex);
                            scrollToPage(pageIndex);
                          }),
                  ),
                ],
              ),
            ],
          ),
        ),
      );
    },
    onReorderItem: (oldIndex, newIndex) {
      if (oldIndex == newIndex) return;
      widget.coreInfo.pages.insert(
        newIndex,
        widget.coreInfo.pages.removeAt(oldIndex),
      );

      // reassign pageIndex of pages' strokes and images
      for (int i = 0; i < widget.coreInfo.pages.length; i++) {
        final page = widget.coreInfo.pages[i];
        page.updatePageIndex(i);
      }

      widget.redrawAndSave();
    },
  );
}
