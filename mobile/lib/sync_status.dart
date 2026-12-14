import 'package:flutter/material.dart';

/// Library AppBar connection / sync chrome.
enum SyncLinkStatus {
  /// Actively flushing outbox or refreshing from the server.
  syncing,

  /// Device reports no network (and not a loopback Shelf).
  offline,

  /// Network present but the server could not be reached.
  unreachable,

  /// Online with pending outbox items waiting to upload.
  pending,

  /// Online and caught up.
  online,
}

String syncStatusTooltip(SyncLinkStatus status) => switch (status) {
  SyncLinkStatus.syncing => 'Syncing with your server…',
  SyncLinkStatus.offline => 'Offline — tap to try syncing',
  SyncLinkStatus.unreachable => 'Cannot reach your server — tap to retry',
  SyncLinkStatus.pending => 'Pending changes — tap to sync',
  SyncLinkStatus.online => 'Connected — tap to sync',
};

/// Material cloud glyph for [status] — readable on e-ink without a tinted logo tile.
IconData syncStatusIcon(SyncLinkStatus status) => switch (status) {
  SyncLinkStatus.syncing => Icons.cloud_sync_outlined,
  SyncLinkStatus.offline => Icons.cloud_off_outlined,
  SyncLinkStatus.unreachable => Icons.cloud_off_outlined,
  SyncLinkStatus.pending => Icons.cloud_upload_outlined,
  SyncLinkStatus.online => Icons.cloud_done_outlined,
};

/// Connection / sync control beside the filter control; tap starts a sync.
class SyncStatusButton extends StatelessWidget {
  const SyncStatusButton({
    super.key,
    required this.status,
    required this.onPressed,
  });

  final SyncLinkStatus status;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    final ink = Theme.of(context).colorScheme.onSurface;
    final soft = ink.withValues(alpha: 0.45);
    final Color tint = switch (status) {
      SyncLinkStatus.syncing => ink,
      SyncLinkStatus.offline => soft,
      SyncLinkStatus.unreachable => ink,
      SyncLinkStatus.pending => ink,
      SyncLinkStatus.online => ink,
    };

    return IconButton(
      tooltip: syncStatusTooltip(status),
      onPressed: status == SyncLinkStatus.syncing ? null : onPressed,
      icon: status == SyncLinkStatus.syncing
          ? SizedBox(
              width: 24,
              height: 24,
              child: CircularProgressIndicator(strokeWidth: 2, color: tint),
            )
          : Icon(syncStatusIcon(status), size: 24, color: tint),
    );
  }
}
