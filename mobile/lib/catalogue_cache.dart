import 'dart:convert';
import 'dart:io';

import 'api.dart';

/// Last successful unfiltered catalogue snapshot for offline library open.
class CatalogueCache {
  CatalogueCache(this.root);
  final Directory root;

  File get _file => File('${root.path}/catalogue.json');

  Future<void> save({
    required List<Book> books,
    List<Work> works = const [],
  }) async {
    await root.create(recursive: true);
    await _file.writeAsString(
      jsonEncode({
        'savedAt': DateTime.now().toUtc().toIso8601String(),
        'books': [for (final book in books) book.toJson()],
        'works': [for (final work in works) work.toJson()],
      }),
      flush: true,
    );
  }

  Future<({List<Book> books, List<Work> works})?> load() async {
    if (!await _file.exists()) return null;
    try {
      final data = jsonDecode(await _file.readAsString());
      if (data is! Map) return null;
      final rawBooks = data['books'];
      final rawWorks = data['works'];
      if (rawBooks is! List) return null;
      final books = <Book>[];
      for (final item in rawBooks) {
        if (item is! Map) continue;
        try {
          books.add(Book.fromJson(Map<String, dynamic>.from(item)));
        } on ShelfException {
          // Skip corrupt rows; keep the rest of the snapshot.
        }
      }
      final works = <Work>[];
      if (rawWorks is List) {
        for (final item in rawWorks) {
          if (item is! Map) continue;
          try {
            works.add(Work.fromJson(Map<String, dynamic>.from(item)));
          } on ShelfException {
            // Skip corrupt work rows.
          }
        }
      }
      if (books.isEmpty) return null;
      return (books: books, works: works);
    } on FormatException {
      return null;
    }
  }
}

/// Apply queued location/progress writes onto catalogue rows for offline open.
List<Book> applyOutboxToBooks(
  List<Book> books,
  List<Map<String, dynamic>> pending,
) {
  if (pending.isEmpty || books.isEmpty) return books;
  final byId = <int, Map<String, dynamic>>{
    for (final book in books) book.id: book.toJson(),
  };
  for (final item in pending) {
    final method = item['method'];
    final path = item['path'];
    if (method != 'POST' || path is! String) continue;
    final location = RegExp(r'^books/(\d+)/location$').firstMatch(path);
    if (location != null) {
      final id = int.parse(location.group(1)!);
      final row = byId[id];
      final body = item['body'];
      if (row == null || body is! Map) continue;
      final percentage = body['percentage'];
      final position = body['position'];
      if (percentage is num && percentage.isFinite) {
        row['percentage'] = percentage.toDouble().clamp(0.0, 1.0);
      }
      if (position is String) {
        row['position'] = position;
      }
      continue;
    }
    final progress = RegExp(r'^books/(\d+)/progress$').firstMatch(path);
    if (progress != null) {
      final id = int.parse(progress.group(1)!);
      final row = byId[id];
      final body = item['body'];
      if (row == null || body is! Map) continue;
      final pages = body['pages_read'];
      if (pages is int && pages >= 0) {
        row['pages_read'] = pages;
      }
    }
  }
  return [
    for (final book in books) Book.fromJson(byId[book.id] ?? book.toJson()),
  ];
}
