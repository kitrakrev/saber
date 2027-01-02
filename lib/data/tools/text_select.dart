import 'package:saber/data/tools/_tool.dart';
import 'package:sbn/tool_id.dart';

/// Selects the text of a PDF, to highlight it or look it up.
class TextSelect extends Tool {
  const new _();

  static const currentTextSelect = TextSelect._();

  @override
  ToolId get toolId => .textSelect;
}
