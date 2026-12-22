import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:shelf_mobile/api.dart';
import 'package:shelf_mobile/catalogue_cache.dart';
import 'package:shelf_mobile/coalesced_save.dart';
import 'package:shelf_mobile/sync_outbox.dart';

void main() {
  test('a save that arrives while another is in flight still lands', () async {
    final saved = <int>[];
    final firstStarted = Completer<void>();
    final releaseFirst = Completer<void>();
    final gate = CoalescedSave<int>();

    final first = gate.submit(1, (value) async {
      saved.add(value);
      firstStarted.complete();
      await releaseFirst.future;
    });
    await firstStarted.future;
    final second = gate.submit(2, (value) async {
      saved.add(value);
    });
    releaseFirst.complete();
    await first;
    await second;

    expect(saved, [1, 2]);
  });

  test(
    'a successful location save drops the queued write for that book',
    () async {
      final temp = await Directory.systemTemp.createTemp('shelf-progress-');
      addTearDown(() => temp.delete(recursive: true));
      final outbox = SyncOutbox(temp);
      await outbox.enqueue(
        method: 'POST',
        path: 'books/142/location',
        body: {'position': 'epubcfi(/shelf-readium!old)', 'percentage': 0.03},
      );
      await outbox.drop('POST', 'books/142/location');
      expect(await outbox.pending(), isEmpty);
    },
  );

  test(
    'a queued location behind the server is not flushed after a later save',
    () {
      expect(
        shouldFlushQueuedLocation(
          queuedPercentage: 0.03,
          serverPercentage: 0.06,
          queuedAt: DateTime.utc(2026, 12, 21, 15),
          lastSuccessfulSaveAt: DateTime.utc(2026, 12, 22, 1, 10),
        ),
        isFalse,
      );
      expect(
        shouldFlushQueuedLocation(
          queuedPercentage: 0.03,
          serverPercentage: 0.06,
          queuedAt: DateTime.utc(2026, 12, 22, 2),
          lastSuccessfulSaveAt: DateTime.utc(2026, 12, 22, 1, 10),
        ),
        isTrue,
      );
      expect(
        shouldFlushQueuedLocation(
          queuedPercentage: 0.03,
          serverPercentage: 0.06,
          queuedAt: DateTime.utc(2026, 12, 21, 15),
          lastSuccessfulSaveAt: null,
        ),
        isFalse,
      );
    },
  );

  test(
    'stale queued location is removed before it can rewind the server row',
    () async {
      final temp = await Directory.systemTemp.createTemp('shelf-stale-');
      addTearDown(() => temp.delete(recursive: true));
      final outbox = SyncOutbox(temp);
      await outbox.enqueue(
        method: 'POST',
        path: 'books/142/location',
        body: {
          'position': 'epubcfi(/shelf-readium!chapter1)',
          'percentage': 0.03,
        },
      );
      const digest =
          'cccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccc';
      final books = [
        Book.fromJson({
          'id': 142,
          'title': 'Hitchhiker',
          'author': 'Douglas Adams',
          'total_pages': null,
          'pages_read': 0,
          'reading_status': 'open',
          'format': 'epub',
          'digest': digest,
          'percentage': 0.06,
          'position': 'epubcfi(/shelf-readium!chapter5)',
        }),
      ];
      await outbox.dropStaleLocations(books, const {});
      expect(await outbox.pending(), isEmpty);
      final merged = applyOutboxToBooks(books, await outbox.pending());
      expect(merged.single.percentage, 0.06);
      expect(merged.single.position, 'epubcfi(/shelf-readium!chapter5)');
    },
  );

  test('plain-text 413 keeps its status and stays queued', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    server.listen((request) async {
      await request.drain<void>();
      request.response.statusCode = 413;
      request.response.headers.contentType = ContentType.text;
      request.response.write(
        'Failed to buffer the request body: length limit exceeded',
      );
      await request.response.close();
    });
    final api = ShelfApi(Uri.parse('http://127.0.0.1:${server.port}'));
    addTearDown(api.close);
    try {
      await api.request(
        'books/142/annotations',
        method: 'POST',
        body: {'note': 'ink'},
      );
      fail('expected the oversized write to fail');
    } on ShelfException catch (error) {
      expect(error.statusCode, 413);
      expect(error.message, isNot(contains('Could not reach your server')));
      expect(ShelfApi.isQueueFailure(error), isTrue);
      expect(SyncOutbox.isDroppableClientFailure(error), isFalse);
      expect(SyncOutbox.blocksLaterWrites(error), isFalse);
    }
  });

  test(
    'a 413 annotation stays queued and later sessions still flush',
    () async {
      final temp = await Directory.systemTemp.createTemp('shelf-hol-');
      addTearDown(() => temp.delete(recursive: true));
      final outbox = SyncOutbox(temp);
      await outbox.enqueue(
        method: 'POST',
        path: 'books/142/annotations',
        body: {'style': 'ink', 'note': 'oversized'},
      );
      await outbox.enqueue(
        method: 'POST',
        path: 'books/142/sessions',
        body: {'durationSeconds': 12},
      );
      await outbox.enqueue(
        method: 'POST',
        path: 'books/142/location',
        body: {'position': 'epubcfi(/6/4)', 'percentage': 0.06},
      );
      final sent = <String>[];
      final flushed = await outbox.flush((method, path, body) async {
        sent.add(path);
        if (path.endsWith('/annotations')) {
          throw ShelfException('Request failed.', statusCode: 413);
        }
      });
      expect(flushed, 2);
      expect(sent, [
        'books/142/annotations',
        'books/142/sessions',
        'books/142/location',
      ]);
      final pending = await outbox.pending();
      expect(pending, hasLength(1));
      expect(pending.single['path'], 'books/142/annotations');
    },
  );

  test('a failed save still keeps a later coalesced value', () async {
    final saved = <int>[];
    final firstStarted = Completer<void>();
    final releaseFirst = Completer<void>();
    final gate = CoalescedSave<int>();

    final first = gate.submit(1, (value) async {
      firstStarted.complete();
      await releaseFirst.future;
      throw StateError('save failed');
    });
    await firstStarted.future;
    final second = gate.submit(2, (value) async {
      saved.add(value);
    });
    releaseFirst.complete();
    await first;
    await second;
    expect(saved, [2]);
  });

  test('enqueue during flush is not dropped', () async {
    final temp = await Directory.systemTemp.createTemp('shelf-lock-');
    addTearDown(() => temp.delete(recursive: true));
    final outbox = SyncOutbox(temp);
    await outbox.enqueue(
      method: 'POST',
      path: 'books/142/sessions',
      body: {'durationSeconds': 12},
    );
    final started = Completer<void>();
    final release = Completer<void>();
    final flushing = outbox.flush((method, path, body) async {
      started.complete();
      await release.future;
    });
    await started.future;
    final queued = outbox.enqueue(
      method: 'POST',
      path: 'books/142/location',
      body: {'position': 'epubcfi(/6/4)', 'percentage': 0.06},
    );
    release.complete();
    await flushing;
    await queued;
    final pending = await outbox.pending();
    expect(pending, hasLength(1));
    expect(pending.single['path'], 'books/142/location');
  });

  test('a network failure still stops later queued writes', () async {
    final temp = await Directory.systemTemp.createTemp('shelf-stop-');
    addTearDown(() => temp.delete(recursive: true));
    final outbox = SyncOutbox(temp);
    await outbox.enqueue(
      method: 'POST',
      path: 'books/142/annotations',
      body: {'style': 'ink'},
    );
    await outbox.enqueue(
      method: 'POST',
      path: 'books/142/sessions',
      body: {'durationSeconds': 12},
    );
    final sent = <String>[];
    final flushed = await outbox.flush((method, path, body) async {
      sent.add(path);
      throw ShelfException(
        'Could not reach your server. Check the address and connection.',
      );
    });
    expect(flushed, 0);
    expect(sent, ['books/142/annotations']);
    expect(await outbox.length, 2);
  });
}
