import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:saber/data/dictionary.dart';

void main() {
  late final Dictionary dictionary;
  setUpAll(() {
    final bytes = File(Dictionary.assetPath).readAsBytesSync();
    dictionary = Dictionary(.fromList(gzip.decode(bytes)));
  });

  List<String> words(String text) =>
      dictionary.lookUp(text).map((entry) => entry.word).toList();

  test('Finds words regardless of case and punctuation', () {
    final entries = dictionary.lookUp('‘Sabbatical,’');
    expect(entries.map((entry) => entry.partOfSpeech), containsAll(['n', 'a']));
    expect(
      entries.firstWhere((entry) => entry.partOfSpeech == 'n').definitions,
      contains(contains('seventh year')),
    );
    expect(words('gall\r\nbladder'), contains('gall bladder'));
  });

  test('Finds the base form of a word', () {
    expect(words('ran'), contains('run'));
    expect(words('mice'), contains('mouse'));
    expect(words('exploring'), contains('explore'));
    expect(words('stopped'), contains('stop'));
    expect(words('libraries'), contains('library'));
    expect(words('happiest'), contains('happy'));
    expect(words('Nora’s dog’s'), isEmpty);
    expect(words('philosopher’s'), contains('philosopher'));
  });

  test('Finds every word, including the first and last', () {
    final lines = String.fromCharCodes(
      gzip.decode(File(Dictionary.assetPath).readAsBytesSync()),
    ).trim().split('\n');
    final checked = [
      lines.first,
      lines.last,
      for (int i = 0; i < lines.length; i += 997) lines[i],
    ].map((line) => line.split('\t').first);
    final letters = RegExp(r'^[a-z][a-z ]*[a-z]$');
    for (final word in checked.where(letters.hasMatch))
      expect(words(word), isNotEmpty, reason: word);
  });

  test('Returns nothing for unknown words', () {
    expect(words('qwertyzxcv'), isEmpty);
    expect(words('…'), isEmpty);
    expect(words(''), isEmpty);
  });
}
