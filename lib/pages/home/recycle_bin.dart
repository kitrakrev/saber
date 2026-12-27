import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:material_ui/material_ui.dart';
import 'package:saber/components/theming/adaptive_alert_dialog.dart';
import 'package:saber/components/theming/adaptive_icon.dart';
import 'package:saber/data/file_manager/recycle_bin.dart';
import 'package:saber/i18n/strings.g.dart';

class const RecycleBinButton({super.key}) extends StatelessWidget {
  @override
  Widget build(BuildContext context) => IconButton(
    tooltip: t.home.recycleBin.recycleBin,
    padding: const .all(4),
    constraints: const BoxConstraints(
      minWidth: kMinInteractiveDimension,
      minHeight: kMinInteractiveDimension,
    ),
    icon: const AdaptiveIcon(
      icon: Icons.delete_outline,
      cupertinoIcon: CupertinoIcons.trash,
    ),
    onPressed: () => Navigator.of(
      context,
      rootNavigator: true,
    ).push(MaterialPageRoute(builder: (context) => const RecycleBinPage())),
  );
}

class RecycleBinPage extends StatefulWidget {
  const new({super.key});

  @override
  State<RecycleBinPage> createState() => _RecycleBinPageState();
}

class _RecycleBinPageState extends State<RecycleBinPage> {
  /// This is null while loading.
  List<DeletedNote>? notes;

  @override
  void initState() {
    super.initState();
    RecycleBin.changes.addListener(_refresh);
    _refresh();
  }

  @override
  void dispose() {
    RecycleBin.changes.removeListener(_refresh);
    super.dispose();
  }

  Future<void> _refresh() async {
    final notes = await RecycleBin.list();
    if (mounted) setState(() => this.notes = notes);
  }

  Future<void> _confirmDelete(List<DeletedNote> notes) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AdaptiveAlertDialog(
        title: Text(
          notes.length == 1
              ? t.home.deleteNoteDialog.deleteName(f: notes.single.name)
              : t.home.deleteNoteDialog.deleteNotes(n: notes.length),
        ),
        content: Text(t.home.recycleBin.cannotBeUndone),
        actions: [
          CupertinoDialogAction(
            onPressed: () => Navigator.of(context).pop(false),
            child: Text(t.common.cancel),
          ),
          CupertinoDialogAction(
            isDestructiveAction: true,
            onPressed: () => Navigator.of(context).pop(true),
            child: Text(t.home.recycleBin.deleteForever),
          ),
        ],
      ),
    );
    if (confirmed ?? false) await RecycleBin.deleteForever(notes);
  }

  Widget _buildNote(DeletedNote note) => ListTile(
    leading: SizedBox(
      width: 40,
      height: 56,
      child: note.preview.existsSync()
          ? Image.file(note.preview, fit: .cover, alignment: .topCenter)
          : const Icon(Icons.description),
    ),
    title: Text(note.name, maxLines: 2, overflow: .ellipsis),
    subtitle: Text(
      [
        if (note.folder != '/') note.folder,
        t.home.recycleBin.daysLeft(n: note.daysLeft),
      ].join(' · '),
    ),
    trailing: Row(
      mainAxisSize: .min,
      children: [
        IconButton(
          tooltip: t.home.recycleBin.restore,
          icon: const Icon(Icons.restore),
          onPressed: () => RecycleBin.restore(note),
        ),
        IconButton(
          tooltip: t.home.recycleBin.deleteForever,
          icon: const Icon(Icons.delete_forever),
          onPressed: () => _confirmDelete([note]),
        ),
      ],
    ),
  );

  @override
  Widget build(BuildContext context) {
    final notes = this.notes;
    return Scaffold(
      appBar: AppBar(
        title: Text(t.home.recycleBin.recycleBin),
        actions: [
          if (notes != null && notes.isNotEmpty)
            TextButton(
              onPressed: () => _confirmDelete(notes),
              child: Text(t.home.recycleBin.emptyBin),
            ),
        ],
      ),
      body: SafeArea(
        child: notes == null
            ? const SizedBox.shrink()
            : notes.isEmpty
            ? Center(child: Text(t.home.recycleBin.noNotes))
            : ListView(children: [for (final note in notes) _buildNote(note)]),
      ),
    );
  }
}
