import 'dart:convert';
import 'dart:io';

/// FIFO JSON queue for Shelf write APIs that fail while offline.
class SyncOutbox {
  SyncOutbox(this.root);
  final Directory root;

  File get _file => File('${root.path}/sync_outbox.json');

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

  Future<int> get length async => (await _load()).length;

  /// Snapshot of queued writes (for offline catalogue progress overlays).
  Future<List<Map<String, dynamic>>> pending() async => [
    for (final item in await _load()) Map<String, dynamic>.from(item),
  ];

  /// Whether a later write for the same method+path should replace an earlier one.
  static bool replacesPrior(String method, String path) {
    if (method != 'POST') return false;
    return RegExp(r'^books/\d+/(location|progress)$').hasMatch(path);
  }

  /// Client errors that should not block later queue items forever.
  static bool isDroppableClientFailure(Object error) {
    if (error is! Exception) return false;
    // ShelfException is the only typed API failure we see from flush callers.
    final status = _statusCodeOf(error);
    if (status == null) return false;
    // Keep auth / rate-limit / timeout-ish codes for retry.
    if (status == 401 || status == 408 || status == 429) return false;
    return status >= 400 && status < 500;
  }

  static int? _statusCodeOf(Object error) {
    try {
      // Avoid importing api.dart here (keeps outbox free of HTTP types).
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
  }) async {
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
  }

  /// Sends queued writes in order.
  ///
  /// Transient failures stop the flush and keep the failing item plus the rest.
  /// Droppable 4xx responses discard that item and continue so one bad write
  /// cannot block later location/progress forever.
  Future<int> flush(
    Future<void> Function(
      String method,
      String path,
      Map<String, dynamic>? body,
    )
    send,
  ) async {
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
        stopped = true;
      }
    }
    if (sent > 0 || remaining.length != items.length) {
      await _save(remaining);
    }
    return sent;
  }
}
