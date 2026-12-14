import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:shelf_mobile/achievement_watch.dart';
import 'package:shelf_mobile/api.dart';

void main() {
  test('pollNew returns only freshly earned keys after warm', () async {
    final dir = await Directory.systemTemp.createTemp('shelf-ach-');
    final first = {
      'categories': [
        {
          'achievements': [
            {
              'key': 'first_session',
              'name': 'First Sitting',
              'description': 'Record your first reading session.',
              'rarity': 'common',
              'earned': true,
            },
          ],
        },
      ],
    };
    final second = {
      'categories': [
        {
          'achievements': [
            {
              'key': 'first_session',
              'name': 'First Sitting',
              'description': 'Record your first reading session.',
              'rarity': 'common',
              'earned': true,
            },
            {
              'key': 'sessions_10',
              'name': 'Ten Sittings',
              'description': 'Log ten reading sessions.',
              'rarity': 'common',
              'earned': true,
            },
          ],
        },
      ],
    };
    final api = _FakeAchievementsApi(first);
    final watch = AchievementWatch(api, root: dir);
    await watch.warm();
    expect(await watch.pollNew(), isEmpty);

    api.payload = second;
    final fresh = await watch.pollNew();
    expect(fresh, hasLength(1));
    expect(fresh.first.key, 'sessions_10');
    expect(fresh.first.name, 'Ten Sittings');

    await dir.delete(recursive: true);
  });

  test('first poll without warm baselines quietly', () async {
    final dir = await Directory.systemTemp.createTemp('shelf-ach-base-');
    final api = _FakeAchievementsApi({
      'categories': [
        {
          'achievements': [
            {
              'key': 'hours_10',
              'name': 'Ten Hours',
              'description': 'Read for ten hours.',
              'rarity': 'common',
              'earned': true,
            },
            {
              'key': 'formats_3',
              'name': 'Formats',
              'description': 'Three formats.',
              'rarity': 'common',
              'earned': true,
            },
          ],
        },
      ],
    });
    final watch = AchievementWatch(api, root: dir);
    expect(await watch.pollNew(), isEmpty);
    expect(await watch.pollNew(), isEmpty);

    api.payload = {
      'categories': [
        {
          'achievements': [
            {
              'key': 'hours_10',
              'name': 'Ten Hours',
              'description': 'Read for ten hours.',
              'rarity': 'common',
              'earned': true,
            },
            {
              'key': 'formats_3',
              'name': 'Formats',
              'description': 'Three formats.',
              'rarity': 'common',
              'earned': true,
            },
            {
              'key': 'first_session',
              'name': 'First Sitting',
              'description': 'Record your first reading session.',
              'rarity': 'common',
              'earned': true,
            },
          ],
        },
      ],
    };
    final fresh = await watch.pollNew();
    expect(fresh.map((e) => e.key), ['first_session']);

    await dir.delete(recursive: true);
  });
}

class _FakeAchievementsApi extends ShelfApi {
  _FakeAchievementsApi(this.payload)
    : super(Uri.parse('https://shelf.example'));

  Map<String, dynamic> payload;

  @override
  Future<Map<String, dynamic>> achievements() async => payload;
}
