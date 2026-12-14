import 'dart:convert';
import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:path_provider/path_provider.dart';

import 'achievement_toast.dart';
import 'api.dart';

/// Remembers previously earned achievement keys so we only toast new unlocks.
class AchievementWatch {
  // Named [root] stays public for tests; field stays private.
  // ignore: prefer_initializing_formals
  AchievementWatch(this.api, {Directory? root}) : _root = root;

  final ShelfApi api;
  Directory? _root;
  Set<String>? _known;
  var _primed = false;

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

  /// Seed known keys without toasting (call when the signed-in shell opens).
  Future<void> warm() async {
    try {
      final earned = await _fetchEarned();
      await _save(earned.keys.toSet());
      _primed = true;
    } catch (error) {
      debugPrint('achievement warm failed: $error');
    }
  }

  /// Evaluate achievements on the server and return newly unlocked ones.
  ///
  /// The first successful fetch with an empty local store is treated as a quiet
  /// baseline so a back-catalog of already-earned keys does not flood the UI.
  Future<List<AchievementUnlock>> pollNew() async {
    final earned = await _fetchEarned();
    final known = await _load();
    if (!_primed) {
      if (known.isEmpty) {
        await _save(earned.keys.toSet());
        _primed = true;
        return [];
      }
      _primed = true;
    }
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

/// App-shell helper: warm once, then toast unlocks on any screen that has a
/// [BuildContext] (library, reader, settings, insights, listen).
class AchievementPresenter {
  AchievementPresenter(ShelfApi api, {Directory? root})
    : watch = AchievementWatch(api, root: root);

  final AchievementWatch watch;
  Future<void>? _inflight;

  Future<void> warm() => watch.warm();

  /// Poll the server and show any newly earned unlocks on [context].
  Future<void> check(BuildContext context) {
    return _inflight ??= _check(context).whenComplete(() {
      _inflight = null;
    });
  }

  Future<void> _check(BuildContext context) async {
    try {
      final fresh = await watch.pollNew();
      if (!context.mounted || fresh.isEmpty) return;
      await showAchievementUnlocks(context, fresh);
    } catch (_) {
      // Achievements are best-effort chrome.
    }
  }
}
