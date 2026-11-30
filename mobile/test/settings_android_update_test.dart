import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shelf_mobile/display_profile.dart';
import 'package:shelf_mobile/settings_screen.dart';

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    debugShowAndroidUpdateUi = true;
  });

  tearDown(() {
    debugShowAndroidUpdateUi = false;
  });

  testWidgets('Check for updates stays on Settings (no pop-before-check)', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: SettingsScreen(
          profile: DisplayProfile.eink,
          onProfileChanged: (_) async {},
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Settings'), findsOneWidget);
    expect(find.text('Check for updates'), findsOneWidget);
    expect(
      find.textContaining('Stay on this page while it runs'),
      findsOneWidget,
    );

    await tester.ensureVisible(find.text('Check for updates'));
    await tester.tap(find.text('Check for updates'));
    await tester.pump();

    // Regress the mobile-v0.26.0 dialog path: never pop Settings before the
    // check finishes. Off-device Platform.isAndroid is false so the check
    // returns immediately — Settings must still be the current route.
    expect(find.text('Settings'), findsOneWidget);
    expect(find.text('Check for updates'), findsOneWidget);
  });
}
