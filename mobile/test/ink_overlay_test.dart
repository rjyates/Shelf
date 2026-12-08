import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shelf_mobile/eink_refresh.dart';
import 'package:shelf_mobile/ink_overlay.dart';
import 'package:shelf_mobile/ink_stroke.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const channel = MethodChannel('shelf.eink/refresh');

  Future<EinkRefresh> acceleratedRefresh({
    dynamic beginInkResult = false,
    String backend = 'ratta_pw',
  }) async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          if (call.method == 'probe') return backend;
          if (call.method == 'beginInk') return beginInkResult;
          return null;
        });
    final refresh = EinkRefresh(channel: channel);
    expect(await refresh.ensureReady(), backend);
    return refresh;
  }

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
  });

  test('inkNativeOwnsPen keys off hostLive, not isAccelerated', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    try {
      final refresh = await acceleratedRefresh(beginInkResult: false);
      expect(refresh.isAccelerated, isTrue);

      // Attach failed / not live — Flutter must still own the pen.
      expect(await refresh.beginInk(), isFalse);
      expect(refresh.hostLive, isFalse);
      expect(inkNativeOwnsPen(refresh), isFalse);

      // Live host — Flutter must not double-capture.
      refresh.hostLive = true;
      expect(refresh.isAccelerated, isTrue);
      expect(inkNativeOwnsPen(refresh), isTrue);

      expect(inkNativeOwnsPen(null), isFalse);
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  });

  testWidgets(
    'stylus completes a stroke when accelerated but host is not live',
    (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      try {
        final refresh = await acceleratedRefresh(beginInkResult: false);
        await refresh.beginInk();
        expect(refresh.isAccelerated, isTrue);
        expect(refresh.hostLive, isFalse);

        final completed = <InkStroke>[];
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: SizedBox(
                width: 300,
                height: 400,
                child: InkOverlay(
                  enabled: true,
                  strokes: const [],
                  refresh: refresh,
                  onStrokeComplete: completed.add,
                ),
              ),
            ),
          ),
        );
        await tester.pump();

        final gesture = await tester.startGesture(
          const Offset(80, 120),
          kind: PointerDeviceKind.stylus,
        );
        await gesture.moveBy(const Offset(60, 40));
        await gesture.moveBy(const Offset(40, 20));
        await gesture.up();
        await tester.pump();

        expect(completed, hasLength(1));
        expect(completed.single.points.length, greaterThanOrEqualTo(2));
      } finally {
        debugDefaultTargetPlatformOverride = null;
      }
    },
  );

  test('surface backend uses same hostLive ownership gate', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    try {
      final refresh = await acceleratedRefresh(
        beginInkResult: true,
        backend: 'surface',
      );
      expect(refresh.usesOemRefresh, isFalse);
      expect(await refresh.beginInk(), isTrue);
      expect(inkNativeOwnsPen(refresh), isTrue);
      refresh.hostLive = false;
      expect(inkNativeOwnsPen(refresh), isFalse);
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  });

  testWidgets('stylus is ignored by Flutter while hostLive', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    try {
      final refresh = await acceleratedRefresh();
      refresh.hostLive = true;

      final completed = <InkStroke>[];
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SizedBox(
              width: 300,
              height: 400,
              child: InkOverlay(
                enabled: true,
                strokes: const [],
                refresh: refresh,
                onStrokeComplete: completed.add,
              ),
            ),
          ),
        ),
      );
      await tester.pump();

      final gesture = await tester.startGesture(
        const Offset(80, 120),
        kind: PointerDeviceKind.stylus,
      );
      await gesture.moveBy(const Offset(60, 40));
      await gesture.up();
      await tester.pump();

      expect(completed, isEmpty);
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  });
}
