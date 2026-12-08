import 'dart:convert';
import 'dart:io';

/// One sense under a part of speech.
class DictionarySense {
  const DictionarySense({required this.definition, this.example});
  final String definition;
  final String? example;
}

/// Definitions grouped by part of speech.
class DictionaryEntry {
  const DictionaryEntry({
    required this.partOfSpeech,
    required this.definitions,
  });
  final String partOfSpeech;
  final List<DictionarySense> definitions;
}

/// In-reader dictionary result (online Free Dictionary / Wiktionary).
class DictionaryResult {
  const DictionaryResult({
    required this.word,
    required this.entries,
    required this.provider,
    this.phonetic,
  });
  final String word;
  final String? phonetic;
  final List<DictionaryEntry> entries;
  final String provider;
}

class DictionaryException implements Exception {
  DictionaryException(this.message);
  final String message;
  @override
  String toString() => message;
}

const _maxDefinitionsPerEntry = 5;

/// Pull a single lookup token from a selection (punctuation trimmed).
String normalizeLookupWord(String raw) {
  final trimmed = raw.trim();
  if (trimmed.isEmpty) return '';
  // Prefer the first contiguous word-like token so a dragged phrase still defines.
  final match = RegExp(r"[\p{L}\p{M}'’\-]+", unicode: true).firstMatch(trimmed);
  if (match == null) return '';
  // Drop hyphens left on the selection edges.
  return match
      .group(0)!
      .replaceAll('’', "'")
      .replaceAll(RegExp(r'^-+|-+$'), '')
      .toLowerCase();
}

String normalizeLang(String? lang) {
  if (lang == null || lang.trim().isEmpty) return 'en';
  final primary = lang.trim().toLowerCase().split(RegExp(r'[-_]')).first;
  const aliases = {
    'eng': 'en',
    'english': 'en',
    'fra': 'fr',
    'fre': 'fr',
    'french': 'fr',
    'deu': 'de',
    'ger': 'de',
    'german': 'de',
    'spa': 'es',
    'spanish': 'es',
  };
  return aliases[primary] ?? primary;
}

String stripHtml(String input) {
  return input
      .replaceAll(RegExp(r'<[^>]*>'), '')
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim();
}

List<DictionaryEntry> parseFreeDictionaryJson(Object? data) {
  if (data is! List || data.isEmpty) return const [];
  final first = data.first;
  if (first is! Map) return const [];
  final entry = Map<String, dynamic>.from(first);
  final meanings = entry['meanings'];
  if (meanings is! List) return const [];

  final out = <DictionaryEntry>[];
  for (final raw in meanings) {
    if (raw is! Map) continue;
    final meaning = Map<String, dynamic>.from(raw);
    final pos = meaning['partOfSpeech']?.toString() ?? '';
    final defsRaw = meaning['definitions'];
    if (defsRaw is! List) continue;
    final senses = <DictionarySense>[];
    for (final d in defsRaw) {
      if (d is! Map) continue;
      final def = d['definition']?.toString().trim() ?? '';
      if (def.isEmpty) continue;
      final example = d['example']?.toString().trim();
      senses.add(
        DictionarySense(
          definition: def,
          example: (example == null || example.isEmpty) ? null : example,
        ),
      );
      if (senses.length >= _maxDefinitionsPerEntry) break;
    }
    if (senses.isNotEmpty) {
      out.add(DictionaryEntry(partOfSpeech: pos, definitions: senses));
    }
  }
  return out;
}

String? phoneticFromFreeDictionaryJson(Object? data) {
  if (data is! List || data.isEmpty) return null;
  final first = data.first;
  if (first is! Map) return null;
  final entry = Map<String, dynamic>.from(first);
  final direct = entry['phonetic']?.toString().trim();
  if (direct != null && direct.isNotEmpty) return direct;
  final phonetics = entry['phonetics'];
  if (phonetics is! List) return null;
  for (final p in phonetics) {
    if (p is! Map) continue;
    final text = p['text']?.toString().trim();
    if (text != null && text.isNotEmpty) return text;
  }
  return null;
}

String wordFromFreeDictionaryJson(Object? data, String fallback) {
  if (data is! List || data.isEmpty) return fallback;
  final first = data.first;
  if (first is! Map) return fallback;
  final word = first['word']?.toString().trim();
  return (word == null || word.isEmpty) ? fallback : word;
}

List<DictionaryEntry> parseWiktionaryJson(Object? data, String lang) {
  if (data is! Map) return const [];
  final map = Map<String, dynamic>.from(data);
  final langEntries = map[lang];
  if (langEntries is! List) return const [];

  final out = <DictionaryEntry>[];
  for (final raw in langEntries) {
    if (raw is! Map) continue;
    final e = Map<String, dynamic>.from(raw);
    final pos = e['partOfSpeech']?.toString() ?? '';
    final defsRaw = e['definitions'];
    if (defsRaw is! List) continue;
    final senses = <DictionarySense>[];
    for (final d in defsRaw) {
      if (d is! Map) continue;
      final defMap = Map<String, dynamic>.from(d);
      final def = stripHtml(defMap['definition']?.toString() ?? '');
      if (def.isEmpty) continue;
      String? example;
      final examples = defMap['examples'];
      if (examples is List) {
        for (final ex in examples) {
          if (ex is String && ex.trim().isNotEmpty) {
            example = stripHtml(ex);
            break;
          }
          if (ex is Map) {
            final text = ex['text']?.toString();
            if (text != null && text.trim().isNotEmpty) {
              example = stripHtml(text);
              break;
            }
          }
        }
      }
      senses.add(DictionarySense(definition: def, example: example));
      if (senses.length >= _maxDefinitionsPerEntry) break;
    }
    if (senses.isNotEmpty) {
      out.add(DictionaryEntry(partOfSpeech: pos, definitions: senses));
    }
  }
  return out;
}

Future<String> _readBody(HttpClientResponse response) {
  return response.transform(utf8.decoder).join();
}

/// Online dictionary lookup. English prefers Free Dictionary API, then Wiktionary.
///
/// shortcut: online-only (no bundled StarDict); add offline packs if Nomad needs air-gapped define.
Future<DictionaryResult?> lookupDefinition(
  String raw, {
  String lang = 'en',
  HttpClient? client,
  Duration timeout = const Duration(seconds: 12),
}) async {
  final word = normalizeLookupWord(raw);
  if (word.isEmpty) return null;
  final normalizedLang = normalizeLang(lang);
  final ownsClient = client == null;
  final http = client ?? HttpClient();
  http.userAgent = 'ShelfMobile';

  try {
    return await () async {
      if (normalizedLang == 'en') {
        final free = await _fetchFreeDictionary(http, word);
        if (free != null) return free;
      }
      return _fetchWiktionary(http, word, normalizedLang);
    }().timeout(
      timeout,
      onTimeout: () =>
          throw DictionaryException('Dictionary lookup timed out.'),
    );
  } on DictionaryException {
    rethrow;
  } on SocketException {
    throw DictionaryException('No network for dictionary lookup.');
  } on HttpException {
    throw DictionaryException('Dictionary lookup failed.');
  } on FormatException {
    throw DictionaryException('Dictionary response was invalid.');
  } finally {
    if (ownsClient) http.close(force: true);
  }
}

Future<DictionaryResult?> _fetchFreeDictionary(
  HttpClient http,
  String word,
) async {
  final uri = Uri.parse(
    'https://api.dictionaryapi.dev/api/v2/entries/en/${Uri.encodeComponent(word)}',
  );
  final request = await http.getUrl(uri);
  final response = await request.close();
  final body = await _readBody(response);
  if (response.statusCode == 404) return null;
  if (response.statusCode < 200 || response.statusCode >= 300) {
    throw DictionaryException('Dictionary HTTP ${response.statusCode}');
  }
  final decoded = jsonDecode(body);
  final entries = parseFreeDictionaryJson(decoded);
  if (entries.isEmpty) return null;
  return DictionaryResult(
    word: wordFromFreeDictionaryJson(decoded, word),
    phonetic: phoneticFromFreeDictionaryJson(decoded),
    entries: entries,
    provider: 'free-dictionary',
  );
}

Future<DictionaryResult?> _fetchWiktionary(
  HttpClient http,
  String word,
  String lang,
) async {
  final uri = Uri.parse(
    'https://en.wiktionary.org/api/rest_v1/page/definition/${Uri.encodeComponent(word)}',
  );
  final request = await http.getUrl(uri);
  request.headers.set(HttpHeaders.acceptHeader, 'application/json');
  final response = await request.close();
  final body = await _readBody(response);
  if (response.statusCode == 404) return null;
  if (response.statusCode < 200 || response.statusCode >= 300) {
    throw DictionaryException('Wiktionary HTTP ${response.statusCode}');
  }
  final decoded = jsonDecode(body);
  final entries = parseWiktionaryJson(decoded, lang);
  if (entries.isEmpty) return null;
  return DictionaryResult(
    word: word,
    phonetic: null,
    entries: entries,
    provider: 'wiktionary',
  );
}
