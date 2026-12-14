import 'dart:io';

import 'package:flutter/material.dart';

import 'achievement_watch.dart';
import 'android_update.dart';
import 'api.dart';
import 'display_profile.dart';
import 'insights_screen.dart';
import 'screensaver_prefs.dart';

const _ink = Color(0xff111111);
const _paper = Color(0xffffffff);
const _hairline = Color(0xff111111);

/// When true, shows the Android update block even off-device (widget tests).
@visibleForTesting
bool debugShowAndroidUpdateUi = false;

/// Full-page Settings reached from the library (or connect) gear.
class SettingsScreen extends StatefulWidget {
  const SettingsScreen({
    super.key,
    required this.profile,
    required this.onProfileChanged,
    this.api,
    this.achievements,
    this.onSignOut,
    this.onScanLibrary,
    this.onSyncMetadata,
  });

  final DisplayProfile profile;
  final Future<void> Function(DisplayProfile profile) onProfileChanged;

  /// When signed in, library maintenance + sign-out are available.
  final ShelfApi? api;
  final AchievementPresenter? achievements;
  final Future<void> Function()? onSignOut;
  final Future<void> Function()? onScanLibrary;
  final Future<void> Function()? onSyncMetadata;

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  late DisplayProfile _profile = widget.profile;
  int _idleMinutes = 5;
  var _loadingIdle = true;

  @override
  void initState() {
    super.initState();
    _loadIdle();
    final achievements = widget.achievements;
    if (achievements != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        achievements.check(context);
      });
    }
  }

  Future<void> _loadIdle() async {
    final minutes = await loadScreensaverIdleMinutes();
    if (!mounted) return;
    setState(() {
      _idleMinutes = minutes;
      _loadingIdle = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    final signedIn = widget.api != null;
    return Scaffold(
      appBar: AppBar(
        title: const Text('Settings'),
        bottom: const PreferredSize(
          preferredSize: Size.fromHeight(1),
          child: Divider(height: 1, thickness: 1.5, color: _hairline),
        ),
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(20, 16, 20, 40),
        children: [
          Text('Display', style: Theme.of(context).textTheme.titleMedium),
          const SizedBox(height: 8),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('E-ink display'),
            subtitle: const Text('Turns motion off for clearer refreshes.'),
            value: _profile == DisplayProfile.eink,
            activeThumbColor: _paper,
            activeTrackColor: _ink,
            inactiveThumbColor: _ink,
            inactiveTrackColor: _paper,
            trackOutlineColor: const WidgetStatePropertyAll(_ink),
            onChanged: (eink) async {
              final next = eink ? DisplayProfile.eink : DisplayProfile.lcd;
              await widget.onProfileChanged(next);
              if (mounted) setState(() => _profile = next);
            },
          ),
          const SizedBox(height: 24),
          Text(
            'Cover screensaver',
            style: Theme.of(context).textTheme.titleMedium,
          ),
          const SizedBox(height: 8),
          const Text(
            'Idle time in the reader before the book cover fills the screen.',
          ),
          const SizedBox(height: 12),
          if (_loadingIdle)
            const LinearProgressIndicator(minHeight: 2)
          else
            DropdownButtonFormField<int>(
              initialValue: _idleMinutes,
              decoration: const InputDecoration(labelText: 'Timeout'),
              items: [
                for (final minutes in screensaverIdleChoices)
                  DropdownMenuItem(
                    value: minutes,
                    child: Text(screensaverIdleLabel(minutes)),
                  ),
              ],
              onChanged: (minutes) async {
                if (minutes == null) return;
                await saveScreensaverIdleMinutes(minutes);
                if (mounted) setState(() => _idleMinutes = minutes);
              },
            ),
          if (Platform.isAndroid || debugShowAndroidUpdateUi) ...[
            const SizedBox(height: 28),
            Text('App updates', style: Theme.of(context).textTheme.titleMedium),
            const SizedBox(height: 8),
            const Text(
              'Checks GitHub Releases for a newer mobile-v APK. '
              'Stay on this page while it runs. If Android refuses an update, '
              'uninstall Shelf once and install again.',
            ),
            const SizedBox(height: 12),
            OutlinedButton(
              onPressed: () => runAndroidUpdateCheck(context),
              child: const Text('Check for updates'),
            ),
          ],
          if (signedIn) ...[
            const SizedBox(height: 28),
            Text('Reading', style: Theme.of(context).textTheme.titleMedium),
            const SizedBox(height: 8),
            ListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Insights'),
              subtitle: const Text('Streaks, pace, sessions, and achievements'),
              onTap: () {
                final api = widget.api;
                if (api == null) return;
                openInsightsScreen(
                  context: context,
                  api: api,
                  achievements: widget.achievements,
                );
              },
            ),
            const SizedBox(height: 28),
            Text('Library', style: Theme.of(context).textTheme.titleMedium),
            const SizedBox(height: 8),
            ListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Scan library folder'),
              subtitle: const Text('Import new files from configured roots'),
              onTap: widget.onScanLibrary == null
                  ? null
                  : () async {
                      await widget.onScanLibrary!();
                    },
            ),
            ListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Sync library metadata'),
              subtitle: const Text('Queue provider refresh for the catalogue'),
              onTap: widget.onSyncMetadata == null
                  ? null
                  : () async {
                      await widget.onSyncMetadata!();
                    },
            ),
            const SizedBox(height: 28),
            Text('Account', style: Theme.of(context).textTheme.titleMedium),
            const SizedBox(height: 8),
            OutlinedButton(
              onPressed: widget.onSignOut == null
                  ? null
                  : () async {
                      await widget.onSignOut!();
                    },
              child: const Text('Sign out'),
            ),
          ],
        ],
      ),
    );
  }
}

/// Opens [SettingsScreen]. Prefer this over the old settings dialog.
Future<void> openSettingsScreen({
  required BuildContext context,
  required DisplayProfile current,
  required Future<void> Function(DisplayProfile profile) onChosen,
  ShelfApi? api,
  AchievementPresenter? achievements,
  Future<void> Function()? onSignOut,
  Future<void> Function()? onScanLibrary,
  Future<void> Function()? onSyncMetadata,
}) {
  return Navigator.of(context).push<void>(
    MaterialPageRoute<void>(
      builder: (_) => SettingsScreen(
        profile: current,
        onProfileChanged: onChosen,
        api: api,
        achievements: achievements,
        onSignOut: onSignOut,
        onScanLibrary: onScanLibrary,
        onSyncMetadata: onSyncMetadata,
      ),
    ),
  );
}
