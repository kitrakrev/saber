import 'package:material_ui/material_ui.dart';
import 'package:saber/i18n/strings.g.dart';

/// What can be done with the selected text of a PDF.
class TextSelectionBar extends StatelessWidget {
  const new({
    super.key,
    required this.text,
    required this.highlight,
    required this.lookUp,
    required this.copy,
    required this.showPageOptions,
    required this.close,
  });

  final String text;

  /// This is null if the note is read-only.
  final VoidCallback? highlight;
  final VoidCallback lookUp;
  final VoidCallback copy;
  final VoidCallback? showPageOptions;
  final VoidCallback close;

  @override
  Widget build(BuildContext context) => Card(
    elevation: 4,
    margin: const .all(12),
    child: Padding(
      padding: const .all(8),
      child: Column(
        mainAxisSize: .min,
        children: [
          Padding(
            padding: const .symmetric(horizontal: 8),
            child: Text(
              text,
              maxLines: 1,
              overflow: .ellipsis,
              style: TextTheme.of(context).bodyMedium,
            ),
          ),
          Wrap(
            alignment: .center,
            crossAxisAlignment: .center,
            children: [
              TextButton.icon(
                onPressed: highlight,
                icon: const Icon(Icons.border_color),
                label: Text(t.editor.textSelection.highlight),
              ),
              TextButton.icon(
                onPressed: lookUp,
                icon: const Icon(Icons.menu_book),
                label: Text(t.editor.textSelection.lookUp),
              ),
              TextButton.icon(
                onPressed: copy,
                icon: const Icon(Icons.content_copy),
                label: Text(t.editor.textSelection.copy),
              ),
              if (showPageOptions != null)
                IconButton(
                  onPressed: showPageOptions,
                  tooltip: t.editor.textSelection.pageOptions,
                  icon: const Icon(Icons.more_horiz),
                ),
              IconButton(
                onPressed: close,
                tooltip: t.editor.textSelection.close,
                icon: const Icon(Icons.close),
              ),
            ],
          ),
        ],
      ),
    ),
  );
}
