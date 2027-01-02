import 'package:material_ui/material_ui.dart';
import 'package:saber/i18n/strings.g.dart';

/// Asks for the name of a bookmark or the title of a page.
///
/// Returns null if this was cancelled.
/// Otherwise, `text` is null if the "Remove" button was pressed.
Future<({String? text})?> showPageTextDialog(
  BuildContext context, {
  required String title,
  required String label,
  required String initialText,
  bool canRemove = false,
}) => showDialog(
  context: context,
  builder: (context) => _PageTextDialog(
    title: title,
    label: label,
    initialText: initialText,
    canRemove: canRemove,
  ),
);

class _PageTextDialog extends StatefulWidget {
  const new({
    required this.title,
    required this.label,
    required this.initialText,
    required this.canRemove,
  });

  final String title, label, initialText;
  final bool canRemove;

  @override
  State<_PageTextDialog> createState() => _PageTextDialogState();
}

class _PageTextDialogState extends State<_PageTextDialog> {
  late final _controller = TextEditingController(text: widget.initialText);

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _save() => Navigator.pop(context, (text: _controller.text.trim()));

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(widget.title),
    content: TextField(
      controller: _controller,
      autofocus: true,
      textCapitalization: .sentences,
      textInputAction: .done,
      decoration: InputDecoration(labelText: widget.label),
      onSubmitted: (_) => _save(),
    ),
    actions: [
      if (widget.canRemove)
        TextButton(
          onPressed: () => Navigator.pop(context, (text: null)),
          child: Text(t.editor.bookmarks.remove),
        ),
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: Text(t.editor.bookmarks.cancel),
      ),
      TextButton(onPressed: _save, child: Text(t.editor.bookmarks.save)),
    ],
  );
}
