import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shelf_mobile/eink_refresh.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const channel = MethodChannel('shelf.eink/refresh');
  final log = <MethodCall>[];

  setUp(() {
    log.clear();
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          log.add(call);
          if (call.method == 'probe') return 'ratta_pw';
          if (call.method == 'diagnose') {
            return <String, Object?>{
              'backend': 'ratta_pw',
              'path': 'shelf_surface_overlay',
              'oem_refresh': true,
              'golden': 'nomad',
            };
          }
          // Native beginInk returns whether the host attached.
          if (call.method == 'beginInk') return true;
          return null;
        });
  });

  tearDown(() {
    debugDefaultTargetPlatformOverride = null;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
  });

  test(
    'probe selects accelerated backend and beginInk talks to channel',
    () async {
      final refresh = EinkRefresh(channel: channel);
      expect(await refresh.ensureReady(), 'ratta_pw');
      expect(refresh.isAccelerated, isTrue);
      final diag = await refresh.diagnose();
      expect(diag, containsPair('backend', 'ratta_pw'));
      expect(diag, containsPair('oem_refresh', true));
      expect(diag, containsPair('golden', 'nomad'));
      expect(await refresh.beginInk(), isTrue);
      expect(refresh.hostLive, isTrue);
      expect(refresh.usesOemRefresh, isTrue);
      await refresh.clearInkLayer();
      await refresh.endInk();
      expect(log.map((c) => c.method), [
        'probe',
        'diagnose',
        'probe', // beginInk re-probe
        'beginInk',
        'clearInk',
        'endInk',
      ]);
      expect(refresh.hostLive, isFalse);
    },
  );

  test('surface backend is accelerated without OEM knobs', () async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          log.add(call);
          if (call.method == 'probe') return 'surface';
          if (call.method == 'beginInk') return true;
          return null;
        });
    final refresh = EinkRefresh(channel: channel);
    expect(await refresh.ensureReady(), 'surface');
    expect(refresh.isAccelerated, isTrue);
    expect(refresh.usesOemRefresh, isFalse);
    expect(await refresh.beginInk(), isTrue);
    expect(refresh.hostLive, isTrue);
  });

  test('beginInk false keeps Flutter canvas ownership', () async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          if (call.method == 'probe') return 'ratta_pw';
          if (call.method == 'beginInk') return false;
          return null;
        });
    final refresh = EinkRefresh(channel: channel);
    expect(await refresh.ensureReady(), 'ratta_pw');
    expect(refresh.isAccelerated, isTrue);
    expect(await refresh.beginInk(), isFalse);
    expect(refresh.hostLive, isFalse);
  });

  test(
    'beginInk null must not claim hostLive (legacy channel contract)',
    () async {
      // Old Dart code set hostLive=true on any non-throwing invoke, even when
      // Kotlin returned null — that skipped Flutter capture with no live host.
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            if (call.method == 'probe') return 'ratta_pw';
            if (call.method == 'beginInk') return null;
            return null;
          });
      final refresh = EinkRefresh(channel: channel);
      expect(await refresh.ensureReady(), 'ratta_pw');
      expect(await refresh.beginInk(), isFalse);
      expect(refresh.hostLive, isFalse);
    },
  );

  test('channel errors keep noop-safe drawing path', () async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          if (call.method == 'probe') return 'noop';
          throw PlatformException(code: 'missing');
        });
    final refresh = EinkRefresh(channel: channel);
    expect(await refresh.ensureReady(), 'noop');
    expect(await refresh.beginInk(), isFalse);
    expect(refresh.isAccelerated, isFalse);
    expect(refresh.hostLive, isFalse);
  });

  test('beginInk re-probe upgrades cached noop to surface', () async {
    var probes = 0;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          if (call.method == 'probe') {
            probes += 1;
            // Cold probe: no stylus yet. beginInk re-probe: stylus present.
            return probes == 1 ? 'noop' : 'surface';
          }
          if (call.method == 'beginInk') return true;
          return null;
        });
    final refresh = EinkRefresh(channel: channel);
    expect(await refresh.ensureReady(), 'noop');
    expect(refresh.isAccelerated, isFalse);
    expect(await refresh.beginInk(), isTrue);
    expect(refresh.backend, 'surface');
    expect(refresh.isAccelerated, isTrue);
    expect(refresh.usesOemRefresh, isFalse);
    expect(refresh.hostLive, isTrue);
  });
}
