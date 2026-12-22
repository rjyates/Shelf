import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/foundation.dart';

import 'media_overlay_playlist.dart';

class ShelfException implements Exception {
  ShelfException(this.message, {this.statusCode});
  final String message;
  final int? statusCode;
  @override
  String toString() => message;
}

/// Display percent for library/reader chrome — matches web `progressPercent`.
/// Never rounds a sub-1 fraction up to the next whole percent (or to 100).
int progressPercent(double frac) {
  if (frac >= 1) return 100;
  if (frac <= 0) return 0;
  final n = (frac * 100).floor();
  return n > 99 ? 99 : n;
}

/// Human-readable download status for the open/download dialog.
String formatDownloadProgress(int received, int? total) {
  if (total != null && total > 0) {
    final pct = ((received / total) * 100).clamp(0, 100).floor();
    return 'Downloading… ${_formatBytes(received)} / ${_formatBytes(total)} ($pct%)';
  }
  if (received > 0) return 'Downloading… ${_formatBytes(received)}';
  return 'Downloading…';
}

String _formatBytes(int bytes) {
  if (bytes < 1024) return '$bytes B';
  if (bytes < 1024 * 1024) {
    return '${(bytes / 1024).toStringAsFixed(bytes < 10 * 1024 ? 1 : 0)} KB';
  }
  if (bytes < 1024 * 1024 * 1024) {
    final mb = bytes / (1024 * 1024);
    return '${mb.toStringAsFixed(mb < 10 ? 1 : 0)} MB';
  }
  final gb = bytes / (1024 * 1024 * 1024);
  return '${gb.toStringAsFixed(2)} GB';
}

class TtsProviderInfo {
  TtsProviderInfo({required this.id, required this.name});
  factory TtsProviderInfo.fromJson(Map<String, dynamic> json) {
    final id = json['id'];
    final name = json['name'];
    if (id is! String || id.isEmpty || name is! String || name.isEmpty) {
      throw ShelfException('Invalid TTS provider entry.');
    }
    return TtsProviderInfo(id: id, name: name);
  }
  final String id;
  final String name;
}

class TtsVoiceInfo {
  TtsVoiceInfo({
    required this.id,
    required this.name,
    required this.providerId,
    required this.providerName,
  });
  factory TtsVoiceInfo.fromJson(Map<String, dynamic> json) {
    final id = json['id'];
    final name = json['name'] ?? json['shortName'] ?? id;
    final providerId = json['providerId'];
    final providerName = json['providerName'] ?? '';
    if (id is! String ||
        id.isEmpty ||
        name is! String ||
        name.isEmpty ||
        providerId is! String ||
        providerId.isEmpty) {
      throw ShelfException('Invalid TTS voice entry.');
    }
    return TtsVoiceInfo(
      id: id,
      name: name,
      providerId: providerId,
      providerName: providerName is String ? providerName : '',
    );
  }
  final String id;
  final String name;
  final String providerId;
  final String providerName;
}

class Book {
  Book({
    required this.id,
    required this.title,
    required this.author,
    required this.totalPages,
    required this.pagesRead,
    this.readingStatus = 'open',
    this.hasCover = false,
    this.isEpub = false,
    this.isPdf = false,
    this.isCbz = false,
    this.format,
    this.digest,
    this.percentage = 0,
    this.position,
    this.conversionStatus,
    this.conversionError,
    this.series,
    this.seriesIndex,
  });
  factory Book.fromJson(Map<String, dynamic> json) {
    final id = json['id'];
    final title = json['title'];
    final author = json['author'];
    final total = json['total_pages'];
    final read = json['pages_read'];
    final format = json['format'];
    final seriesRaw = json['series'];
    final seriesIndexRaw = json['series_index'];
    // Missing series fields stay null (older servers); bad types ignored.
    final series = seriesRaw is String ? seriesRaw : null;
    final seriesIndex = seriesIndexRaw is num && seriesIndexRaw.isFinite
        ? seriesIndexRaw.toDouble()
        : null;
    final epub = format == 'epub';
    final comic =
        format == 'cbz' ||
        format == 'cbr' ||
        format == 'cb7' ||
        format == 'djvu';
    final audio =
        format == 'mp3' ||
        format == 'm4b' ||
        format == 'aax' ||
        format == 'opus' ||
        format == 'ogg' ||
        format == 'flac' ||
        format == 'audiozip' ||
        format == 'audiolist';
    // PDF/comics/audio are imported like EPUB (null page count + %). CBR/CB7/DjVu arrive as ZIP-backed comics.
    final imported = epub || format == 'pdf' || comic || audio;
    final percentage = json['percentage'];
    final position = json['position'];
    final status = json['reading_status'] ?? 'open';
    final digest = json['digest'];
    final conversionStatus = json['conversion_status'];
    final conversionError = json['conversion_error'];
    final digestOk =
        digest == null ||
        (digest is String &&
            digest.length == 64 &&
            RegExp(r'^[a-f0-9]{64}$').hasMatch(digest));
    if (id is! int ||
        id < 1 ||
        title is! String ||
        title.trim().isEmpty ||
        author is! String ||
        (!imported && (total is! int || total < 1)) ||
        (imported &&
            (total != null ||
                percentage is! num ||
                !percentage.isFinite ||
                percentage < 0 ||
                percentage > 1 ||
                (position != null &&
                    (position is! String ||
                        position.length > 4096 ||
                        position.codeUnits.any((c) => c < 32))) ||
                !digestOk ||
                digest is! String ||
                digest.isEmpty ||
                (conversionStatus != null &&
                    (conversionStatus is! String ||
                        !const {
                          'pending',
                          'running',
                          'failed',
                          'ready',
                        }.contains(conversionStatus))) ||
                (conversionError != null &&
                    (conversionError is! String ||
                        conversionError.length > 500)))) ||
        read is! int ||
        read < 0 ||
        (!imported && read > (total as int)) ||
        (imported && read != 0) ||
        status is! String ||
        !const {
          'open',
          'finished',
          'unfinished',
          'rereading',
        }.contains(status)) {
      throw ShelfException(
        'Your server returned an invalid book entry. Check the server version.',
      );
    }
    return Book(
      id: id,
      title: title,
      author: author,
      totalPages: total as int?,
      isEpub: epub,
      hasCover: imported && json['has_cover'] == true,
      percentage: imported ? (percentage as num).toDouble() : 0,
      position: imported ? position as String? : null,
      pagesRead: read,
      isPdf: format == 'pdf',
      isCbz: comic,
      format: imported && format is String ? format : null,
      digest: imported ? digest as String : null,
      readingStatus: status,
      conversionStatus: conversionStatus is String ? conversionStatus : null,
      conversionError: conversionError is String ? conversionError : null,
      series: series,
      seriesIndex: seriesIndex,
    );
  }
  final int id;
  final String title;
  final String author;
  final int? totalPages;
  final bool isEpub;
  final bool isPdf;
  final bool isCbz;
  final String? series;
  final double? seriesIndex;

  /// Server format string for imported books (`epub` / `pdf` / comics / audio).
  final String? format;

  /// SHA-256 hex of the uploaded file; offline cache key.
  final String? digest;
  final bool hasCover;
  final double percentage;
  final String? position;
  final int pagesRead;
  final String readingStatus;
  final String? conversionStatus;
  final String? conversionError;

  bool get isAudio =>
      format == 'mp3' ||
      format == 'm4b' ||
      format == 'aax' ||
      format == 'opus' ||
      format == 'ogg' ||
      format == 'flac' ||
      format == 'audiozip' ||
      format == 'audiolist';

  bool get isImported => isEpub || isPdf || isCbz || isAudio;

  /// Formats opened in the Readium reader (not manual page progress or audiobooks).
  bool get opensInReader => isEpub || isPdf || isCbz;

  /// Standalone audiobook player (not Readium). AAX waits until converted to M4B.
  bool get opensAsAudiobook => isAudio && format != 'aax';

  bool get isConvertingAax =>
      format == 'aax' &&
      (conversionStatus == null ||
          conversionStatus == 'pending' ||
          conversionStatus == 'running');

  bool get aaxConversionFailed =>
      format == 'aax' && conversionStatus == 'failed';

  /// Fraction complete for catalogue math (imported % or manual pages).
  double get progressFraction =>
      isImported ? percentage : pagesRead / totalPages!;

  bool get isFinished {
    if (readingStatus == 'finished') return true;
    if (readingStatus == 'unfinished' || readingStatus == 'rereading') {
      return false;
    }
    return isImported ? percentage >= 1 : pagesRead >= totalPages!;
  }

  Map<String, dynamic> toJson() => {
    'id': id,
    'title': title,
    'author': author,
    'total_pages': totalPages,
    'pages_read': pagesRead,
    'reading_status': readingStatus,
    'has_cover': hasCover,
    'percentage': percentage,
    if (format != null) 'format': format,
    if (digest != null) 'digest': digest,
    if (position != null) 'position': position,
    if (conversionStatus != null) 'conversion_status': conversionStatus,
    if (conversionError != null) 'conversion_error': conversionError,
    if (series != null) 'series': series,
    if (seriesIndex != null) 'series_index': seriesIndex,
  };
}

/// True when the book has real mid-read progress (web "Currently reading" parity).
bool bookIsInProgress(Book book) {
  if (book.readingStatus == 'finished') return false;
  if (book.readingStatus == 'rereading') return true;
  final progress = book.progressFraction;
  return progress > 0 && progress < 1;
}

/// Open/unfinished catalogue entries with no progress yet.
bool bookIsNeverStarted(Book book) {
  if (book.readingStatus == 'finished' || book.readingStatus == 'rereading') {
    return false;
  }
  return book.progressFraction <= 0;
}

/// Kindle-style Continue strip: first [limit] in-progress books in catalogue order.
List<Book> continueReadingBooks(List<Book> books, {int limit = 6}) {
  final out = <Book>[];
  for (final book in books) {
    if (!bookIsInProgress(book)) continue;
    out.add(book);
    if (out.length >= limit) break;
  }
  return out;
}

/// Align/Combine work from `/api/v1/works` (book_works row).
class Work {
  Work({
    required this.id,
    required this.epubBookId,
    required this.audioBookId,
    this.readaloudBookId,
    required this.status,
    this.stage,
    required this.progress,
    this.error,
  });
  factory Work.fromJson(Map<String, dynamic> json) {
    final id = json['id'];
    final epub = json['epub_book_id'];
    final audio = json['audio_book_id'];
    final readaloud = json['readaloud_book_id'];
    final status = json['status'];
    final stage = json['stage'];
    final progress = json['progress'];
    final error = json['error'];
    if (id is! int ||
        id < 1 ||
        epub is! int ||
        epub < 1 ||
        audio is! int ||
        audio < 1 ||
        status is! String ||
        status.isEmpty ||
        (readaloud != null && (readaloud is! int || readaloud < 1)) ||
        (stage != null && stage is! String) ||
        progress is! num ||
        !progress.isFinite ||
        (error != null && error is! String)) {
      throw ShelfException(
        'Your server returned an invalid work entry. Check the server version.',
      );
    }
    return Work(
      id: id,
      epubBookId: epub,
      audioBookId: audio,
      readaloudBookId: readaloud as int?,
      status: status,
      stage: stage as String?,
      progress: progress.toDouble(),
      error: error as String?,
    );
  }
  final int id;
  final int epubBookId;
  final int audioBookId;
  final int? readaloudBookId;
  final String status;
  final String? stage;
  final double progress;
  final String? error;

  bool get isBusy => status == 'queued' || status == 'processing';
  bool get isReady => status == 'ready';
  bool get isFailed => status == 'failed';

  Map<String, dynamic> toJson() => {
    'id': id,
    'epub_book_id': epubBookId,
    'audio_book_id': audioBookId,
    if (readaloudBookId != null) 'readaloud_book_id': readaloudBookId,
    'status': status,
    if (stage != null) 'stage': stage,
    'progress': progress,
    if (error != null) 'error': error,
  };
}

/// Library blurb: imported books have no page count (decision 0003), so mean progress replaces "pages turned".
String libraryReadingBlurb(List<Book> books) {
  final started = books
      .where(
        (book) => book.isImported ? book.percentage > 0 : book.pagesRead > 0,
      )
      .toList();
  if (started.isEmpty) {
    return '${books.length} books';
  }
  final average =
      started.map((book) => book.progressFraction).reduce((a, b) => a + b) /
      started.length;
  return '${books.length} books · ${progressPercent(average)}% average progress';
}

/// Optional filters for GET /api/v1/books.
class BooksQuery {
  const BooksQuery({
    this.limit,
    this.offset,
    this.author,
    this.series,
    this.status,
    this.format,
    this.collectionId,
    this.q,
  });
  final int? limit;
  final int? offset;
  final String? author;
  final String? series;
  final String? status;
  final String? format;
  final int? collectionId;
  final String? q;

  String toQueryString() {
    final params = <String, String>{
      if (limit != null) 'limit': '$limit',
      if (offset != null) 'offset': '$offset',
      if (author != null && author!.isNotEmpty) 'author': author!,
      if (series != null && series!.isNotEmpty) 'series': series!,
      if (status != null && status!.isNotEmpty) 'status': status!,
      if (format != null && format!.isNotEmpty) 'format': format!,
      if (collectionId != null) 'collection_id': '$collectionId',
      if (q != null && q!.isNotEmpty) 'q': q!,
    };
    if (params.isEmpty) return '';
    return '?${Uri(queryParameters: params).query}';
  }
}

class AuthorInfo {
  AuthorInfo({required this.name, required this.bookCount});
  factory AuthorInfo.fromJson(Map<String, dynamic> json) {
    final name = json['name'];
    final count = json['book_count'];
    if (name is! String || count is! num) {
      throw ShelfException('Invalid author entry.');
    }
    return AuthorInfo(name: name, bookCount: count.toInt());
  }
  final String name;
  final int bookCount;
}

class CollectionInfo {
  CollectionInfo({
    required this.id,
    required this.name,
    required this.bookIds,
    required this.bookCount,
  });
  factory CollectionInfo.fromJson(Map<String, dynamic> json) {
    final id = json['id'];
    final name = json['name'];
    final bookIds = json['book_ids'];
    final count = json['book_count'];
    if (id is! int || name is! String || bookIds is! List || count is! num) {
      throw ShelfException('Invalid collection entry.');
    }
    return CollectionInfo(
      id: id,
      name: name,
      bookIds: [
        for (final item in bookIds)
          if (item is int) item,
      ],
      bookCount: count.toInt(),
    );
  }
  final int id;
  final String name;
  final List<int> bookIds;
  final int bookCount;
}

class ScopeFilter {
  const ScopeFilter({
    this.author,
    this.series,
    this.status,
    this.format,
    this.query,
    this.collectionId,
  });
  factory ScopeFilter.fromJson(Map<String, dynamic> json) {
    return ScopeFilter(
      author: json['author'] is String ? json['author'] as String : null,
      series: json['series'] is String ? json['series'] as String : null,
      status: json['status'] is String ? json['status'] as String : null,
      format: json['format'] is String ? json['format'] as String : null,
      query: json['query'] is String ? json['query'] as String : null,
      collectionId: json['collection_id'] is int
          ? json['collection_id'] as int
          : null,
    );
  }
  final String? author;
  final String? series;
  final String? status;
  final String? format;
  final String? query;
  final int? collectionId;

  Map<String, dynamic> toJson() => {
    if (author != null) 'author': author,
    if (series != null) 'series': series,
    if (status != null) 'status': status,
    if (format != null) 'format': format,
    if (query != null) 'query': query,
    if (collectionId != null) 'collection_id': collectionId,
  };

  BooksQuery toBooksQuery() => BooksQuery(
    author: author,
    series: series,
    status: status,
    format: format,
    collectionId: collectionId,
    q: query,
  );
}

class ScopeInfo {
  ScopeInfo({required this.id, required this.name, required this.filter});
  factory ScopeInfo.fromJson(Map<String, dynamic> json) {
    final id = json['id'];
    final name = json['name'];
    final filter = json['filter'];
    if (id is! int || name is! String || filter is! Map<String, dynamic>) {
      throw ShelfException('Invalid scope entry.');
    }
    return ScopeInfo(id: id, name: name, filter: ScopeFilter.fromJson(filter));
  }
  final int id;
  final String name;
  final ScopeFilter filter;
}

class LibraryScanResult {
  LibraryScanResult({
    required this.scanned,
    required this.imported,
    required this.duplicates,
    required this.failed,
  });
  factory LibraryScanResult.fromJson(Map<String, dynamic> json) {
    final scanned = json['scanned'];
    final imported = json['imported'];
    final duplicates = json['duplicates'];
    final failed = json['failed'];
    if (scanned is! num ||
        imported is! num ||
        duplicates is! num ||
        failed is! List) {
      throw ShelfException('Invalid library scan result.');
    }
    return LibraryScanResult(
      scanned: scanned.toInt(),
      imported: imported.toInt(),
      duplicates: duplicates.toInt(),
      failed: [
        for (final item in failed)
          if (item is Map<String, dynamic>) item,
      ],
    );
  }
  final int scanned;
  final int imported;
  final int duplicates;
  final List<Map<String, dynamic>> failed;
}

class ShelfApi {
  ShelfApi(this.base, {HttpClient? client}) : _client = client ?? HttpClient() {
    if (!['http', 'https'].contains(base.scheme) ||
        base.host.isEmpty ||
        base.userInfo.isNotEmpty ||
        base.hasQuery ||
        base.hasFragment ||
        (base.path.isNotEmpty && base.path != '/')) {
      throw ShelfException(
        'Enter your server address, such as https://shelf.example.com.',
      );
    }
    if (base.scheme != 'https' &&
        base.host != 'localhost' &&
        base.host != '127.0.0.1') {
      throw ShelfException(
        'Use HTTPS to protect your password and reading data.',
      );
    }
    _client.connectionTimeout = const Duration(seconds: 10);
    // adb reverse (and some USB proxies) drop idle sockets while Dart still
    // pools them; the next request then fails with a false "unreachable".
    _client.idleTimeout = Duration.zero;
  }
  final Uri base;
  final HttpClient _client;
  String? _token;

  Future<dynamic> request(
    String path, {
    String method = 'GET',
    Map<String, dynamic>? body,
  }) async {
    try {
      return await _request(
        path,
        method,
        body,
      ).timeout(const Duration(seconds: 15));
    } on ShelfException {
      rethrow;
    } on Exception catch (error) {
      final detail = kDebugMode ? ' ($error)' : '';
      throw ShelfException(
        'Could not reach your server. Check the address and connection.$detail',
      );
    }
  }

  Future<dynamic> _request(
    String path,
    String method,
    Map<String, dynamic>? body,
  ) async {
    final request = await _client.openUrl(
      method,
      base.resolve('/api/v1/$path'),
    );
    request.followRedirects = false;
    request.persistentConnection = false;
    request.headers.contentType = ContentType.json;
    if (_token != null) {
      request.headers.set(HttpHeaders.authorizationHeader, 'Bearer $_token');
    }
    if (body != null) request.write(jsonEncode(body));
    final response = await request.close();
    if (response.statusCode >= 300 && response.statusCode < 400) {
      await response.drain<void>();
      throw ShelfException(
        'Enter the final HTTPS server address; redirects are not followed.',
      );
    }
    final text = await utf8.decoder.bind(response).join();
    dynamic data;
    if (text.isNotEmpty) {
      try {
        data = jsonDecode(text);
      } on FormatException {
        // Axum body-limit rejections are plain text. Keep the HTTP status.
        if (response.statusCode >= 400) {
          throw ShelfException(
            'Request failed.',
            statusCode: response.statusCode,
          );
        }
        rethrow;
      }
    }
    if (response.statusCode >= 400) {
      throw ShelfException(
        data is Map
            ? data['error'] as String? ?? 'Request failed.'
            : 'Request failed.',
        statusCode: response.statusCode,
      );
    }
    return data;
  }

  String? get sessionToken => _token;

  Map<String, String> get readerHeaders => {
    if (_token != null) HttpHeaders.authorizationHeader: 'Bearer $_token',
  };

  /// Cover image bytes for catalogue / audiobook player art.
  Future<List<int>?> fetchBookCover(int bookId) async {
    try {
      final request = await _client.getUrl(
        base.resolve('/api/v1/books/$bookId/cover'),
      );
      request.followRedirects = false;
      if (_token != null) {
        request.headers.set(HttpHeaders.authorizationHeader, 'Bearer $_token');
      }
      final response = await request.close().timeout(
        const Duration(seconds: 30),
      );
      if (response.statusCode != 200) {
        await response.drain<void>();
        return null;
      }
      final builder = BytesBuilder(copy: false);
      await for (final chunk in response) {
        builder.add(chunk);
      }
      final bytes = builder.takeBytes();
      return bytes.isEmpty ? null : bytes;
    } on Exception {
      return null;
    }
  }

  Future<bool> importEpub(List<int> bytes, {String? filename}) async {
    if (bytes.isEmpty) {
      throw ShelfException('Choose a non-empty book file.');
    }
    try {
      final request = await _client.postUrl(
        base.resolve('/api/v1/books/import'),
      );
      request.followRedirects = false;
      request.persistentConnection = false;
      final lower = filename?.trim().toLowerCase() ?? '';
      request.headers.contentType = lower.endsWith('.mp3')
          ? ContentType('audio', 'mpeg')
          : lower.endsWith('.m4b') || lower.endsWith('.m4a')
          ? ContentType('audio', 'mp4')
          : lower.endsWith('.opus') ||
                lower.endsWith('.ogg') ||
                lower.endsWith('.oga')
          ? ContentType('audio', 'ogg')
          : lower.endsWith('.flac')
          ? ContentType('audio', 'flac')
          : lower.endsWith('.zip')
          ? ContentType('application', 'zip')
          : ContentType('application', 'epub+zip');
      request.headers.set(HttpHeaders.authorizationHeader, 'Bearer $_token');
      if (filename != null && filename.trim().isNotEmpty) {
        request.headers.set('x-shelf-filename', filename.trim());
      }
      request.add(bytes);
      final response = await request.close().timeout(
        const Duration(seconds: 90),
      );
      final text = await utf8.decoder
          .bind(response)
          .join()
          .timeout(const Duration(seconds: 30));
      final data = jsonDecode(text);
      if (response.statusCode != 200 && response.statusCode != 201) {
        throw ShelfException(
          data is Map
              ? data['error'] as String? ?? 'Import failed.'
              : 'Import failed.',
        );
      }
      return (data as Map)['duplicate'] == true;
    } on ShelfException {
      rethrow;
    } on Exception {
      throw ShelfException(
        'The EPUB could not be imported. Check your connection.',
      );
    }
  }

  /// Unauthenticated liveness check against GET /api/v1/setup.
  Future<bool> probeReachable() async {
    try {
      final data = await request('setup');
      return data is Map && data.containsKey('setup_required');
    } on ShelfException {
      return false;
    }
  }

  Future<void> login(String username, String password) async {
    final data = await request(
      'login',
      method: 'POST',
      body: {'username': username, 'password': password},
    );
    _token = (data as Map<String, dynamic>)['token'] as String;
  }

  /// Reattach a previously persisted server session token.
  void restoreSession(String token) {
    if (token.isEmpty) {
      throw ShelfException('Saved session is empty.');
    }
    _token = token;
  }

  Future<List<Book>> books([BooksQuery? query]) async {
    final data = await request('books${query?.toQueryString() ?? ''}');
    if (data is! List) {
      throw ShelfException(
        'Your server returned an invalid catalogue. Check the server version.',
      );
    }
    return data.map((item) {
      if (item is! Map<String, dynamic>) {
        throw ShelfException(
          'Your server returned an invalid book entry. Check the server version.',
        );
      }
      return Book.fromJson(item);
    }).toList();
  }

  Future<List<Work>> works() async {
    final data = await request('works');
    if (data is! List) {
      throw ShelfException(
        'Your server returned an invalid works list. Check the server version.',
      );
    }
    return [
      for (final item in data)
        if (item is Map<String, dynamic>)
          Work.fromJson(item)
        else
          throw ShelfException(
            'Your server returned an invalid work entry. Check the server version.',
          ),
    ];
  }

  Future<Work> work(int id) async {
    final data = await request('works/$id');
    if (data is! Map<String, dynamic>) {
      throw ShelfException('Could not load this work.');
    }
    return Work.fromJson(data);
  }

  /// Create or reuse a book_works row; optional [title] renames both editions.
  Future<Work> createWork({
    required int epubBookId,
    required int audioBookId,
    bool start = true,
    String? title,
  }) async {
    final body = <String, dynamic>{
      'epub_book_id': epubBookId,
      'audio_book_id': audioBookId,
      'start': start,
    };
    final merged = title?.trim();
    if (merged != null && merged.isNotEmpty) body['title'] = merged;
    final data = await request('works', method: 'POST', body: body);
    if (data is! Map<String, dynamic>) {
      throw ShelfException('Could not create work.');
    }
    return Work.fromJson(data);
  }

  Future<Work> startWorkAlign(int id) async {
    final data = await request('works/$id/align', method: 'POST');
    if (data is! Map<String, dynamic>) {
      throw ShelfException('Could not start alignment.');
    }
    return Work.fromJson(data);
  }

  Future<void> addBook(String title, String author, int totalPages) async {
    await request(
      'books',
      method: 'POST',
      body: {'title': title, 'author': author, 'total_pages': totalPages},
    );
  }

  Future<void> updateBook(
    int id, {
    required String title,
    required String author,
    String? series,
    double? seriesIndex,
  }) async {
    await request(
      'books/$id',
      method: 'PATCH',
      body: {
        'title': title,
        'author': author,
        // Empty series clears; null seriesIndex clears index when series sent.
        'series': ?series,
        if (series != null) 'series_index': seriesIndex,
      },
    );
  }

  Future<Map<String, dynamic>> bookMetadata(int id) async {
    final data = await request('books/$id/metadata');
    if (data is! Map<String, dynamic>) {
      throw ShelfException('Could not load book metadata.');
    }
    return data;
  }

  Future<void> patchBookMetadata(int id, Map<String, dynamic> body) async {
    await request('books/$id/metadata', method: 'PATCH', body: body);
  }

  Future<Map<String, dynamic>> autofillBookMetadata(int id) async {
    final data = await request('books/$id/metadata/autofill', method: 'POST');
    if (data is! Map<String, dynamic>) {
      throw ShelfException('Auto-fill failed.');
    }
    return data;
  }

  Future<void> refreshBookMetadata(int id) async {
    await request('books/$id/metadata/refresh', method: 'POST');
  }

  Future<List<Map<String, dynamic>>> searchMetadata({
    String? title,
    String? author,
    int limit = 8,
  }) async {
    final data = await request(
      'metadata/search',
      method: 'POST',
      body: {'title': ?title, 'author': ?author, 'limit': limit},
    );
    if (data is! Map<String, dynamic> || data['results'] is! List) {
      throw ShelfException('Metadata search failed.');
    }
    return [
      for (final item in data['results'] as List)
        if (item is Map<String, dynamic>) item,
    ];
  }

  Future<Map<String, dynamic>> applyMetadataCandidate(
    int id,
    Map<String, dynamic> candidate,
    List<String> fields,
  ) async {
    final data = await request(
      'books/$id/metadata/apply',
      method: 'POST',
      body: {'candidate': candidate, 'fields': fields, 'respect_locks': true},
    );
    if (data is! Map<String, dynamic>) {
      throw ShelfException('Could not apply metadata.');
    }
    return data;
  }

  Future<int> syncLibraryMetadata({bool ignoreCache = false}) async {
    final data = await request(
      'metadata/fetch/run',
      method: 'POST',
      body: {'ignore_cache': ignoreCache},
    );
    if (data is! Map<String, dynamic> || data['queued'] is! int) {
      throw ShelfException('Could not start metadata sync.');
    }
    return data['queued'] as int;
  }

  Future<Map<String, dynamic>> metadataFetchStatus() async {
    final data = await request('metadata/fetch/status');
    if (data is! Map<String, dynamic>) {
      throw ShelfException('Could not read fetch status.');
    }
    return data;
  }

  Future<List<AuthorInfo>> authors() async {
    final data = await request('authors');
    if (data is! List) {
      throw ShelfException(
        'Your server returned an invalid authors list. Check the server version.',
      );
    }
    return [
      for (final item in data)
        if (item is Map<String, dynamic>) AuthorInfo.fromJson(item),
    ];
  }

  Future<List<CollectionInfo>> collections() async {
    final data = await request('collections');
    if (data is! List) {
      throw ShelfException(
        'Your server returned an invalid collections list. Check the server version.',
      );
    }
    return [
      for (final item in data)
        if (item is Map<String, dynamic>) CollectionInfo.fromJson(item),
    ];
  }

  Future<int> createCollection(String name) async {
    final data = await request(
      'collections',
      method: 'POST',
      body: {'name': name},
    );
    if (data is! Map<String, dynamic> || data['id'] is! int) {
      throw ShelfException('Could not create collection.');
    }
    return data['id'] as int;
  }

  Future<void> updateCollection(
    int id, {
    String? name,
    List<int>? addBookIds,
    List<int>? removeBookIds,
  }) async {
    await request(
      'collections/$id',
      method: 'PATCH',
      body: {
        'name': ?name,
        'add_book_ids': ?addBookIds,
        'remove_book_ids': ?removeBookIds,
      },
    );
  }

  Future<void> deleteCollection(int id) async {
    await request('collections/$id', method: 'DELETE');
  }

  Future<List<ScopeInfo>> listScopes() async {
    final data = await request('scopes');
    if (data is! List) {
      throw ShelfException(
        'Your server returned an invalid scopes list. Check the server version.',
      );
    }
    return [
      for (final item in data)
        if (item is Map<String, dynamic>) ScopeInfo.fromJson(item),
    ];
  }

  Future<int> createScope(String name, ScopeFilter filter) async {
    final data = await request(
      'scopes',
      method: 'POST',
      body: {'name': name, 'filter': filter.toJson()},
    );
    if (data is! Map<String, dynamic> || data['id'] is! int) {
      throw ShelfException('Could not create scope.');
    }
    return data['id'] as int;
  }

  Future<void> updateScope(int id, {String? name, ScopeFilter? filter}) async {
    await request(
      'scopes/$id',
      method: 'PATCH',
      body: {'name': ?name, 'filter': ?filter?.toJson()},
    );
  }

  Future<void> deleteScope(int id) async {
    await request('scopes/$id', method: 'DELETE');
  }

  Future<List<String>> libraryRoots() async {
    final data = await request('library/roots');
    if (data is! Map<String, dynamic>) {
      throw ShelfException('Could not load library roots.');
    }
    final roots = data['roots'];
    if (roots is! List) {
      throw ShelfException('Could not load library roots.');
    }
    return [
      for (final item in roots)
        if (item is String) item,
    ];
  }

  Future<LibraryScanResult> scanLibrary({String? root}) async {
    final data = await request(
      'library/scan',
      method: 'POST',
      body: {'root': ?root},
    );
    if (data is! Map<String, dynamic>) {
      throw ShelfException('Library scan failed.');
    }
    return LibraryScanResult.fromJson(data);
  }

  Future<void> progress(Book book, int pages) async {
    await request(
      'books/${book.id}/progress',
      method: 'POST',
      body: {'pages_read': pages},
    );
  }

  Future<void> deleteBook(int id) async {
    await request('books/$id', method: 'DELETE');
  }

  Future<void> markFinished(int id) async {
    await request('books/$id/finished', method: 'POST');
  }

  Future<void> markUnfinished(int id) async {
    await request('books/$id/unfinished', method: 'POST');
  }

  Future<void> markRereading(int id) async {
    await request('books/$id/rereading', method: 'POST');
  }

  Future<void> saveLocation(
    int bookId,
    String position,
    double percentage, {
    String source = 'android',
  }) async {
    await request(
      'books/$bookId/location',
      method: 'POST',
      body: {'position': position, 'percentage': percentage, 'source': source},
    );
  }

  Future<void> postReadingSession(int bookId, Map<String, dynamic> body) async {
    await request('books/$bookId/sessions', method: 'POST', body: body);
  }

  /// Evaluates and returns Insights achievements (awards newly earned keys).
  Future<Map<String, dynamic>> achievements() async {
    final data = await request('insights/achievements');
    if (data is! Map<String, dynamic>) {
      throw ShelfException('Invalid achievements payload.');
    }
    return data;
  }

  /// Heatmap, sources, streak, and recent sessions for [from]..[to] (YYYY-MM-DD).
  Future<Map<String, dynamic>> insightsReading({
    String? from,
    String? to,
  }) async {
    final q = <String>[];
    if (from != null && from.isNotEmpty) {
      q.add('from=${Uri.encodeQueryComponent(from)}');
    }
    if (to != null && to.isNotEmpty) {
      q.add('to=${Uri.encodeQueryComponent(to)}');
    }
    final path = q.isEmpty
        ? 'insights/reading'
        : 'insights/reading?${q.join('&')}';
    final data = await request(path);
    if (data is! Map<String, dynamic>) {
      throw ShelfException('Invalid reading insights payload.');
    }
    return data;
  }

  Future<Map<String, dynamic>> insightsWidgets() async {
    final data = await request('insights/widgets');
    if (data is! Map<String, dynamic>) {
      throw ShelfException('Invalid insights widgets payload.');
    }
    return data;
  }

  Future<Map<String, dynamic>> insightsLibrary() async {
    final data = await request('insights/library');
    if (data is! Map<String, dynamic>) {
      throw ShelfException('Invalid library insights payload.');
    }
    return data;
  }

  Future<Map<String, dynamic>> readingPrefs() async {
    final data = await request('reading-prefs');
    if (data is! Map<String, dynamic>) {
      throw ShelfException('Invalid reading prefs payload.');
    }
    return data;
  }

  Future<Map<String, dynamic>> catalogueStats() async {
    final data = await request('stats');
    if (data is! Map<String, dynamic>) {
      throw ShelfException('Invalid stats payload.');
    }
    return data;
  }

  Future<Map<String, dynamic>> audiobookManifest(int bookId) async {
    final data = await request('audiobooks/$bookId/manifest');
    if (data is! Map<String, dynamic>) {
      throw ShelfException('Invalid audiobook manifest.');
    }
    return data;
  }

  Future<Map<String, dynamic>?> audiobookPlaybackState(int bookId) async {
    try {
      final data = await request('audiobooks/$bookId/playback-state');
      if (data is Map<String, dynamic>) return data;
      return null;
    } on ShelfException catch (error) {
      if (error.statusCode == 404) return null;
      rethrow;
    }
  }

  Future<Map<String, dynamic>> saveAudiobookPlaybackState(
    int bookId, {
    required String assetId,
    required int positionMs,
    required int baseRevision,
    required String manifestRevision,
  }) async {
    Future<Map<String, dynamic>> put(int revision) async {
      final data = await request(
        'audiobooks/$bookId/playback-state',
        method: 'PUT',
        body: {
          'assetId': assetId,
          'positionMs': positionMs,
          'capturedAt': DateTime.now().toUtc().toIso8601String(),
          'operationId': DateTime.now().microsecondsSinceEpoch.toString(),
          'baseRevision': revision,
          'manifestRevision': manifestRevision,
        },
      );
      if (data is! Map<String, dynamic>) {
        throw ShelfException('Invalid audiobook playback state.');
      }
      return data;
    }

    try {
      return await put(baseRevision);
    } on ShelfException catch (error) {
      if (error.statusCode != 409) rethrow;
      final current = await audiobookPlaybackState(bookId);
      final revision = (current?['revision'] as num?)?.toInt();
      if (revision == null) rethrow;
      return await put(revision);
    }
  }

  Future<List<Map<String, dynamic>>> listBookmarks(int bookId) async {
    final data = await request('books/$bookId/bookmarks');
    if (data is! List) {
      throw ShelfException(
        'Your server returned an invalid bookmark list. Check the server version.',
      );
    }
    return [
      for (final item in data)
        if (item is Map<String, dynamic>) item,
    ];
  }

  Future<Map<String, dynamic>> createBookmark(
    int bookId, {
    String? cfi,
    String? title,
    String? note,
  }) async {
    final data = await request(
      'books/$bookId/bookmarks',
      method: 'POST',
      body: {'cfi': ?cfi, 'title': ?title, 'note': ?note},
    );
    if (data is! Map<String, dynamic>) {
      throw ShelfException('Bookmark create failed.');
    }
    return data;
  }

  Future<void> deleteBookmark(int bookId, int markId) async {
    await request('books/$bookId/bookmarks/$markId', method: 'DELETE');
  }

  Future<List<Map<String, dynamic>>> listAnnotations(int bookId) async {
    final data = await request('books/$bookId/annotations');
    if (data is! List) {
      throw ShelfException(
        'Your server returned an invalid annotation list. Check the server version.',
      );
    }
    return [
      for (final item in data)
        if (item is Map<String, dynamic>) item,
    ];
  }

  Future<Map<String, dynamic>> createAnnotation(
    int bookId, {
    String? cfi,
    String? text,
    String? color,
    String? style,
    String? note,
    String? chapterTitle,
  }) async {
    final data = await request(
      'books/$bookId/annotations',
      method: 'POST',
      body: {
        'cfi': ?cfi,
        'text': ?text,
        'color': ?color,
        'style': ?style,
        'note': ?note,
        'chapterTitle': ?chapterTitle,
      },
    );
    if (data is! Map<String, dynamic>) {
      throw ShelfException('Annotation create failed.');
    }
    return data;
  }

  Future<void> deleteAnnotation(int bookId, int annotationId) async {
    await request('books/$bookId/annotations/$annotationId', method: 'DELETE');
  }

  /// Record a successful in-reader Define lookup for future vocabulary UI.
  Future<Map<String, dynamic>> createDictionaryLookup(
    int bookId, {
    required String word,
    String? language,
    String? provider,
    String? phonetic,
    String? definitionPreview,
    String? cfi,
    String? chapterTitle,
  }) async {
    final data = await request(
      'books/$bookId/dictionary-lookups',
      method: 'POST',
      body: {
        'word': word,
        'language': ?language,
        'provider': ?provider,
        'phonetic': ?phonetic,
        'definitionPreview': ?definitionPreview,
        'cfi': ?cfi,
        'chapterTitle': ?chapterTitle,
      },
    );
    if (data is! Map<String, dynamic>) {
      throw ShelfException('Dictionary lookup sync failed.');
    }
    return data;
  }

  /// EPUB3 SMIL playlist for read-along (empty items when the book has none).
  Future<MediaOverlayPlaylist> mediaOverlayPlaylist(int bookId) async {
    // Large read-alongs need more than the default 15s API timeout while SMIL is parsed.
    try {
      final data = await _request(
        'epub/$bookId/media-overlay?fileId=$bookId',
        'GET',
        null,
      ).timeout(const Duration(seconds: 90));
      if (data is! Map<String, dynamic>) {
        throw ShelfException('Could not load media-overlay playlist.');
      }
      return MediaOverlayPlaylist.fromJson(data);
    } on ShelfException {
      rethrow;
    } on FormatException {
      throw ShelfException('Could not load media-overlay playlist.');
    } on Exception catch (error) {
      final detail = kDebugMode ? ' ($error)' : '';
      throw ShelfException(
        'Could not reach your server. Check the address and connection.$detail',
      );
    }
  }

  /// Enabled OpenAI-compatible TTS providers (empty ⇒ hide synthesize listen).
  Future<List<TtsProviderInfo>> listTtsProviders() async {
    final data = await request('tts/providers');
    if (data is! List) {
      throw ShelfException(
        'Your server returned an invalid TTS provider list. Check the server version.',
      );
    }
    return [
      for (final item in data)
        if (item is Map<String, dynamic>) TtsProviderInfo.fromJson(item),
    ];
  }

  Future<List<TtsVoiceInfo>> listTtsVoices({String? providerId}) async {
    final path = providerId == null
        ? 'tts/voices'
        : 'tts/voices?providerId=${Uri.encodeQueryComponent(providerId)}';
    final data = await request(path);
    if (data is! List) {
      throw ShelfException(
        'Your server returned an invalid TTS voice list. Check the server version.',
      );
    }
    return [
      for (final item in data)
        if (item is Map<String, dynamic>) TtsVoiceInfo.fromJson(item),
    ];
  }

  Future<List<String>> ttsChapterBlocks(int bookId, int chapterIndex) async {
    final data = await request('tts/text/$bookId/$chapterIndex');
    if (data is! Map<String, dynamic>) {
      throw ShelfException('Could not load chapter text for listening.');
    }
    final sentences = data['sentences'];
    if (sentences is! List) return [];
    return [
      for (final item in sentences)
        if (item is Map &&
            item['text'] is String &&
            (item['text'] as String).trim().isNotEmpty)
          (item['text'] as String).trim(),
    ];
  }

  /// MP3 (or provider format) bytes from Shelf's synthesize proxy.
  Future<List<int>> synthesizeTts({
    required String text,
    required String voiceId,
    required String providerId,
    double speed = 1.0,
  }) async {
    try {
      final request = await _client.postUrl(
        base.resolve('/api/v1/tts/synthesize'),
      );
      request.followRedirects = false;
      request.persistentConnection = false;
      request.headers.contentType = ContentType.json;
      if (_token != null) {
        request.headers.set(HttpHeaders.authorizationHeader, 'Bearer $_token');
      }
      request.write(
        jsonEncode({
          'text': text,
          'voiceId': voiceId,
          'providerId': providerId,
          'speed': speed,
          'format': 'mp3',
        }),
      );
      final response = await request.close().timeout(
        const Duration(seconds: 90),
      );
      if (response.statusCode >= 300 && response.statusCode < 400) {
        await response.drain<void>();
        throw ShelfException(
          'Enter the final HTTPS server address; redirects are not followed.',
        );
      }
      final bytes = await response.fold<List<int>>(
        <int>[],
        (out, chunk) => out..addAll(chunk),
      );
      if (response.statusCode >= 400) {
        String message = 'Could not synthesize speech.';
        try {
          final decoded = jsonDecode(utf8.decode(bytes));
          if (decoded is Map && decoded['error'] is String) {
            message = decoded['error'] as String;
          }
        } catch (_) {}
        throw ShelfException(message, statusCode: response.statusCode);
      }
      if (bytes.isEmpty) {
        throw ShelfException('TTS provider returned empty audio.');
      }
      return bytes;
    } on ShelfException {
      rethrow;
    } on Exception {
      throw ShelfException(
        'Could not reach your server. Check the address and connection.',
      );
    }
  }

  /// Stream one audiobook asset (track) to [dest].
  Future<void> downloadAudiobookAssetToFile(
    int bookId,
    String assetId,
    File dest, {
    void Function(int received, int? total)? onProgress,
  }) => _downloadAuthenticatedToFile(
    base.resolve('/api/v1/audiobooks/$bookId/assets/$assetId/content'),
    dest,
    onProgress: onProgress,
    notFoundMessage: 'Track not found.',
    failMessage: 'Could not download this track.',
  );

  /// Stream an authenticated book file to [dest] (avoids buffering multi‑GB EPUBs in RAM).
  ///
  /// [onProgress] receives bytes written so far and Content-Length when the server sent one.
  Future<void> downloadBookToFile(
    int bookId,
    File dest, {
    void Function(int received, int? total)? onProgress,
  }) => _downloadAuthenticatedToFile(
    base.resolve('/api/v1/books/$bookId/file'),
    dest,
    onProgress: onProgress,
    notFoundMessage: 'Book not found.',
    failMessage: 'Could not download this book file.',
  );

  Future<void> _downloadAuthenticatedToFile(
    Uri url,
    File dest, {
    void Function(int received, int? total)? onProgress,
    required String notFoundMessage,
    required String failMessage,
  }) async {
    IOSink? sink;
    try {
      await dest.parent.create(recursive: true);
      final temp = File('${dest.path}.partial');
      sink = temp.openWrite();
      final request = await _client.getUrl(url);
      request.followRedirects = false;
      request.persistentConnection = false;
      if (_token != null) {
        request.headers.set(HttpHeaders.authorizationHeader, 'Bearer $_token');
      }
      final response = await request.close().timeout(
        const Duration(seconds: 120),
      );
      if (response.statusCode >= 300 && response.statusCode < 400) {
        await response.drain<void>();
        throw ShelfException(
          'Enter the final HTTPS server address; redirects are not followed.',
        );
      }
      if (response.statusCode >= 400) {
        await response.drain<void>();
        throw ShelfException(
          response.statusCode == 404 ? notFoundMessage : failMessage,
          statusCode: response.statusCode,
        );
      }
      final total = response.contentLength >= 0 ? response.contentLength : null;
      var wrote = 0;
      var lastReportMs = 0;
      void report({bool force = false}) {
        if (onProgress == null) return;
        final now = DateTime.now().millisecondsSinceEpoch;
        // E-ink: avoid rebuilding the dialog on every TCP chunk.
        if (!force && now - lastReportMs < 250) return;
        lastReportMs = now;
        onProgress(wrote, total);
      }

      report(force: true);
      await for (final chunk in response) {
        sink.add(chunk);
        wrote += chunk.length;
        report();
      }
      await sink.flush();
      await sink.close();
      sink = null;
      if (wrote < 1) {
        await temp.delete().catchError((_) => temp);
        throw ShelfException(failMessage);
      }
      report(force: true);
      if (await dest.exists()) await dest.delete();
      await temp.rename(dest.path);
    } on ShelfException {
      rethrow;
    } on Exception {
      throw ShelfException(
        'Could not reach your server. Check the address and connection.',
      );
    } finally {
      await sink?.close().catchError((_) {});
    }
  }

  /// Transport failures, HTTP 5xx, and payload-too-large are worth queuing.
  /// 413 stays queued until the server accepts the oversized write.
  static bool isQueueFailure(Object error) =>
      error is ShelfException &&
      (error.message.contains('Could not reach your server') ||
          error.statusCode == 413 ||
          (error.statusCode != null && error.statusCode! >= 500));

  Future<void> logout() async {
    try {
      await request('logout', method: 'POST');
    } finally {
      _token = null;
    }
  }

  void close() => _client.close(force: true);
}
