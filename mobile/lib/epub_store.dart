import 'dart:io';

/// Local imported-file bytes keyed by catalogue id (+ content digest when known).
class EpubStore {
  EpubStore(this.root);
  final Directory root;

  Directory get _dir => Directory('${root.path}/epubs');

  static String extensionFor({
    bool isPdf = false,
    bool isCbz = false,
    String? format,
  }) {
    switch (format) {
      case 'mp3':
      case 'm4b':
      case 'opus':
      case 'ogg':
      case 'flac':
        return format!;
      case 'audiozip':
        return 'zip';
      case 'audiolist':
        return 'json';
      case 'pdf':
        return 'pdf';
      case 'cbz':
      case 'cbr':
      case 'cb7':
      case 'djvu':
        return 'cbz';
    }
    if (isCbz) return 'cbz';
    if (isPdf) return 'pdf';
    return 'epub';
  }

  /// Prefer `{id}-{digest}.ext` so a reused catalogue id cannot open stale bytes.
  File fileFor(int bookId, {String extension = 'epub', String? digest}) {
    final name = (digest != null && digest.isNotEmpty)
        ? '$bookId-$digest.$extension'
        : '$bookId.$extension';
    return File('${_dir.path}/$name');
  }

  Future<bool> has(int bookId, {String extension = 'epub', String? digest}) =>
      fileFor(bookId, extension: extension, digest: digest).exists();

  Future<void> save(
    int bookId,
    List<int> bytes, {
    String extension = 'epub',
    String? digest,
  }) async {
    if (bookId < 1) {
      throw ArgumentError.value(bookId, 'bookId');
    }
    await _dir.create(recursive: true);
    if (digest != null && digest.isNotEmpty) {
      await _purgeStale(bookId, extension: extension, keepDigest: digest);
    }
    await fileFor(
      bookId,
      extension: extension,
      digest: digest,
    ).writeAsBytes(bytes, flush: true);
  }

  /// Download [write] straight into the cache file (for multi‑GB books).
  Future<void> saveViaDownload(
    int bookId,
    Future<void> Function(File dest) write, {
    String extension = 'epub',
    String? digest,
  }) async {
    if (bookId < 1) {
      throw ArgumentError.value(bookId, 'bookId');
    }
    await _dir.create(recursive: true);
    if (digest != null && digest.isNotEmpty) {
      await _purgeStale(bookId, extension: extension, keepDigest: digest);
    }
    final dest = fileFor(bookId, extension: extension, digest: digest);
    await write(dest);
  }

  Future<void> remove(
    int bookId, {
    String extension = 'epub',
    String? digest,
  }) async {
    if (extension == 'json') {
      await removeAudiolist(bookId, digest: digest);
    }
    if (digest != null && digest.isNotEmpty) {
      await _purgeStale(bookId, extension: extension, keepDigest: '');
      return;
    }
    final file = fileFor(bookId, extension: extension);
    if (await file.exists()) {
      await file.delete();
    }
  }

  /// Drop legacy `{id}.ext` and other `{id}-*.ext` copies for this book.
  Future<void> _purgeStale(
    int bookId, {
    required String extension,
    required String keepDigest,
  }) async {
    if (!await _dir.exists()) return;
    final legacy = File('${_dir.path}/$bookId.$extension');
    if (await legacy.exists()) {
      await legacy.delete();
    }
    final prefix = '$bookId-';
    final suffix = '.$extension';
    await for (final entity in _dir.list()) {
      if (entity is! File) continue;
      final name = entity.uri.pathSegments.last;
      if (!name.startsWith(prefix) || !name.endsWith(suffix)) continue;
      final mid = name.substring(prefix.length, name.length - suffix.length);
      if (mid.isEmpty || mid == keepDigest) continue;
      await entity.delete();
    }
  }

  /// Per-track cache for split-folder `audiolist` books.
  Directory audiolistDir(int bookId, {String? digest}) {
    final name = (digest != null && digest.isNotEmpty)
        ? '$bookId-$digest'
        : '$bookId';
    return Directory('${_dir.path}/audiolist/$name');
  }

  File audiolistCompleteMarker(int bookId, {String? digest}) =>
      File('${audiolistDir(bookId, digest: digest).path}/.complete');

  Future<bool> hasAudiolist(int bookId, {String? digest}) =>
      audiolistCompleteMarker(bookId, digest: digest).exists();

  File audiolistTrackFile(
    int bookId,
    String assetId,
    String format, {
    String? digest,
  }) {
    final ext = format.isEmpty ? 'mp3' : format;
    return File('${audiolistDir(bookId, digest: digest).path}/$assetId.$ext');
  }

  /// Resolve a cached track by asset id (any extension).
  Future<File?> audiolistTrackForAsset(
    int bookId,
    String assetId, {
    String? digest,
  }) async {
    final dir = audiolistDir(bookId, digest: digest);
    if (!await dir.exists()) return null;
    await for (final entity in dir.list()) {
      if (entity is! File) continue;
      final name = _entryName(entity.path);
      if (name.startsWith('$assetId.')) return entity;
    }
    return null;
  }

  Future<void> markAudiolistComplete(int bookId, {String? digest}) async {
    final dir = audiolistDir(bookId, digest: digest);
    await dir.create(recursive: true);
    if (digest != null && digest.isNotEmpty) {
      await _purgeStaleAudiolist(bookId, keepDigest: digest);
    }
    await audiolistCompleteMarker(
      bookId,
      digest: digest,
    ).writeAsString('1', flush: true);
  }

  Future<void> removeAudiolist(int bookId, {String? digest}) async {
    final dir = audiolistDir(bookId, digest: digest);
    if (await dir.exists()) {
      await dir.delete(recursive: true);
    }
    // Also drop the undigested legacy folder when clearing a digest key.
    if (digest != null && digest.isNotEmpty) {
      final legacy = audiolistDir(bookId);
      if (await legacy.exists()) {
        await legacy.delete(recursive: true);
      }
    }
  }

  Future<void> _purgeStaleAudiolist(
    int bookId, {
    required String keepDigest,
  }) async {
    final root = Directory('${_dir.path}/audiolist');
    if (!await root.exists()) return;
    final legacy = Directory('${root.path}/$bookId');
    if (await legacy.exists()) {
      await legacy.delete(recursive: true);
    }
    final prefix = '$bookId-';
    await for (final entity in root.list()) {
      if (entity is! Directory) continue;
      final name = _entryName(entity.path);
      if (!name.startsWith(prefix)) continue;
      final mid = name.substring(prefix.length);
      if (mid.isEmpty || mid == keepDigest) continue;
      await entity.delete(recursive: true);
    }
  }

  static String _entryName(String path) {
    final normalized = path.endsWith('/') || path.endsWith(r'\')
        ? path.substring(0, path.length - 1)
        : path;
    final i = normalized.lastIndexOf(Platform.pathSeparator);
    return i < 0 ? normalized : normalized.substring(i + 1);
  }
}
