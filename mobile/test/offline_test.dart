import 'dart:convert';
import 'dart:io';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shelf_mobile/api.dart';
import 'package:shelf_mobile/catalogue_cache.dart';
import 'package:shelf_mobile/connectivity.dart';
import 'package:shelf_mobile/cover_cache.dart';
import 'package:shelf_mobile/epub_store.dart';
import 'package:shelf_mobile/reader.dart';
import 'package:shelf_mobile/sync_outbox.dart';

void main() {
  late Directory temp;

  setUp(() async {
    temp = await Directory.systemTemp.createTemp('shelf-offline-');
  });

  tearDown(() async {
    if (await temp.exists()) await temp.delete(recursive: true);
  });

  test('epub store writes bytes keyed by book id', () async {
    final store = EpubStore(temp);
    expect(await store.has(7), isFalse);
    await store.save(7, [80, 75, 3, 4]);
    expect(await store.has(7), isTrue);
    expect(await store.fileFor(7).readAsBytes(), [80, 75, 3, 4]);
  });

  test('pdf store uses a .pdf extension beside epubs', () async {
    final store = EpubStore(temp);
    await store.save(9, [37, 80, 68, 70], extension: 'pdf');
    expect(await store.has(9, extension: 'pdf'), isTrue);
    expect(await store.has(9), isFalse);
    expect(store.fileFor(9, extension: 'pdf').path.endsWith('9.pdf'), isTrue);
  });

  test('cbz store uses a .cbz extension', () async {
    final store = EpubStore(temp);
    expect(EpubStore.extensionFor(isCbz: true), 'cbz');
    await store.save(3, [80, 75, 3, 4], extension: 'cbz');
    expect(await store.has(3, extension: 'cbz'), isTrue);
    expect(store.fileFor(3, extension: 'cbz').path.endsWith('3.cbz'), isTrue);
  });

  test('audiobook formats map to cache extensions', () {
    expect(EpubStore.extensionFor(format: 'm4b'), 'm4b');
    expect(EpubStore.extensionFor(format: 'mp3'), 'mp3');
    expect(EpubStore.extensionFor(format: 'opus'), 'opus');
    expect(EpubStore.extensionFor(format: 'flac'), 'flac');
    expect(EpubStore.extensionFor(format: 'audiozip'), 'zip');
    expect(EpubStore.extensionFor(format: 'audiolist'), 'json');
  });

  test('audiolist track cache marks complete and removes by digest', () async {
    final store = EpubStore(temp);
    const digest =
        'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa';
    expect(await store.hasAudiolist(4, digest: digest), isFalse);
    final track = store.audiolistTrackFile(4, '0', 'mp3', digest: digest);
    await track.parent.create(recursive: true);
    await track.writeAsBytes([1, 2, 3], flush: true);
    await store.markAudiolistComplete(4, digest: digest);
    expect(await store.hasAudiolist(4, digest: digest), isTrue);
    expect(
      await store.audiolistTrackForAsset(4, '0', digest: digest),
      isNotNull,
    );
    await store.removeAudiolist(4, digest: digest);
    expect(await store.hasAudiolist(4, digest: digest), isFalse);
  });

  test('digest keys prevent stale bytes when a book id is reused', () async {
    final store = EpubStore(temp);
    const oldDigest =
        '1111111111111111111111111111111111111111111111111111111111111111';
    const newDigest =
        '2222222222222222222222222222222222222222222222222222222222222222';
    await store.save(2, [1, 2, 3], extension: 'cbz', digest: oldDigest);
    expect(await store.has(2, extension: 'cbz', digest: oldDigest), isTrue);
    expect(await store.has(2, extension: 'cbz', digest: newDigest), isFalse);
    await store.save(2, [9, 9, 9], extension: 'cbz', digest: newDigest);
    expect(await store.has(2, extension: 'cbz', digest: oldDigest), isFalse);
    expect(
      await store.fileFor(2, extension: 'cbz', digest: newDigest).readAsBytes(),
      [9, 9, 9],
    );
  });

  test('outbox enqueues and flushes in order, keeping failures', () async {
    final outbox = SyncOutbox(temp);
    await outbox.enqueue(
      method: 'POST',
      path: 'books/1/progress',
      body: {'pages_read': 10},
    );
    await outbox.enqueue(
      method: 'POST',
      path: 'books/1/location',
      body: {'position': 'epubcfi(/6/2)', 'percentage': 0.2},
    );
    expect(await outbox.length, 2);

    final sent = <String>[];
    final flushed = await outbox.flush((method, path, body) async {
      sent.add('$method $path');
      if (path.endsWith('/location')) {
        throw ShelfException(
          'Could not reach your server. Check the address and connection.',
        );
      }
    });
    expect(flushed, 1);
    expect(sent, ['POST books/1/progress', 'POST books/1/location']);
    expect(await outbox.length, 1);

    final rest = await outbox.flush((method, path, body) async {
      sent.add('retry $method $path ${jsonEncode(body)}');
    });
    expect(rest, 1);
    expect(await outbox.length, 0);
    expect(sent.last, contains('books/1/location'));
  });

  test('outbox coalesces later location writes for the same book', () async {
    final outbox = SyncOutbox(temp);
    await outbox.enqueue(
      method: 'POST',
      path: 'books/7/location',
      body: {'position': 'epubcfi(/6/2)', 'percentage': 0.1},
    );
    await outbox.enqueue(
      method: 'POST',
      path: 'books/7/location',
      body: {'position': 'epubcfi(/6/4)', 'percentage': 0.3},
    );
    await outbox.enqueue(
      method: 'POST',
      path: 'books/8/sessions',
      body: {'durationSeconds': 12},
    );
    expect(await outbox.length, 2);
    final pending = await outbox.pending();
    expect(pending.first['path'], 'books/7/location');
    expect((pending.first['body'] as Map)['percentage'], 0.3);
    expect(pending.last['path'], 'books/8/sessions');
  });

  test('outbox drops permanent 4xx and continues later items', () async {
    final outbox = SyncOutbox(temp);
    await outbox.enqueue(
      method: 'POST',
      path: 'books/1/sessions',
      body: {'bad': true},
    );
    await outbox.enqueue(
      method: 'POST',
      path: 'books/1/location',
      body: {'position': 'epubcfi(/6/2)', 'percentage': 0.03},
    );
    final sent = <String>[];
    final flushed = await outbox.flush((method, path, body) async {
      sent.add(path);
      if (path.endsWith('/sessions')) {
        throw ShelfException('Invalid session.', statusCode: 400);
      }
    });
    expect(flushed, 1);
    expect(sent, ['books/1/sessions', 'books/1/location']);
    expect(await outbox.length, 0);
  });

  test('outbox keeps 401 items for retry', () async {
    final outbox = SyncOutbox(temp);
    await outbox.enqueue(
      method: 'POST',
      path: 'books/1/location',
      body: {'position': 'epubcfi(/6/2)', 'percentage': 0.03},
    );
    final flushed = await outbox.flush((method, path, body) async {
      throw ShelfException('Unauthorized', statusCode: 401);
    });
    expect(flushed, 0);
    expect(await outbox.length, 1);
  });

  test('ShelfHost outbox messages normalize API paths', () {
    final item = parseShelfHostOutbox(
      jsonEncode({
        'type': 'outbox',
        'method': 'POST',
        'path': '/api/v1/books/3/location',
        'body': {'position': 'epubcfi(/6/2)', 'percentage': 0.5},
      }),
    );
    expect(item?['path'], 'books/3/location');
    expect(item?['method'], 'POST');
    expect((item?['body'] as Map)['percentage'], 0.5);
    expect(parseShelfHostOutbox('close'), isNull);
    expect(
      parseShelfHostOutbox('{"type":"outbox","method":"GET","path":"books"}'),
      isNull,
    );
  });

  test('queue failures include transport and HTTP 5xx', () {
    expect(
      ShelfApi.isQueueFailure(
        ShelfException(
          'Could not reach your server. Check the address and connection.',
        ),
      ),
      isTrue,
    );
    expect(
      ShelfApi.isQueueFailure(ShelfException('boom', statusCode: 503)),
      isTrue,
    );
    expect(
      ShelfApi.isQueueFailure(ShelfException('bad', statusCode: 400)),
      isFalse,
    );
    expect(connectivityLooksOnline([ConnectivityResult.none]), isFalse);
    expect(connectivityLooksOnline([ConnectivityResult.wifi]), isTrue);
    expect(
      canReachShelfServer([
        ConnectivityResult.none,
      ], Uri.parse('http://127.0.0.1:8080')),
      isTrue,
    );
    expect(
      canReachShelfServer([
        ConnectivityResult.none,
      ], Uri.parse('https://shelf.example.com')),
      isFalse,
    );
  });

  test('catalogue cache round-trips imported books and works', () async {
    const digest =
        'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa';
    final book = Book.fromJson({
      'id': 11,
      'title': 'Candle',
      'author': 'Author',
      'total_pages': null,
      'pages_read': 0,
      'reading_status': 'open',
      'format': 'epub',
      'digest': digest,
      'percentage': 0.25,
      'position': 'epubcfi(/6/2!/4)',
      'has_cover': true,
    });
    final work = Work.fromJson({
      'id': 2,
      'epub_book_id': 11,
      'audio_book_id': 12,
      'status': 'ready',
      'progress': 1,
    });
    final cache = CatalogueCache(temp);
    await cache.save(books: [book], works: [work]);
    final loaded = await cache.load();
    expect(loaded, isNotNull);
    expect(loaded!.books.single.id, 11);
    expect(loaded.books.single.percentage, 0.25);
    expect(loaded.books.single.position, 'epubcfi(/6/2!/4)');
    expect(loaded.works.single.epubBookId, 11);
  });

  test('outbox location overlays update cached catalogue progress', () {
    const digest =
        'bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb';
    final books = [
      Book.fromJson({
        'id': 5,
        'title': 'Offline',
        'author': 'A',
        'total_pages': null,
        'pages_read': 0,
        'reading_status': 'open',
        'format': 'epub',
        'digest': digest,
        'percentage': 0.1,
        'position': 'epubcfi(/6/2)',
      }),
    ];
    final merged = applyOutboxToBooks(books, [
      {
        'method': 'POST',
        'path': 'books/5/location',
        'body': {'position': 'epubcfi(/6/4)', 'percentage': 0.55},
      },
    ]);
    expect(merged.single.percentage, 0.55);
    expect(merged.single.position, 'epubcfi(/6/4)');
  });

  test('cover cache keeps bytes under covers/ for offline display', () async {
    final cache = CoverCache(temp);
    expect(await cache.has(5), isFalse);
    final file = cache.fileFor(5);
    await file.parent.create(recursive: true);
    await file.writeAsBytes([137, 80, 78, 71], flush: true);
    expect(await cache.has(5), isTrue);
    expect(file.path.contains('${temp.path}/covers/'), isTrue);
    expect(await file.readAsBytes(), [137, 80, 78, 71]);
  });
}
