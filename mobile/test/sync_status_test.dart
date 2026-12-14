import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shelf_mobile/sync_status.dart';

void main() {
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

  test('Material cloud glyphs map to each sync link state', () {
    expect(syncStatusIcon(SyncLinkStatus.online), Icons.cloud_done_outlined);
    expect(syncStatusIcon(SyncLinkStatus.offline), Icons.cloud_off_outlined);
    expect(
      syncStatusIcon(SyncLinkStatus.unreachable),
      Icons.cloud_off_outlined,
    );
    expect(syncStatusIcon(SyncLinkStatus.pending), Icons.cloud_upload_outlined);
    expect(syncStatusIcon(SyncLinkStatus.syncing), Icons.cloud_sync_outlined);
  });

  testWidgets('online sync button shows cloud_done, not an image asset', (
    tester,
  ) async {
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
    expect(find.byType(Image), findsNothing);
    expect(find.byIcon(Icons.cloud_done_outlined), findsOneWidget);
  });

  testWidgets('syncing shows a spinner instead of a static glyph', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SyncStatusButton(
            status: SyncLinkStatus.syncing,
            onPressed: () {},
          ),
        ),
      ),
    );
    expect(find.byType(CircularProgressIndicator), findsOneWidget);
    expect(find.byIcon(Icons.cloud_sync_outlined), findsNothing);
  });
}
