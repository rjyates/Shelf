import 'dart:async';

import 'package:flutter/material.dart';

class AchievementUnlock {
  const AchievementUnlock({
    required this.key,
    required this.name,
    required this.description,
    this.rarity = 'common',
  });

  final String key;
  final String name;
  final String description;
  final String rarity;

  factory AchievementUnlock.fromJson(Map<String, dynamic> json) {
    return AchievementUnlock(
      key: json['key']?.toString() ?? '',
      name: json['name']?.toString() ?? 'Achievement',
      description: json['description']?.toString() ?? '',
      rarity: json['rarity']?.toString() ?? 'common',
    );
  }
}

/// Xbox/Steam-shaped unlock banner: slides in above the current route (including
/// the reader sleep cover), tap or timeout to dismiss.
Future<void> showAchievementUnlocks(
  BuildContext context,
  List<AchievementUnlock> unlocks, {
  Duration display = const Duration(seconds: 4),
}) async {
  if (!context.mounted || unlocks.isEmpty) return;
  final overlay = Overlay.maybeOf(context, rootOverlay: true);
  for (final unlock in unlocks) {
    if (!context.mounted) return;
    if (overlay != null) {
      await _showOverlayBanner(overlay, unlock, display);
    } else {
      final messenger = ScaffoldMessenger.maybeOf(context);
      if (messenger != null) {
        messenger.hideCurrentSnackBar();
        final closed = messenger.showSnackBar(
          SnackBar(
            behavior: SnackBarBehavior.floating,
            backgroundColor: const Color(0xff111111),
            elevation: 0,
            margin: const EdgeInsets.fromLTRB(16, 0, 16, 24),
            padding: EdgeInsets.zero,
            duration: display,
            content: _AchievementBanner(unlock: unlock),
          ),
        );
        await closed.closed;
      }
    }
  }
}

Future<void> _showOverlayBanner(
  OverlayState overlay,
  AchievementUnlock unlock,
  Duration display,
) async {
  final done = Completer<void>();
  late OverlayEntry entry;
  Timer? timer;

  void dismiss() {
    timer?.cancel();
    if (!done.isCompleted) {
      entry.remove();
      done.complete();
    }
  }

  entry = OverlayEntry(
    builder: (ctx) => SafeArea(
      child: Align(
        alignment: Alignment.topCenter,
        child: Padding(
          padding: const EdgeInsets.only(top: 48, left: 16, right: 16),
          child: Material(
            color: Colors.transparent,
            child: GestureDetector(
              onTap: dismiss,
              child: _AchievementBanner(unlock: unlock),
            ),
          ),
        ),
      ),
    ),
  );
  overlay.insert(entry);
  timer = Timer(display, dismiss);
  await done.future;
}

class _AchievementBanner extends StatelessWidget {
  const _AchievementBanner({required this.unlock});

  final AchievementUnlock unlock;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      decoration: BoxDecoration(
        color: const Color(0xff111111),
        border: Border.all(color: const Color(0xffffffff), width: 1.5),
      ),
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 40,
            height: 40,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              border: Border.all(color: const Color(0xffffffff), width: 1.5),
            ),
            child: const Icon(
              Icons.emoji_events_outlined,
              color: Color(0xffffffff),
              size: 22,
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  'ACHIEVEMENT UNLOCKED',
                  style: TextStyle(
                    fontFamily: 'Plex',
                    fontSize: 11,
                    letterSpacing: 1.2,
                    color: Color(0xffffffff).withValues(alpha: 0.75),
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  unlock.name,
                  style: const TextStyle(
                    fontFamily: 'Instrument',
                    fontSize: 20,
                    color: Color(0xffffffff),
                  ),
                ),
                if (unlock.description.isNotEmpty) ...[
                  const SizedBox(height: 2),
                  Text(
                    unlock.description,
                    style: const TextStyle(
                      fontFamily: 'Plex',
                      fontSize: 13,
                      color: Color(0xffffffff),
                    ),
                  ),
                ],
                const SizedBox(height: 4),
                Text(
                  unlock.rarity.toUpperCase(),
                  style: TextStyle(
                    fontFamily: 'Plex',
                    fontSize: 10,
                    letterSpacing: 0.8,
                    color: Color(0xffffffff).withValues(alpha: 0.6),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
