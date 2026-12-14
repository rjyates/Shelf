import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shelf_mobile/sync_status.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('tooltips cover each sync link state', () {
    expect(syncStatusTooltip(SyncLinkStatus.online), contains('Connected'));
    expect(syncStatusTooltip(SyncLinkStatus.offline), contains('Offline'));
    expect(
      syncStatusTooltip(SyncLinkStatus.unreachable),
      contains('Cannot reach'),
    );
    expect(syncStatusTooltip(SyncLinkStatus.syncing), contains('Syncing'));
    expect(syncStatusTooltip(SyncLinkStatus.pending), contains('Pending'));
  });

  testWidgets(
    'sync button uses tintable foreground mark, not full black tile',
    (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SyncStatusButton(
              status: SyncLinkStatus.online,
              onPressed: () {},
            ),
          ),
        ),
      );
      final image = tester.widget<Image>(find.byType(Image));
      expect(image.image, isA<AssetImage>());
      expect(
        (image.image as AssetImage).assetName,
        'assets/icon/app_icon_foreground.png',
      );
      expect(find.byIcon(Icons.check), findsOneWidget);
    },
  );
}
