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

/// Shelf mark + status cue beside the filter control; tap starts a sync.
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
      icon: SizedBox(
        width: 28,
        height: 28,
        child: Stack(
          alignment: Alignment.center,
          children: [
            ColorFiltered(
              colorFilter: ColorFilter.mode(tint, BlendMode.srcIn),
              child: Image.asset(
                'assets/icon/app_icon.png',
                width: 24,
                height: 24,
                filterQuality: FilterQuality.medium,
                errorBuilder: (_, _, _) => Icon(
                  Icons.menu_book_outlined,
                  size: 24,
                  color: tint,
                ),
              ),
            ),
            if (status == SyncLinkStatus.syncing)
              Positioned(
                right: 0,
                bottom: 0,
                child: SizedBox(
                  width: 10,
                  height: 10,
                  child: CircularProgressIndicator(
                    strokeWidth: 1.5,
                    color: ink,
                  ),
                ),
              )
            else if (status == SyncLinkStatus.offline ||
                status == SyncLinkStatus.unreachable)
              Positioned(
                right: 0,
                bottom: 0,
                child: Icon(
                  Icons.close,
                  size: 11,
                  color: ink,
                ),
              )
            else if (status == SyncLinkStatus.pending)
              Positioned(
                right: 0,
                bottom: 0,
                child: Icon(
                  Icons.north_east,
                  size: 11,
                  color: ink,
                ),
              )
            else
              Positioned(
                right: 0,
                bottom: 0,
                child: Icon(
                  Icons.check,
                  size: 11,
                  color: ink,
                ),
              ),
          ],
        ),
      ),
    );
  }
}
