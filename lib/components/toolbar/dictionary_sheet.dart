import 'package:logging/logging.dart';
import 'package:material_ui/material_ui.dart';
import 'package:saber/data/dictionary.dart';
import 'package:saber/i18n/strings.g.dart';
import 'package:url_launcher/url_launcher.dart';

/// Shows the meaning of [word], and lets the user look up other words.
Future<void> showDictionary(BuildContext context, {String word = ''}) =>
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      constraints: const BoxConstraints(maxWidth: 600),
      builder: (context) => Padding(
        padding: .only(bottom: MediaQuery.viewInsetsOf(context).bottom),
        child: DictionarySheet(word: word),
      ),
    );

class DictionarySheet extends StatefulWidget {
  const new({super.key, required this.word});

  final String word;

  @override
  State<DictionarySheet> createState() => _DictionarySheetState();
}

class _DictionarySheetState extends State<DictionarySheet> {
  static final log = Logger('DictionarySheet');

  late final _controller = TextEditingController(
    text: Dictionary.normalize(widget.word),
  );
  late final Future<Dictionary> _dictionary = Dictionary.load();

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Future<void> _searchWeb() async {
    final url = Uri.https('www.google.com', '/search', {
      'q': 'define ${_controller.text.trim()}',
    });
    if (!await launchUrl(url, mode: .externalApplication))
      log.warning('Could not open the browser');
  }

  @override
  Widget build(BuildContext context) => SizedBox(
    height: MediaQuery.sizeOf(context).height * 0.45,
    child: ListenableBuilder(
      listenable: _controller,
      builder: (context, _) {
        final hasWord = _controller.text.trim().isNotEmpty;
        return Column(
          children: [
            Padding(
              padding: const .symmetric(horizontal: 16),
              child: TextField(
                controller: _controller,
                autofocus: widget.word.isEmpty,
                textInputAction: .search,
                decoration: InputDecoration(
                  hintText: t.editor.dictionary.hint,
                  prefixIcon: const Icon(Icons.search),
                ),
              ),
            ),
            Expanded(
              child: FutureBuilder(
                future: _dictionary,
                builder: (context, snapshot) {
                  if (snapshot.hasError) {
                    log.severe('Failed to load', snapshot.error);
                    return Center(child: Text(t.editor.dictionary.error));
                  }
                  final dictionary = snapshot.data;
                  if (dictionary == null)
                    return const Center(child: CircularProgressIndicator());
                  if (!hasWord) return const SizedBox.shrink();
                  return _Entries(dictionary.lookUp(_controller.text));
                },
              ),
            ),
            SafeArea(
              child: TextButton.icon(
                onPressed: hasWord ? _searchWeb : null,
                icon: const Icon(Icons.open_in_new),
                label: Text(t.editor.dictionary.searchWeb),
              ),
            ),
          ],
        );
      },
    ),
  );
}

class const _Entries(final List<DictionaryEntry> entries)
    extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    if (entries.isEmpty)
      return Center(child: Text(t.editor.dictionary.notFound));

    final textTheme = TextTheme.of(context);
    return ListView(
      padding: const .all(16),
      children: [
        for (final entry in entries) ...[
          Text.rich(
            TextSpan(
              text: entry.word,
              style: textTheme.titleLarge,
              children: [
                TextSpan(
                  text: '  ${_partOfSpeech(entry.partOfSpeech)}',
                  style: textTheme.bodyMedium?.copyWith(fontStyle: .italic),
                ),
              ],
            ),
          ),
          for (final (i, definition) in entry.definitions.indexed)
            Padding(
              padding: const .only(left: 8, top: 6),
              child: Text('${i + 1}.  $definition'),
            ),
          const SizedBox(height: 16),
        ],
      ],
    );
  }

  static String _partOfSpeech(String partOfSpeech) => switch (partOfSpeech) {
    'n' => t.editor.dictionary.noun,
    'v' => t.editor.dictionary.verb,
    'a' => t.editor.dictionary.adjective,
    _ => t.editor.dictionary.adverb,
  };
}
