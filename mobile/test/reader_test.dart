import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:shelf_mobile/api.dart';

const _digest =
    'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa';

void main() {
  test('reads the shared EPUB contract fixture', () {
    final book = Book.fromJson(
      jsonDecode(File('../protocol/fixtures/epub-book.json').readAsStringSync())
          as Map<String, dynamic>,
    );
    expect(book.totalPages, isNull);
    expect(book.percentage, 0.5);
    expect(book.isEpub, isTrue);
    expect(book.digest, isNotNull);
  });
  test('EPUB entries use percentage without inventing page counts', () {
    final book = Book.fromJson({
      'id': 1,
      'title': 'Test EPUB',
      'author': 'Tests',
      'total_pages': null,
      'pages_read': 0,
      'format': 'epub',
      'digest': _digest,
      'percentage': 0.42,
    });
    expect(book.isEpub, isTrue);
    expect(book.totalPages, isNull);
    expect(book.percentage, 0.42);
    expect(
      () => Book.fromJson({
        'id': 1,
        'title': 'Bad',
        'author': '',
        'total_pages': null,
        'pages_read': 0,
        'format': 'epub',
        'digest': _digest,
        'percentage': 2,
      }),
      throwsA(isA<ShelfException>()),
    );
  });

  test('progressPercent floors like the web library (not round)', () {
    // Hitchhiker's on consus: 0.029343 → web 2%, old mobile round → 3%.
    expect(progressPercent(0.029343), 2);
    expect(progressPercent(0.0), 0);
    expect(progressPercent(0.999), 99);
    expect(progressPercent(1.0), 100);
    expect(progressPercent(0.5), 50);
  });

  test('library blurb uses average progress instead of EPUB pages_read', () {
    expect(libraryReadingBlurb([]), '0 books');
    expect(
      libraryReadingBlurb([
        Book.fromJson({
          'id': 1,
          'title': 'A',
          'author': 'B',
          'total_pages': null,
          'pages_read': 0,
          'format': 'epub',
          'digest': _digest,
          'percentage': 0,
        }),
      ]),
      '1 books',
    );
    expect(
      libraryReadingBlurb([
        Book.fromJson({
          'id': 1,
          'title': 'A',
          'author': 'B',
          'total_pages': null,
          'pages_read': 0,
          'format': 'epub',
          'digest': _digest,
          'percentage': 0.5,
        }),
        Book.fromJson({
          'id': 2,
          'title': 'C',
          'author': 'D',
          'total_pages': 100,
          'pages_read': 25,
        }),
      ]),
      '2 books · 37% average progress',
    );
  });

  test('in progress excludes zero-percent open books', () {
    final neverOpened = Book.fromJson({
      'id': 1,
      'title': 'A',
      'author': 'B',
      'total_pages': null,
      'pages_read': 0,
      'format': 'epub',
      'digest': _digest,
      'percentage': 0,
      'reading_status': 'open',
    });
    final mid = Book.fromJson({
      'id': 2,
      'title': 'C',
      'author': 'D',
      'total_pages': null,
      'pages_read': 0,
      'format': 'epub',
      'digest': _digest,
      'percentage': 0.4,
      'position': 'epubcfi(/6/2!)',
      'reading_status': 'open',
    });
    final done = Book.fromJson({
      'id': 3,
      'title': 'E',
      'author': 'F',
      'total_pages': null,
      'pages_read': 0,
      'format': 'epub',
      'digest': _digest,
      'percentage': 1,
      'reading_status': 'finished',
    });
    expect(bookIsInProgress(neverOpened), isFalse);
    expect(bookIsNeverStarted(neverOpened), isTrue);
    expect(bookIsInProgress(mid), isTrue);
    expect(bookIsNeverStarted(mid), isFalse);
    expect(bookIsInProgress(done), isFalse);
    expect(bookIsNeverStarted(done), isFalse);
    expect(continueReadingBooks([neverOpened, mid, done]), [mid]);
  });
}
