import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:material_ui/material_ui.dart';
import 'package:saber/components/theming/adaptive_alert_dialog.dart';
import 'package:saber/data/file_manager/recycle_bin.dart';
import 'package:saber/i18n/strings.g.dart';

class DeleteNoteButton extends StatelessWidget {
  const new({
    super.key,
    required this.filesToDelete,
    required this.unselectNotes,
  });

  final List<String> filesToDelete;
  final void Function() unselectNotes;

  @override
  Widget build(BuildContext context) {
    return IconButton(
      padding: EdgeInsets.zero,
      tooltip: t.home.deleteNote,
      onPressed: () async {
        await showDialog(
          context: context,
          builder: (context) => _DeleteNoteDialog(
            filesToDelete: filesToDelete,
            unselectNotes: unselectNotes,
          ),
        );
      },
      icon: const Icon(Icons.delete),
    );
  }
}

class _DeleteNoteDialog extends StatelessWidget {
  const new({required this.filesToDelete, required this.unselectNotes});

  final List<String> filesToDelete;
  final void Function() unselectNotes;

  @override
  Widget build(BuildContext context) {
    return AdaptiveAlertDialog(
      title: filesToDelete.length < 5
          ? Text(
              t.home.deleteNoteDialog.deleteName(f: filesToDelete.join(', ')),
            )
          : Text(t.home.deleteNoteDialog.deleteNotes(n: filesToDelete.length)),
      content: Text(
        t.home.recycleBin.explanation(days: RecycleBin.keepFor.inDays),
      ),
      actions: [
        CupertinoDialogAction(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(t.common.cancel),
        ),
        CupertinoDialogAction(
          onPressed: () async {
            for (final filePath in filesToDelete.toList()) {
              await RecycleBin.addNote(filePath);
            }
            if (context.mounted) Navigator.of(context).pop();
            unselectNotes();
          },
          isDestructiveAction: true,
          child: Text(t.home.deleteNoteDialog.delete),
        ),
      ],
    );
  }
}
