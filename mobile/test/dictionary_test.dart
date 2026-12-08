import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:shelf_mobile/dictionary.dart';

void main() {
  test('normalizeLookupWord strips punctuation and takes first token', () {
    expect(normalizeLookupWord('  Candles? '), 'candles');
    expect(normalizeLookupWord('"Hello," said'), 'hello');
    expect(normalizeLookupWord('well-known'), 'well-known');
    expect(normalizeLookupWord('-edge-'), 'edge');
    expect(normalizeLookupWord(''), '');
    expect(normalizeLookupWord('…'), '');
  });

  test('normalizeLang maps common aliases', () {
    expect(normalizeLang(null), 'en');
    expect(normalizeLang('EN-US'), 'en');
    expect(normalizeLang('eng'), 'en');
    expect(normalizeLang('fra'), 'fr');
  });

  test('parseFreeDictionaryJson keeps capped senses', () {
    final decoded = jsonDecode('''
[
  {
    "word": "candle",
    "phonetic": "/ˈkændəl/",
    "meanings": [
      {
        "partOfSpeech": "noun",
        "definitions": [
          {"definition": "A stick of wax.", "example": "Light a candle."},
          {"definition": "A unit of luminous intensity."},
          {"definition": "d3"},
          {"definition": "d4"},
          {"definition": "d5"},
          {"definition": "d6"}
        ]
      }
    ]
  }
]
''');

    final entries = parseFreeDictionaryJson(decoded);
    expect(entries, hasLength(1));
    expect(entries.first.partOfSpeech, 'noun');
    expect(entries.first.definitions, hasLength(5));
    expect(entries.first.definitions.first.definition, 'A stick of wax.');
    expect(entries.first.definitions.first.example, 'Light a candle.');
    expect(phoneticFromFreeDictionaryJson(decoded), '/ˈkændəl/');
    expect(wordFromFreeDictionaryJson(decoded, 'fallback'), 'candle');
  });

  test('parseWiktionaryJson reads only the requested language', () {
    final decoded = jsonDecode('''
{
  "en": [
    {
      "partOfSpeech": "noun",
      "definitions": [
        {"definition": "A <i>holder</i>.", "examples": ["A brass candelabra."]}
      ]
    }
  ],
  "la": [
    {
      "partOfSpeech": "noun",
      "definitions": [{"definition": "Latin only"}]
    }
  ]
}
''');

    final en = parseWiktionaryJson(decoded, 'en');
    expect(en, hasLength(1));
    expect(en.first.definitions.single.definition, 'A holder.');
    expect(en.first.definitions.single.example, 'A brass candelabra.');
    expect(parseWiktionaryJson(decoded, 'fr'), isEmpty);
  });

  test('stripHtml removes tags', () {
    expect(stripHtml('A <b>bold</b> word'), 'A bold word');
  });
}
