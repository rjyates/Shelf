import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shelf_mobile/api.dart';
import 'package:shelf_mobile/cover_cache.dart';

class _CoverApi extends ShelfApi {
  _CoverApi({this.onFetch}) : super(Uri.parse('https://example.invalid'));

  /// Return bytes, or throw [ShelfException] / return null.
  Future<List<int>?> Function(int bookId)? onFetch;
  final fetched = <int>[];

  @override
  Future<List<int>?> fetchBookCover(int bookId) async {
    fetched.add(bookId);
    final handler = onFetch;
    if (handler == null) return null;
    return handler(bookId);
  }
}

/// Tiny valid 1×1 PNG so Image.file can decode in widget tests.
final _png1x1 = <int>[
  0x89,
  0x50,
  0x4e,
  0x47,
  0x0d,
  0x0a,
  0x1a,
  0x0a,
  0x00,
  0x00,
  0x00,
  0x0d,
  0x49,
  0x48,
  0x44,
  0x52,
  0x00,
  0x00,
  0x00,
  0x01,
  0x00,
  0x00,
  0x00,
  0x01,
  0x08,
  0x02,
  0x00,
  0x00,
  0x00,
  0x90,
  0x77,
  0x53,
  0xde,
  0x00,
  0x00,
  0x00,
  0x0c,
  0x49,
  0x44,
  0x41,
  0x54,
  0x08,
  0xd7,
  0x63,
  0xf8,
  0xcf,
  0xc0,
  0x00,
  0x00,
  0x00,
  0x03,
  0x00,
  0x01,
  0x00,
  0x05,
  0xfe,
  0xd4,
  0xef,
  0x00,
  0x00,
  0x00,
  0x00,
  0x49,
  0x45,
  0x4e,
  0x44,
  0xae,
  0x42,
  0x60,
  0x82,
];

void main() {
  late Directory temp;

  setUp(() async {
    temp = await Directory.systemTemp.createTemp('shelf-cover-');
  });

  tearDown(() async {
    if (await temp.exists()) await temp.delete(recursive: true);
  });

  test('ensure persists cover bytes under covers/{id}.cover', () async {
    final api = _CoverApi(onFetch: (_) async => [1, 2, 3, 4]);
    final cache = CoverCache(temp);
    final file = await cache.ensure(api, 42);
    expect(file, isNotNull);
    expect(file!.path, endsWith('/covers/42.cover'));
    expect(await file.readAsBytes(), [1, 2, 3, 4]);
    expect(await cache.has(42), isTrue);
    expect(api.fetched, [42]);
  });

  test('ensure reuses local file without hitting the network', () async {
    final cache = CoverCache(temp);
    final warm = cache.fileFor(7);
    await warm.parent.create(recursive: true);
    await warm.writeAsBytes([9, 9, 9], flush: true);

    final api = _CoverApi(onFetch: (_) async => [1]);
    final file = await cache.ensure(api, 7);
    expect(await file!.readAsBytes(), [9, 9, 9]);
    expect(api.fetched, isEmpty);
  });

  test('refresh keeps prior cover when the server is unreachable', () async {
    final cache = CoverCache(temp);
    final warm = cache.fileFor(3);
    await warm.parent.create(recursive: true);
    await warm.writeAsBytes([5, 5], flush: true);

    final api = _CoverApi(onFetch: (_) async => null);
    final file = await cache.refresh(api, 3);
    expect(file, isNotNull);
    expect(await file!.readAsBytes(), [5, 5]);
    expect(await cache.has(3), isTrue);
  });

  test('refresh overwrites with new bytes when fetch succeeds', () async {
    final cache = CoverCache(temp);
    final warm = cache.fileFor(3);
    await warm.parent.create(recursive: true);
    await warm.writeAsBytes([5, 5], flush: true);

    final api = _CoverApi(onFetch: (_) async => [8, 8, 8]);
    final file = await cache.refresh(api, 3);
    expect(await file!.readAsBytes(), [8, 8, 8]);
  });

  test('prefetchMissing fills gaps and continues after one failure', () async {
    final cache = CoverCache(temp);
    final warm = cache.fileFor(1);
    await warm.parent.create(recursive: true);
    await warm.writeAsBytes([1], flush: true);

    final api = _CoverApi(
      onFetch: (id) async {
        if (id == 2) throw ShelfException('down');
        if (id == 3) return [3, 3, 3];
        return null;
      },
    );
    await cache.prefetchMissing(api, [1, 2, 3, 0, -1]);
    expect(await cache.has(1), isTrue);
    expect(await cache.has(2), isFalse);
    expect(await cache.has(3), isTrue);
    // Existing id skipped; invalid ids ignored; failed id still attempted.
    expect(api.fetched, [2, 3]);
  });

  test('ensure returns null without writing when fetch is empty', () async {
    final api = _CoverApi(onFetch: (_) async => null);
    final cache = CoverCache(temp);
    expect(await cache.ensure(api, 9), isNull);
    expect(await cache.has(9), isFalse);
    expect(await cache.fileFor(9).exists(), isFalse);
  });

  test('ensure ignores invalid book ids', () async {
    final api = _CoverApi(onFetch: (_) async => _png1x1);
    final cache = CoverCache(temp);
    expect(await cache.ensure(api, 0), isNull);
    expect(await cache.ensure(api, -3), isNull);
    expect(api.fetched, isEmpty);
  });

  testWidgets('BookCoverImage shows placeholder when hasCover is false', (
    tester,
  ) async {
    final api = _CoverApi();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: BookCoverImage(
            api: api,
            bookId: 11,
            hasCover: false,
            cache: CoverCache(temp),
            placeholder: const Icon(Icons.broken_image, key: Key('ph')),
          ),
        ),
      ),
    );
    await tester.pump();
    expect(find.byKey(const Key('ph')), findsOneWidget);
    expect(find.byType(Image), findsNothing);
    expect(api.fetched, isEmpty);
  });
}
