import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'api.dart';
import 'coalesced_save.dart';

/// Send one queued write. Playback conflicts reload the server revision once.
Future<void> flushShelfWrite(
  ShelfApi api,
  String method,
  String path,
  Map<String, dynamic>? body,
) async {
  final playback = RegExp(r'^audiobooks/(\d+)/playback-state$')
      .firstMatch(path);
  if (method == 'PUT' && playback != null && body != null) {
    await api.saveAudiobookPlaybackState(
      int.parse(playback.group(1)!),
      assetId: '${body['assetId'] ?? ''}',
      positionMs: (body['positionMs'] as num?)?.toInt() ?? 0,
      baseRevision: (body['baseRevision'] as num?)?.toInt() ?? 0,
      manifestRevision: '${body['manifestRevision'] ?? ''}',
    );
    return;
  }
  await api.request(path, method: method, body: body);
}

/// FIFO JSON queue for Shelf write APIs that fail while offline.
class SyncOutbox {
  SyncOutbox(this.root);
  final Directory root;
  Future<void> _lock = Future<void>.value();

  File get _file => File('${root.path}/sync_outbox.json');
  File get _savesFile => File('${root.path}/location_saves.json');

  Future<T> _serialized<T>(Future<T> Function() action) {
    final released = Completer<void>();
    final previous = _lock;
    _lock = released.future;
    return previous.catchError((_) {}).then((_) => action()).whenComplete(() {
      if (!released.isCompleted) released.complete();
    });
  }

  Future<List<Map<String, dynamic>>> _load() async {
    if (!await _file.exists()) return [];
    try {
      final data = jsonDecode(await _file.readAsString());
      if (data is! List) return [];
      return data
          .whereType<Map>()
          .map((item) => Map<String, dynamic>.from(item))
          .toList();
    } on FormatException {
      return [];
    }
  }

  Future<void> _save(List<Map<String, dynamic>> items) async {
    await root.create(recursive: true);
    await _file.writeAsString(jsonEncode(items), flush: true);
  }

  Future<int> get length => _serialized(() async => (await _load()).length);

  /// Snapshot of queued writes (for offline catalogue progress overlays).
  Future<List<Map<String, dynamic>>> pending() => _serialized(() async {
    return [for (final item in await _load()) Map<String, dynamic>.from(item)];
  });

  /// Whether a later write for the same method+path should replace an earlier one.
  static bool replacesPrior(String method, String path) {
    if (method == 'PUT' &&
        RegExp(r'^audiobooks/\d+/playback-state$').hasMatch(path)) {
      return true;
    }
    if (method != 'POST') return false;
    return RegExp(r'^books/\d+/(location|progress)$').hasMatch(path);
  }

  Future<void> drop(String method, String path) => _serialized(() async {
    final items = await _load();
    final next = [
      for (final item in items)
        if (item['method'] != method || item['path'] != path) item,
    ];
    if (next.length != items.length) await _save(next);
  });

  Future<void> recordLocationSave(int bookId, DateTime at) =>
      _serialized(() async {
        final saves = await _loadSaves();
        saves['$bookId'] = at.toUtc().toIso8601String();
        await root.create(recursive: true);
        await _savesFile.writeAsString(jsonEncode(saves), flush: true);
      });

  /// Drop queued locations that would rewind a newer server row.
  Future<void> dropStaleLocations(
    List<Book> books,
    Map<int, DateTime> lastSaves,
  ) => _serialized(() async {
    final byId = {for (final book in books) book.id: book};
    final saves = {
      ...await _loadSaves(),
      ...{
        for (final entry in lastSaves.entries)
          '${entry.key}': entry.value.toUtc().toIso8601String(),
      },
    };
    final items = await _load();
    final next = <Map<String, dynamic>>[];
    for (final item in items) {
      final path = item['path'];
      final match = path is String
          ? RegExp(r'^books/(\d+)/location$').firstMatch(path)
          : null;
      if (item['method'] != 'POST' || match == null) {
        next.add(item);
        continue;
      }
      final id = int.parse(match.group(1)!);
      final book = byId[id];
      final body = item['body'];
      final queued = body is Map ? body['percentage'] : null;
      if (book == null || queued is! num) {
        next.add(item);
        continue;
      }
      final queuedAt = DateTime.tryParse('${item['enqueuedAt'] ?? ''}');
      final savedAt = DateTime.tryParse(saves[id.toString()] ?? '');
      if (shouldFlushQueuedLocation(
        queuedPercentage: queued.toDouble(),
        serverPercentage: book.percentage,
        queuedAt: queuedAt,
        lastSuccessfulSaveAt: savedAt,
      )) {
        next.add(item);
      }
    }
    if (next.length != items.length) await _save(next);
  });

  Future<Map<String, String>> _loadSaves() async {
    if (!await _savesFile.exists()) return {};
    try {
      final data = jsonDecode(await _savesFile.readAsString());
      if (data is! Map) return {};
      return {
        for (final entry in data.entries)
          if (entry.key is String && entry.value is String)
            entry.key as String: entry.value as String,
      };
    } on FormatException {
      return {};
    }
  }

  /// Client errors that should not block later queue items forever.
  static bool isDroppableClientFailure(Object error) {
    if (error is! Exception) return false;
    // ShelfException is the only typed API failure we see from flush callers.
    final status = _statusCodeOf(error);
    if (status == null) return false;
    // Keep auth / rate-limit / timeout-ish codes for retry.
    // 409 can succeed after a revision reload. 413 means the payload is too
    // large for this server; keep it queued until the limit is raised.
    if (status == 401 ||
        status == 408 ||
        status == 409 ||
        status == 413 ||
        status == 429) {
      return false;
    }
    return status >= 400 && status < 500;
  }

  /// True when the rest of the queue should wait for a later flush.
  ///
  /// Network, auth, rate-limit, and 5xx failures apply to every write. A 409 or
  /// 413 belongs to one item, so later sessions and locations can still send.
  static bool blocksLaterWrites(Object error) {
    if (isDroppableClientFailure(error)) return false;
    final status = _statusCodeOf(error);
    return status != 409 && status != 413;
  }

  static int? _statusCodeOf(Object error) {
    try {
      final dynamic e = error;
      final code = e.statusCode;
      return code is int ? code : null;
    } catch (_) {
      return null;
    }
  }

  Future<void> enqueue({
    required String method,
    required String path,
    Map<String, dynamic>? body,
  }) => _serialized(() async {
    final items = await _load();
    if (replacesPrior(method, path)) {
      items.removeWhere(
        (item) => item['method'] == method && item['path'] == path,
      );
    }
    items.add({
      'method': method,
      'path': path,
      'body': body,
      'enqueuedAt': DateTime.now().toUtc().toIso8601String(),
    });
    await _save(items);
  });

  /// Sends queued writes in order.
  ///
  /// Network, auth, rate-limit, and 5xx failures stop the flush and keep the
  /// failing item plus the rest. Droppable 4xx responses discard that item and
  /// continue. A 409 or 413 keeps that item queued and still sends later writes
  /// so one oversized or conflicting payload cannot stall the whole outbox.
  Future<int> flush(
    Future<void> Function(
      String method,
      String path,
      Map<String, dynamic>? body,
    )
    send,
  ) => _serialized(() async {
    final items = await _load();
    if (items.isEmpty) return 0;
    final remaining = <Map<String, dynamic>>[];
    var sent = 0;
    var stopped = false;
    for (final item in items) {
      if (stopped) {
        remaining.add(item);
        continue;
      }
      final method = item['method'];
      final path = item['path'];
      if (method is! String || path is! String) {
        // Drop corrupt rows.
        continue;
      }
      final rawBody = item['body'];
      final body = rawBody is Map ? Map<String, dynamic>.from(rawBody) : null;
      try {
        await send(method, path, body);
        sent += 1;
      } catch (error) {
        if (isDroppableClientFailure(error)) {
          // Discard and continue.
          continue;
        }
        remaining.add(item);
        if (blocksLaterWrites(error)) {
          stopped = true;
        }
      }
    }
    if (sent > 0 || remaining.length != items.length) {
      await _save(remaining);
    }
    return sent;
  });
}
