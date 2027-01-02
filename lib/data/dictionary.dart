import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// The meanings of a word when used as a [partOfSpeech].
class const DictionaryEntry({
  required final String word,

  /// `n`, `v`, `a` or `r`, for noun, verb, adjective or adverb.
  required final String partOfSpeech,

  /// The most common meaning comes first.
  required final List<String> definitions,
});

/// An offline English dictionary, built from WordNet
/// with `scripts/build_dictionary.py`.
///
/// It contains one entry per line, sorted by the bytes of the word.
class Dictionary {
  @visibleForTesting
  new(this._data);

  final Uint8List _data;

  static const assetPath = 'assets/dictionary/wordnet.bin';

  static Future<Dictionary>? _instance;

  /// Loads the dictionary the first time it's needed.
  static Future<Dictionary> load() => _instance ??= _load().onError((e, st) {
    _instance = null;
    Error.throwWithStackTrace(e!, st);
  });

  static Future<Dictionary> _load() async {
    final asset = await rootBundle.load(assetPath);
    final compressed = asset.buffer.asUint8List(
      asset.offsetInBytes,
      asset.lengthInBytes,
    );
    return Dictionary(await compute(_decompress, compressed));
  }

  static Uint8List _decompress(Uint8List bytes) {
    final data = gzip.decode(bytes);
    return data is Uint8List ? data : .fromList(data);
  }

  static final _edges = RegExp(
    r'^[^\p{L}\p{N}]+|[^\p{L}\p{N}]+$',
    unicode: true,
  );

  /// Removes the punctuation around a word, and any line breaks within it.
  static String normalize(String text) => text
      .replaceAll(RegExp('[’‘]'), "'")
      .replaceAll(RegExp(r'\s+'), ' ')
      .replaceAll(_edges, '')
      .toLowerCase();

  /// Finds the meanings of [text], or of its base form,
  /// e.g. "run" for "running".
  List<DictionaryEntry> lookUp(String text) {
    final word = normalize(text);
    if (word.isEmpty) return const [];

    final entries = <DictionaryEntry>[];
    final seen = <(String, String)>{};
    void add(String candidate, [String? partOfSpeech]) {
      for (final line in _find(candidate)) {
        if (line[1] == '=') {
          for (final base in line.skip(2)) {
            if (base != candidate) add(base, partOfSpeech);
          }
        } else if ((partOfSpeech == null || partOfSpeech == line[1]) &&
            seen.add((candidate, line[1]))) {
          entries.add(
            DictionaryEntry(
              word: candidate,
              partOfSpeech: line[1],
              definitions: line.sublist(2),
            ),
          );
        }
      }
    }

    add(word);
    if (word.endsWith("'s")) add(word.substring(0, word.length - 2));
    for (final (suffix, ending, partOfSpeech) in _suffixes) {
      if (word.length <= suffix.length + 1 || !word.endsWith(suffix)) continue;
      final stem = word.substring(0, word.length - suffix.length);
      add(stem + ending, partOfSpeech);
      // e.g. "stopped" -> "stop"
      if (partOfSpeech != 'n' &&
          ending.isEmpty &&
          suffix != 's' &&
          stem.length > 2 &&
          stem[stem.length - 1] == stem[stem.length - 2])
        add(stem.substring(0, stem.length - 1), partOfSpeech);
    }
    if (entries.isEmpty && word.contains('-')) {
      add(word.replaceAll('-', ' '));
      add(word.replaceAll('-', ''));
    }
    if (entries.isEmpty && word.endsWith('ly')) {
      // e.g. "delightedly" -> "delighted"
      add(word.substring(0, word.length - 2), 'a');
    }
    return entries;
  }

  /// (suffix, replacement, part of speech), from WordNet's "morphy".
  static const _suffixes = [
    ('s', '', 'n'),
    ('ses', 's', 'n'),
    ('xes', 'x', 'n'),
    ('zes', 'z', 'n'),
    ('ches', 'ch', 'n'),
    ('shes', 'sh', 'n'),
    ('men', 'man', 'n'),
    ('ies', 'y', 'n'),
    ('s', '', 'v'),
    ('ies', 'y', 'v'),
    ('es', 'e', 'v'),
    ('es', '', 'v'),
    ('ed', 'e', 'v'),
    ('ed', '', 'v'),
    ('ied', 'y', 'v'),
    ('ing', 'e', 'v'),
    ('ing', '', 'v'),
    ('er', '', 'a'),
    ('est', '', 'a'),
    ('er', 'e', 'a'),
    ('est', 'e', 'a'),
    ('ier', 'y', 'a'),
    ('iest', 'y', 'a'),
  ];

  static const _newline = 0x0A, _tab = 0x09;

  /// All lines for exactly this [word], split into their columns.
  List<List<String>> _find(String word) {
    final key = utf8.encode(word);

    // Find the first line that isn't before the word
    int low = 0, high = _data.length;
    while (low < high) {
      final middle = _startOfLine((low + high) >> 1);
      if (_compare(middle, key) < 0) {
        low = _endOfLine(middle) + 1;
      } else {
        high = middle;
      }
    }

    final lines = <List<String>>[];
    while (low < _data.length && _compare(low, key) == 0) {
      final end = _endOfLine(low);
      lines.add(
        utf8.decode(Uint8List.sublistView(_data, low, end)).split('\t'),
      );
      low = end + 1;
    }
    return lines;
  }

  int _startOfLine(int i) {
    while (i > 0 && _data[i - 1] != _newline) i--;
    return i;
  }

  int _endOfLine(int i) {
    while (i < _data.length && _data[i] != _newline) i++;
    return i;
  }

  /// Compares the word at the start of a line with [key].
  int _compare(int lineStart, List<int> key) {
    for (int i = 0; ; i++) {
      final at = lineStart + i;
      final isEnd = at >= _data.length || _data[at] == _tab;
      if (i == key.length) return isEnd ? 0 : 1;
      if (isEnd) return -1;
      final difference = _data[at] - key[i];
      if (difference != 0) return difference;
    }
  }
}
