import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'ink_stroke.dart';

/// E-ink / tablet ink contract (M13).
///
/// Backends (native `probe`):
/// - `ratta_pw` — Nomad golden: [InkHostView] + SPEED/A2 + tip lead
/// - `surface` — generic stylus Android: [InkHostView] without OEM refresh
/// - `noop` — Flutter Canvas in [InkOverlay]
///
/// See `docs/research/m13-tablet-ink.md` and `docs/research/nomad-stylus.md`.
class EinkRefresh {
  EinkRefresh({MethodChannel? channel, EventChannel? strokes})
    : _channel = channel ?? const MethodChannel('shelf.eink/refresh'),
      _strokesChannel = strokes ?? const EventChannel('shelf.eink/strokes');

  final MethodChannel _channel;
  final EventChannel _strokesChannel;
  final _strokeController = StreamController<InkStroke>.broadcast();
  StreamSubscription<dynamic>? _strokeSub;
  var _backend = 'noop';
  var _ready = false;
  var hostLive = false;

  String get backend => _backend;

  /// True when a native Surface host may own mid-stroke (`surface` or `ratta_pw`).
  bool get isAccelerated => _backend != 'noop';

  /// True when SPEED/A2/tip-lead OEM knobs apply (Nomad).
  bool get usesOemRefresh => _backend == 'ratta_pw';

  /// Native-completed strokes (accelerated path).
  Stream<InkStroke> get nativeStrokes => _strokeController.stream;

  Map<String, Object?> lastDiagnose = const {};

  Future<String> ensureReady() async {
    if (_ready) return _backend;
    _ready = true;
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) {
      _backend = 'noop';
      return _backend;
    }
    try {
      final name = await _channel.invokeMethod<String>('probe');
      _backend = (name == null || name.isEmpty) ? 'noop' : name;
    } catch (_) {
      _backend = 'noop';
    }
    _ensureStrokeListen();
    return _backend;
  }

  void _ensureStrokeListen() {
    if (_strokeSub != null) return;
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) return;
    _strokeSub = _strokesChannel.receiveBroadcastStream().listen((raw) {
      if (raw is! Map) return;
      final stroke = InkStroke.fromJson(raw);
      if (stroke != null) _strokeController.add(stroke);
    }, onError: (_) {});
  }

  Future<Map<String, Object?>> diagnose() async {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) {
      lastDiagnose = const {'backend': 'noop'};
      return lastDiagnose;
    }
    try {
      final raw = await _channel.invokeMethod<dynamic>('diagnose');
      if (raw is Map) {
        lastDiagnose = {for (final e in raw.entries) e.key.toString(): e.value};
      } else {
        lastDiagnose = const {};
      }
    } catch (_) {
      lastDiagnose = const {};
    }
    return lastDiagnose;
  }

  /// [content] is the ink overlay in **physical** screen pixels
  /// (`left`, `top`, `width`, `height`) so the native host matches Flutter.
  ///
  /// Returns whether the native host attached. Callers must treat a false
  /// result as Flutter-canvas ink (do not assume [isAccelerated] means live).
  Future<bool> beginInk({Map<String, double>? content}) async {
    await ensureReady();
    hostLive = false;
    // Native beginInk re-probes; mirror so a late stylus upgrades noop → surface.
    await _refreshBackend();
    if (_backend == 'noop') return false;
    _ensureStrokeListen();
    try {
      final ok = await _channel.invokeMethod<dynamic>('beginInk', content);
      hostLive = ok == true;
    } catch (_) {
      hostLive = false;
    }
    return hostLive;
  }

  Future<void> _refreshBackend() async {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) {
      _backend = 'noop';
      return;
    }
    try {
      final name = await _channel.invokeMethod<String>('probe');
      _backend = (name == null || name.isEmpty) ? 'noop' : name;
    } catch (_) {
      _backend = 'noop';
    }
  }

  /// Count words currently visible in the Readium WebView (Android).
  /// Returns null when the WebView is unavailable or the platform is not Android.
  Future<int?> countVisibleWords() async {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) return null;
    try {
      final raw = await _channel.invokeMethod<dynamic>('countVisibleWords');
      if (raw is int) return raw;
      if (raw is num) return raw.toInt();
      return null;
    } catch (_) {
      return null;
    }
  }

  Future<void> clearInkLayer() async {
    if (_backend == 'noop') return;
    try {
      await _channel.invokeMethod<void>('clearInk');
    } catch (_) {}
  }

  /// `pen` | `eraser` | `select` — select pauses native capture so Flutter can hit-test.
  Future<void> setInkTool(String tool) async {
    if (_backend == 'noop') return;
    try {
      await _channel.invokeMethod<void>('setInkTool', tool);
    } catch (_) {}
  }

  Future<void> endInk() async {
    hostLive = false;
    if (_backend == 'noop') return;
    try {
      await _channel.invokeMethod<void>('endInk');
    } catch (_) {}
  }

  Future<void> dispose() async {
    await _strokeSub?.cancel();
    _strokeSub = null;
    await _strokeController.close();
  }
}
