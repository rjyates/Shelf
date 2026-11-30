import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shelf_mobile/android_update.dart';

void main() {
  test('isNewerSemver compares dotted versions', () {
    expect(isNewerSemver('0.2.0', '0.1.0'), isTrue);
    expect(isNewerSemver('0.1.0', '0.1.0'), isFalse);
    expect(isNewerSemver('0.1.0', '0.2.0'), isFalse);
    expect(isNewerSemver('1.0.0', '0.9.9'), isTrue);
  });

  test('versionFromMobileTag reads mobile-v tags only', () {
    expect(versionFromMobileTag('mobile-v0.2.0'), '0.2.0');
    expect(versionFromMobileTag('server-v0.2.0'), isNull);
    expect(versionFromMobileTag('mobile-v'), isNull);
  });

  test('pickLatestMobileRelease ignores server tags and picks newest APK', () {
    final latest = pickLatestMobileRelease([
      {
        'tag_name': 'server-v0.9.0',
        'body': '',
        'assets': [
          {
            'name': 'compose.yaml',
            'browser_download_url': 'https://example/compose.yaml',
          },
        ],
      },
      {
        'tag_name': 'mobile-v0.1.0',
        'body': 'first',
        'assets': [
          {
            'name': 'app-release.apk',
            'browser_download_url': 'https://example/old.apk',
          },
        ],
      },
      {
        'tag_name': 'mobile-v0.2.0',
        'body': 'second',
        'assets': [
          {
            'name': 'app-release.apk',
            'browser_download_url': 'https://example/new.apk',
          },
          {
            'name': 'SHA256SUMS',
            'browser_download_url': 'https://example/SHA256SUMS',
          },
        ],
      },
    ]);
    expect(latest, isNotNull);
    expect(latest!.version, '0.2.0');
    expect(latest.tag, 'mobile-v0.2.0');
    expect(latest.apkUrl.toString(), 'https://example/new.apk');
    expect(latest.sha256SumsUrl.toString(), 'https://example/SHA256SUMS');
  });

  test('sha256ForApk reads the app-release.apk line', () {
    const sums = '''
# ignore
abc123 other.bin
0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef  app-release.apk
''';
    expect(
      sha256ForApk(sums),
      '0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef',
    );
    expect(sha256ForApk('nope'), isNull);
  });

  test('formatUpdateFailure maps timeout, permission, and signature cases', () {
    expect(formatUpdateFailure(TimeoutException('x')), contains('Timed out'));
    expect(
      formatUpdateFailure(const SocketException('Failed host lookup')),
      contains('Could not reach GitHub'),
    );
    expect(
      formatUpdateFailure(
        PlatformException(
          code: 'need_permission',
          message: 'Allow Shelf to install updates, then try again.',
        ),
      ),
      contains('Allow Shelf to install updates'),
    );
    expect(
      formatUpdateFailure(
        PlatformException(
          code: 'install_failed',
          message: 'INSTALL_FAILED_UPDATE_INCOMPATIBLE signatures do not match',
        ),
      ),
      contains('Uninstall Shelf once'),
    );
    expect(
      formatUpdateFailure(StateError('certificates do not match')),
      contains('Uninstall Shelf once'),
    );
  });
}
