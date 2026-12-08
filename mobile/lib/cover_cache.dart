import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';

import 'api.dart';

/// Durable book-cover bytes under the offline root (survives long offline).
class CoverCache {
  CoverCache(this.root);
  final Directory root;

  Directory get _dir => Directory('${root.path}/covers');

  File fileFor(int bookId) => File('${_dir.path}/$bookId.cover');

  Future<bool> has(int bookId) async {
    final file = fileFor(bookId);
    return await file.exists() && await file.length() > 0;
  }

  /// Return a local cover file, fetching from the server when missing.
  Future<File?> ensure(ShelfApi api, int bookId) async {
    if (bookId < 1) return null;
    final file = fileFor(bookId);
    if (await file.exists() && await file.length() > 0) return file;
    final bytes = await api.fetchBookCover(bookId);
    if (bytes == null || bytes.isEmpty) return null;
    await _dir.create(recursive: true);
    await file.writeAsBytes(bytes, flush: true);
    return file;
  }

  /// Refresh from the server when reachable; keep the prior file on failure.
  Future<File?> refresh(ShelfApi api, int bookId) async {
    if (bookId < 1) return null;
    final bytes = await api.fetchBookCover(bookId);
    final file = fileFor(bookId);
    if (bytes == null || bytes.isEmpty) {
      return await has(bookId) ? file : null;
    }
    await _dir.create(recursive: true);
    await file.writeAsBytes(bytes, flush: true);
    return file;
  }

  /// Fill missing covers after an online catalogue refresh (best-effort).
  Future<void> prefetchMissing(ShelfApi api, Iterable<int> bookIds) async {
    for (final id in bookIds) {
      if (id < 1) continue;
      if (await has(id)) continue;
      try {
        await ensure(api, id);
      } catch (_) {
        // Keep going — one bad cover must not stop the rest.
      }
    }
  }
}

/// Shows a cached cover when present; otherwise fetches once and persists it.
class BookCoverImage extends StatefulWidget {
  const BookCoverImage({
    super.key,
    required this.api,
    required this.bookId,
    required this.hasCover,
    this.cache,
    this.fit = BoxFit.cover,
    this.width,
    this.height,
    this.alignment = Alignment.center,
    this.placeholder,
  });

  final ShelfApi api;
  final int bookId;
  final bool hasCover;
  final CoverCache? cache;
  final BoxFit fit;
  final double? width;
  final double? height;
  final AlignmentGeometry alignment;
  final Widget? placeholder;

  @override
  State<BookCoverImage> createState() => _BookCoverImageState();
}

class _BookCoverImageState extends State<BookCoverImage> {
  File? _file;
  var _ready = false;
  Object? _loadToken;

  @override
  void initState() {
    super.initState();
    unawaited(_resolve());
  }

  @override
  void didUpdateWidget(covariant BookCoverImage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.bookId != widget.bookId ||
        oldWidget.hasCover != widget.hasCover ||
        oldWidget.cache?.root.path != widget.cache?.root.path) {
      unawaited(_resolve());
    }
  }

  Future<void> _resolve() async {
    final token = Object();
    _loadToken = token;
    if (!widget.hasCover) {
      if (!mounted || _loadToken != token) return;
      setState(() {
        _file = null;
        _ready = true;
      });
      return;
    }

    final cache = widget.cache;
    if (cache != null) {
      final existing = cache.fileFor(widget.bookId);
      if (await existing.exists() && await existing.length() > 0) {
        if (!mounted || _loadToken != token) return;
        setState(() {
          _file = existing;
          _ready = true;
        });
        return;
      }
      final ensured = await cache.ensure(widget.api, widget.bookId);
      if (!mounted || _loadToken != token) return;
      setState(() {
        _file = ensured;
        _ready = true;
      });
      return;
    }

    // No durable cache (should be rare) — one-shot network image.
    if (!mounted || _loadToken != token) return;
    setState(() {
      _file = null;
      _ready = true;
    });
  }

  Widget get _fallback =>
      widget.placeholder ??
      const ColoredBox(
        color: Color(0xffffffff),
        child: Icon(Icons.menu_book_outlined),
      );

  @override
  Widget build(BuildContext context) {
    if (!widget.hasCover) return _fallback;
    if (!_ready) {
      return SizedBox(
        width: widget.width,
        height: widget.height,
        child: _fallback,
      );
    }
    final file = _file;
    if (file != null) {
      return Image.file(
        file,
        width: widget.width,
        height: widget.height,
        fit: widget.fit,
        alignment: widget.alignment,
        errorBuilder: (_, error, stack) => _fallback,
      );
    }
    // Last resort when cache root was unavailable: try the live URL.
    return Image.network(
      widget.api.base
          .resolve('/api/v1/books/${widget.bookId}/cover')
          .toString(),
      headers: widget.api.readerHeaders,
      width: widget.width,
      height: widget.height,
      fit: widget.fit,
      alignment: widget.alignment,
      errorBuilder: (_, error, stack) => _fallback,
    );
  }
}
