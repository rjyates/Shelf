import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';

import 'achievement_toast.dart';
import 'api.dart';

/// Remembers previously earned achievement keys so we only toast new unlocks.
class AchievementWatch {
  AchievementWatch(this.api, {Directory? root}) : _root = root;

  final ShelfApi api;
  Directory? _root;
  Set<String>? _known;

  Future<Directory> _dir() async {
    if (_root != null) return _root!;
    final base = await getApplicationSupportDirectory();
    final dir = Directory('${base.path}/achievements');
    if (!await dir.exists()) await dir.create(recursive: true);
    _root = dir;
    return dir;
  }

  Future<File> _file() async => File('${(await _dir()).path}/known.json');

  Future<Set<String>> _load() async {
    if (_known != null) return _known!;
    try {
      final file = await _file();
      if (!await file.exists()) {
        _known = {};
        return _known!;
      }
      final raw = jsonDecode(await file.readAsString());
      if (raw is List) {
        _known = {for (final e in raw) e.toString()};
      } else {
        _known = {};
      }
    } catch (_) {
      _known = {};
    }
    return _known!;
  }

  Future<void> _save(Set<String> keys) async {
    _known = keys;
    final file = await _file();
    await file.writeAsString(jsonEncode(keys.toList()..sort()));
  }

  /// Seed known keys without toasting (call when opening the reader).
  Future<void> warm() async {
    try {
      final earned = await _fetchEarned();
      final known = await _load();
      if (known.isEmpty && earned.isNotEmpty) {
        await _save(earned.keys.toSet());
      }
    } catch (error) {
      debugPrint('achievement warm failed: $error');
    }
  }

  /// Evaluate achievements on the server and return newly unlocked ones.
  Future<List<AchievementUnlock>> pollNew() async {
    final earned = await _fetchEarned();
    final known = await _load();
    final fresh = <AchievementUnlock>[];
    for (final entry in earned.entries) {
      if (!known.contains(entry.key)) {
        fresh.add(entry.value);
      }
    }
    if (fresh.isNotEmpty || known.length != earned.length) {
      await _save(earned.keys.toSet());
    }
    return fresh;
  }

  Future<Map<String, AchievementUnlock>> _fetchEarned() async {
    final data = await api.achievements();
    final out = <String, AchievementUnlock>{};
    final cats = data['categories'];
    if (cats is! List) return out;
    for (final cat in cats) {
      if (cat is! Map) continue;
      final items = cat['achievements'];
      if (items is! List) continue;
      for (final item in items) {
        if (item is! Map) continue;
        if (item['earned'] != true) continue;
        final unlock = AchievementUnlock.fromJson(
          Map<String, dynamic>.from(item),
        );
        if (unlock.key.isEmpty) continue;
        out[unlock.key] = unlock;
      }
    }
    return out;
  }
}
