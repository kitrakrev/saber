import 'package:flutter/scheduler.dart';
import 'package:material_ui/material_ui.dart';
import 'package:saber/i18n/strings.g.dart';

/// Shows the current page number, e.g. `3 / 10`.
class PageNumberButton extends StatefulWidget {
  const new({
    super.key,
    required this.scrollListenable,
    required this.getLabel,
    required this.onPressed,
  });

  /// Notifies us when the current page may have changed.
  final Listenable scrollListenable;
  final String Function() getLabel;
  final VoidCallback onPressed;

  @override
  State<PageNumberButton> createState() => _PageNumberButtonState();
}

class _PageNumberButtonState extends State<PageNumberButton> {
  late String _label = widget.getLabel();

  @override
  void initState() {
    super.initState();
    widget.scrollListenable.addListener(_onScroll);
  }

  @override
  void didUpdateWidget(PageNumberButton oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.scrollListenable != oldWidget.scrollListenable) {
      oldWidget.scrollListenable.removeListener(_onScroll);
      widget.scrollListenable.addListener(_onScroll);
    }
    _label = widget.getLabel();
  }

  @override
  void dispose() {
    widget.scrollListenable.removeListener(_onScroll);
    super.dispose();
  }

  void _onScroll() {
    if (SchedulerBinding.instance.schedulerPhase == .persistentCallbacks) {
      // The note scrolls to its last position while it's being built
      SchedulerBinding.instance.addPostFrameCallback((_) => _updateLabel());
    } else {
      _updateLabel();
    }
  }

  void _updateLabel() {
    if (!mounted) return;
    final label = widget.getLabel();
    if (label != _label) setState(() => _label = label);
  }

  @override
  Widget build(BuildContext context) => Tooltip(
    message: t.editor.bookmarks.goToPage,
    child: TextButton(onPressed: widget.onPressed, child: Text(_label)),
  );
}
