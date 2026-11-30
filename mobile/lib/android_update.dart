import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';

/// GitHub Releases source for sideloaded Shelf Android APKs (`mobile-v*`).
const shelfGithubOwner = 'rjyates';
const shelfGithubRepo = 'Shelf';

const _apkChannel = MethodChannel('shelf.apk/install');

const _checkTimeout = Duration(seconds: 30);
const _downloadTimeout = Duration(minutes: 10);
const _sumsTimeout = Duration(seconds: 30);

class AppVersion {
  const AppVersion({required this.versionName, required this.versionCode});
  final String versionName;
  final int versionCode;
}

class MobileRelease {
  const MobileRelease({
    required this.version,
    required this.tag,
    required this.apkUrl,
    required this.body,
    this.sha256SumsUrl,
    this.buildNumber,
  });

  final String version;
  final String tag;
  final Uri apkUrl;
  final String body;
  final Uri? sha256SumsUrl;
  final int? buildNumber;
}

/// Compare dotted semver strings (`1.2.3`). Returns true when [remote] is newer.
bool isNewerSemver(String remote, String local) {
  final a = _semverParts(remote);
  final b = _semverParts(local);
  for (var i = 0; i < 3; i++) {
    if (a[i] != b[i]) return a[i] > b[i];
  }
  return false;
}

List<int> _semverParts(String raw) {
  final core = raw.split('+').first.split('-').first;
  final bits = core.split('.');
  return [
    for (var i = 0; i < 3; i++)
      i < bits.length ? (int.tryParse(bits[i]) ?? 0) : 0,
  ];
}

String? versionFromMobileTag(String tag) {
  if (!tag.startsWith('mobile-v')) return null;
  final version = tag.substring('mobile-v'.length).trim();
  return version.isEmpty ? null : version;
}

/// Pick the newest `mobile-v*` release that has an `app-release.apk` asset.
MobileRelease? pickLatestMobileRelease(List<dynamic> releasesJson) {
  MobileRelease? best;
  for (final entry in releasesJson) {
    if (entry is! Map) continue;
    final tag = entry['tag_name'] as String? ?? '';
    final version = versionFromMobileTag(tag);
    if (version == null) continue;
    final assets = entry['assets'];
    if (assets is! List) continue;
    Uri? apkUrl;
    Uri? sumsUrl;
    for (final asset in assets) {
      if (asset is! Map) continue;
      final name = asset['name'] as String? ?? '';
      final url = asset['browser_download_url'] as String?;
      if (url == null || url.isEmpty) continue;
      final uri = Uri.tryParse(url);
      if (uri == null) continue;
      if (name == 'app-release.apk' || name.endsWith('.apk')) {
        apkUrl ??= uri;
      }
      if (name == 'SHA256SUMS' || name.endsWith('SHA256SUMS')) {
        sumsUrl = uri;
      }
    }
    if (apkUrl == null) continue;
    final candidate = MobileRelease(
      version: version,
      tag: tag,
      apkUrl: apkUrl,
      body: (entry['body'] as String?) ?? '',
      sha256SumsUrl: sumsUrl,
      buildNumber: null,
    );
    if (best == null || isNewerSemver(candidate.version, best.version)) {
      best = candidate;
    }
  }
  return best;
}

String? sha256ForApk(String sumsText, {String assetName = 'app-release.apk'}) {
  for (final line in sumsText.split(RegExp(r'\r?\n'))) {
    final trimmed = line.trim();
    if (trimmed.isEmpty || trimmed.startsWith('#')) continue;
    final parts = trimmed.split(RegExp(r'\s+'));
    if (parts.length < 2) continue;
    final digest = parts.first.toLowerCase();
    final name = parts.last.split('/').last;
    if (name == assetName && RegExp(r'^[0-9a-f]{64}$').hasMatch(digest)) {
      return digest;
    }
  }
  return null;
}

/// Map platform/network failures to a short user-facing line.
String formatUpdateFailure(Object error) {
  if (error is TimeoutException) {
    return 'Timed out reaching GitHub. Check the network and try again.';
  }
  if (error is SocketException) {
    return 'Could not reach GitHub. Check the network and try again.';
  }
  if (error is PlatformException) {
    final code = error.code;
    final message = (error.message ?? '').trim();
    if (code == 'need_permission') {
      return message.isEmpty
          ? 'Allow Shelf to install updates, then try again.'
          : message;
    }
    final lower = '$code $message'.toLowerCase();
    if (lower.contains('signature') ||
        lower.contains('incompatible') ||
        lower.contains('update_incompatible') ||
        lower.contains('certificates')) {
      return 'This update is signed differently from the app on the device. '
          'Uninstall Shelf once, then install the new APK (or use adb install).';
    }
    if (message.isNotEmpty) return message;
    return code;
  }
  final text = error.toString();
  final lower = text.toLowerCase();
  if (lower.contains('signature') ||
      lower.contains('incompatible') ||
      lower.contains('update_incompatible') ||
      lower.contains('certificates')) {
    return 'This update is signed differently from the app on the device. '
        'Uninstall Shelf once, then install the new APK (or use adb install).';
  }
  return text;
}

class AndroidUpdateChecker {
  AndroidUpdateChecker({
    HttpClient? client,
    this.owner = shelfGithubOwner,
    this.repo = shelfGithubRepo,
    MethodChannel? channel,
  }) : _client = client ?? HttpClient(),
       _ownsClient = client == null,
       _channel = channel ?? _apkChannel;

  final HttpClient _client;
  final bool _ownsClient;
  final String owner;
  final String repo;
  final MethodChannel _channel;

  void close() {
    if (_ownsClient) _client.close(force: true);
  }

  Future<AppVersion?> installedVersion() async {
    if (!Platform.isAndroid) return null;
    try {
      final raw = await _channel.invokeMapMethod<String, Object?>('getVersion');
      if (raw == null) return null;
      final name = raw['versionName'] as String? ?? '';
      final code = raw['versionCode'];
      final versionCode = code is int ? code : int.tryParse('$code') ?? 0;
      if (name.isEmpty) return null;
      return AppVersion(versionName: name, versionCode: versionCode);
    } on MissingPluginException {
      return null;
    } on PlatformException {
      return null;
    }
  }

  Future<MobileRelease?> fetchLatest() async {
    return () async {
      final uri = Uri.https('api.github.com', '/repos/$owner/$repo/releases', {
        'per_page': '30',
      });
      final request = await _client.getUrl(uri);
      request.headers.set(
        HttpHeaders.acceptHeader,
        'application/vnd.github+json',
      );
      request.headers.set(HttpHeaders.userAgentHeader, 'ShelfMobile');
      final response = await request.close();
      final body = await response.transform(utf8.decoder).join();
      if (response.statusCode < 200 || response.statusCode >= 300) {
        throw StateError('GitHub releases HTTP ${response.statusCode}');
      }
      final decoded = jsonDecode(body);
      if (decoded is! List) {
        throw StateError('GitHub releases payload was not a list');
      }
      return pickLatestMobileRelease(decoded);
    }().timeout(
      _checkTimeout,
      onTimeout: () =>
          throw TimeoutException('GitHub releases check timed out'),
    );
  }

  /// Returns a newer release, or null when already up to date / unavailable.
  Future<MobileRelease?> checkForUpdate() async {
    final installed = await installedVersion();
    final latest = await fetchLatest();
    if (latest == null) return null;
    if (installed == null) return latest;
    if (!isNewerSemver(latest.version, installed.versionName)) return null;
    return latest;
  }

  Future<File> downloadApk(
    MobileRelease release, {
    void Function(int received, int? total)? onProgress,
  }) async {
    return () async {
      final dir = await getTemporaryDirectory();
      final file = File('${dir.path}/shelf-${release.version}.apk');
      final request = await _client.getUrl(release.apkUrl);
      request.headers.set(HttpHeaders.userAgentHeader, 'ShelfMobile');
      final response = await request.close();
      if (response.statusCode < 200 || response.statusCode >= 300) {
        throw StateError('APK download HTTP ${response.statusCode}');
      }
      final total = response.contentLength >= 0 ? response.contentLength : null;
      final sink = file.openWrite();
      var received = 0;
      await for (final chunk in response) {
        sink.add(chunk);
        received += chunk.length;
        onProgress?.call(received, total);
      }
      await sink.close();

      final expected = await _expectedSha256(release);
      if (expected != null) {
        final actual = (await sha256.bind(file.openRead()).first).toString();
        if (actual != expected) {
          await file.delete();
          throw StateError('APK checksum mismatch');
        }
      }
      return file;
    }().timeout(
      _downloadTimeout,
      onTimeout: () => throw TimeoutException('APK download timed out'),
    );
  }

  Future<String?> _expectedSha256(MobileRelease release) async {
    final sumsUrl = release.sha256SumsUrl;
    if (sumsUrl == null) return null;
    return () async {
      final request = await _client.getUrl(sumsUrl);
      request.headers.set(HttpHeaders.userAgentHeader, 'ShelfMobile');
      final response = await request.close();
      if (response.statusCode < 200 || response.statusCode >= 300) return null;
      final text = await response.transform(utf8.decoder).join();
      return sha256ForApk(text);
    }().timeout(_sumsTimeout, onTimeout: () => null);
  }

  Future<void> installApk(File apk) async {
    if (!Platform.isAndroid) {
      throw UnsupportedError('APK install is Android-only');
    }
    await _channel.invokeMethod<void>('installApk', {'path': apk.path});
  }
}

void _snack(ScaffoldMessengerState? messenger, String text) {
  if (messenger == null) return;
  messenger.hideCurrentSnackBar();
  messenger.showSnackBar(SnackBar(content: Text(text)));
}

/// Settings: check GitHub for a newer `mobile-v*` APK and install.
///
/// Call from a route that stays mounted (Settings page). Do not
/// `Navigator.pop` the caller before awaiting this — snackbars still work
/// via a captured messenger, but the update dialog needs a live context.
Future<void> runAndroidUpdateCheck(BuildContext context) async {
  if (!Platform.isAndroid) return;
  final messenger = ScaffoldMessenger.maybeOf(context);
  final checker = AndroidUpdateChecker();
  try {
    _snack(messenger, 'Checking for updates…');
    final installed = await checker.installedVersion();
    final latest = await checker.fetchLatest();
    if (latest == null) {
      _snack(messenger, 'No mobile release found on GitHub.');
      return;
    }
    final current = installed?.versionName ?? '';
    if (current.isNotEmpty && !isNewerSemver(latest.version, current)) {
      _snack(messenger, 'You are on the latest version ($current).');
      return;
    }
    if (!context.mounted) {
      _snack(
        messenger,
        'Update ${latest.version} is available. Open Settings → Check for updates again.',
      );
      return;
    }
    final go = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('Update to ${latest.version}?'),
        content: Text(
          current.isEmpty
              ? 'Download and install ${latest.tag} from GitHub Releases. '
                    'If Android refuses the install, uninstall Shelf once and try again.'
              : 'Installed $current → ${latest.version}. Shelf downloads the APK, '
                    'verifies the checksum when present, then opens the system installer. '
                    'If Android refuses the install, uninstall Shelf once and install again '
                    '(signing must match across releases).',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Not now'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Download'),
          ),
        ],
      ),
    );
    if (go != true) return;
    if (!context.mounted) {
      _snack(messenger, 'Download cancelled — open Settings and try again.');
      return;
    }

    final progress = ValueNotifier<double?>(null);
    final navigator = Navigator.of(context, rootNavigator: true);
    unawaited(
      showDialog<void>(
        context: context,
        barrierDismissible: false,
        builder: (context) => PopScope(
          canPop: false,
          child: AlertDialog(
            title: Text('Downloading ${latest.version}'),
            content: ValueListenableBuilder<double?>(
              valueListenable: progress,
              builder: (context, value, _) {
                final label = value == null
                    ? 'Starting…'
                    : '${(value * 100).clamp(0, 100).round()}%';
                return Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    LinearProgressIndicator(value: value),
                    const SizedBox(height: 12),
                    Text(label),
                  ],
                );
              },
            ),
          ),
        ),
      ),
    );

    late final File apk;
    try {
      var lastBucket = -1;
      apk = await checker.downloadApk(
        latest,
        onProgress: (received, total) {
          if (total == null || total <= 0) {
            progress.value = null;
            return;
          }
          final fraction = (received / total).clamp(0.0, 1.0);
          final bucket = (fraction * 20).floor();
          if (bucket != lastBucket || received >= total) {
            lastBucket = bucket;
            progress.value = fraction;
          }
        },
      );
    } finally {
      if (navigator.canPop()) navigator.pop();
      progress.dispose();
    }

    await checker.installApk(apk);
    _snack(messenger, 'Opening system installer…');
  } catch (error) {
    _snack(messenger, 'Update failed: ${formatUpdateFailure(error)}');
  } finally {
    checker.close();
  }
}
