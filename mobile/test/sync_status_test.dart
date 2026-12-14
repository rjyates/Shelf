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
}
