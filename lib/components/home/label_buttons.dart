import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:material_ui/material_ui.dart';
import 'package:saber/components/theming/adaptive_alert_dialog.dart';
import 'package:saber/data/note_labels.dart';
import 'package:saber/i18n/strings.g.dart';

class FavoriteNoteButton extends StatelessWidget {
  const new({super.key, required this.files, required this.unselectNotes});

  final List<String> files;
  final VoidCallback unselectNotes;

  @override
  Widget build(BuildContext context) {
    final allAreFavorites = files.every(NoteLabels.isFavorite);
    return IconButton(
      padding: .zero,
      tooltip: allAreFavorites
          ? t.home.labels.removeFavorite
          : t.home.labels.addFavorite,
      icon: Icon(allAreFavorites ? Icons.star : Icons.star_border),
      onPressed: () {
        NoteLabels.setFavorite(files, !allAreFavorites);
        unselectNotes();
      },
    );
  }
}

class TagNoteButton extends StatelessWidget {
  const new({super.key, required this.files, required this.unselectNotes});

  final List<String> files;
  final VoidCallback unselectNotes;

  @override
  Widget build(BuildContext context) => IconButton(
    padding: .zero,
    tooltip: t.home.labels.tags,
    icon: const Icon(Icons.sell_outlined),
    onPressed: () async {
      final saved = await showDialog<bool>(
        context: context,
        builder: (context) => _TagsDialog(files: files),
      );
      if (saved ?? false) unselectNotes();
    },
  );
}

class _TagsDialog extends StatefulWidget {
  const new({required this.files});

  final List<String> files;

  @override
  State<_TagsDialog> createState() => _TagsDialogState();
}

class _TagsDialogState extends State<_TagsDialog> {
  late final List<String> tags = NoteLabels.allTags;

  /// Whether each tag should be added or removed.
  /// Tags that the user hasn't touched aren't in here.
  final changes = <String, bool>{};

  final controller = TextEditingController();

  @override
  void dispose() {
    controller.dispose();
    super.dispose();
  }

  bool _isSelected(String tag) =>
      changes[tag] ??
      widget.files.every((file) => NoteLabels.tagsOf(file).contains(tag));

  void _addTypedTag() {
    final tag = NoteLabels.normalizeTag(controller.text, existing: tags);
    controller.clear();
    if (tag == null) return;
    setState(() {
      if (!tags.contains(tag)) tags.add(tag);
      changes[tag] = true;
    });
  }

  void _save() {
    _addTypedTag();
    NoteLabels.changeTags(
      widget.files,
      add: {
        for (final MapEntry(key: tag, value: add) in changes.entries)
          if (add) tag,
      },
      remove: {
        for (final MapEntry(key: tag, value: add) in changes.entries)
          if (!add) tag,
      },
    );
    Navigator.of(context).pop(true);
  }

  @override
  Widget build(BuildContext context) => AdaptiveAlertDialog(
    title: Text(t.home.labels.tags),
    content: Material(
      type: .transparency,
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: .min,
          crossAxisAlignment: .start,
          children: [
            Wrap(
              spacing: 8,
              children: [
                for (final tag in tags)
                  FilterChip(
                    label: Text(tag),
                    selected: _isSelected(tag),
                    onSelected: (selected) =>
                        setState(() => changes[tag] = selected),
                  ),
              ],
            ),
            TextField(
              controller: controller,
              maxLength: NoteLabels.maxTagLength,
              textInputAction: .done,
              onEditingComplete: _addTypedTag,
              decoration: InputDecoration(
                labelText: t.home.labels.newTag,
                counterText: '',
                suffixIcon: IconButton(
                  tooltip: t.home.labels.newTag,
                  icon: const Icon(Icons.add),
                  onPressed: _addTypedTag,
                ),
              ),
            ),
          ],
        ),
      ),
    ),
    actions: [
      CupertinoDialogAction(
        onPressed: () => Navigator.of(context).pop(false),
        child: Text(t.common.cancel),
      ),
      CupertinoDialogAction(
        isDefaultAction: true,
        onPressed: _save,
        child: Text(t.home.labels.save),
      ),
    ],
  );
}

/// Lets the user show only their favorites or notes with certain tags.
class LabelFilter extends StatelessWidget {
  const new({
    super.key,
    required this.favorite,
    required this.tags,
    required this.onChanged,
  });

  final bool favorite;
  final Set<String> tags;
  final void Function({required bool favorite, required Set<String> tags})
  onChanged;

  @override
  Widget build(BuildContext context) => SingleChildScrollView(
    scrollDirection: .horizontal,
    padding: const .symmetric(horizontal: 16),
    child: Row(
      spacing: 8,
      children: [
        if (favorite || NoteLabels.hasFavorites)
          FilterChip(
            avatar: const Icon(Icons.star),
            showCheckmark: false,
            label: Text(t.home.labels.favorites),
            selected: favorite,
            onSelected: (selected) => onChanged(favorite: selected, tags: tags),
          ),
        for (final tag in {...NoteLabels.allTags, ...tags})
          FilterChip(
            showCheckmark: false,
            label: Text('#$tag'),
            selected: tags.contains(tag),
            onSelected: (selected) => onChanged(
              favorite: favorite,
              tags: selected ? {...tags, tag} : tags.difference({tag}),
            ),
          ),
      ],
    ),
  );
}
