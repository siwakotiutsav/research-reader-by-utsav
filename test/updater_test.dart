import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:research_reader/core/utils/hash_utils.dart';
import 'package:research_reader/updater/github_updater.dart';

void main() {
  group('SemVer comparison', () {
    test('compares major, minor, patch, and prerelease tags accurately', () {
      final beta = SemVer.tryParse('v0.1.0-beta.1')!;
      final beta2 = SemVer.tryParse('0.1.0-beta.2')!;
      final rel01 = SemVer.tryParse('v0.1.0')!;
      final rel02 = SemVer.tryParse('v0.2.0')!;
      final rel10 = SemVer.tryParse('1.0.0+10')!;

      expect(beta2.isNewerThan(beta), isTrue);
      expect(rel01.isNewerThan(beta2), isTrue);
      expect(rel02.isNewerThan(rel01), isTrue);
      expect(rel10.isNewerThan(rel02), isTrue);
      expect(rel02.isNewerThan(rel02), isFalse);
      expect(beta.isNewerThan(rel02), isFalse);
    });
  });

  group('GitHubUpdater', () {
    test(
      'detects newer GitHub release and selects matching OS asset',
      () async {
        final mockClient = MockClient((req) async {
          expect(req.url.toString(), contains('/releases/latest'));
          return http.Response(
            jsonEncode({
              'tag_name': 'v0.3.0',
              'name': 'Research Reader by Utsav v0.3.0',
              'body': 'Performance improvements and new voices.',
              'html_url': 'https://github.com/siwakotiutsav/research-reader-by-utsav/releases/tag/v0.3.0',
              'assets': [
                {
                  'name': 'ResearchReader-0.3.0-Windows-x64-Setup.exe',
                  'browser_download_url': 'https://example.com/win.exe',
                  'size': 21000000,
                },
                {
                  'name': 'ResearchReader-0.3.0-Ubuntu-x64.deb',
                  'browser_download_url': 'https://example.com/ubuntu-x64.deb',
                  'size': 22000000,
                },
                {
                  'name': 'ResearchReader-0.3.0-Ubuntu-ARM64.deb',
                  'browser_download_url':
                      'https://example.com/ubuntu-arm64.deb',
                  'size': 24000000,
                },
                {
                  'name': 'ResearchReader-0.3.0-macOS-AppleSilicon.dmg',
                  'browser_download_url': 'https://example.com/mac.dmg',
                  'size': 30000000,
                },
                {
                  'name': 'ResearchReader-0.3.0-Android-arm64.apk',
                  'browser_download_url': 'https://example.com/android.apk',
                  'size': 58000000,
                },
                {
                  'name': 'SHA256SUMS.txt',
                  'browser_download_url': 'https://example.com/SHA256SUMS.txt',
                  'size': 512,
                },
              ],
            }),
            200,
          );
        });

        final updater = GitHubUpdater(httpClient: mockClient);

        final winRes = await updater.checkForUpdates(
          currentVersion: '0.2.0',
          targetPlatformOverride: 'windows',
          targetArchOverride: 'x64',
        );
        expect(winRes.isUpdateAvailable, isTrue);
        expect(winRes.latestVersion, '0.3.0');
        expect(
          winRes.matchingAsset?.name,
          'ResearchReader-0.3.0-Windows-x64-Setup.exe',
        );
        expect(winRes.checksumAsset?.name, 'SHA256SUMS.txt');

        final linuxArmRes = await updater.checkForUpdates(
          currentVersion: '0.2.0',
          targetPlatformOverride: 'linux',
          targetArchOverride: 'arm64',
        );
        expect(
          linuxArmRes.matchingAsset?.name,
          'ResearchReader-0.3.0-Ubuntu-ARM64.deb',
        );

        final upToDate = await updater.checkForUpdates(
          currentVersion: '0.3.0',
          targetPlatformOverride: 'macos',
        );
        expect(upToDate.isUpdateAvailable, isFalse);
        expect(
          upToDate.matchingAsset?.name,
          'ResearchReader-0.3.0-macOS-AppleSilicon.dmg',
        );
      },
    );

    test(
      'handles private/unavailable repository cleanly without throwing',
      () async {
        final mockClient = MockClient(
          (_) async => http.Response('Not Found', 404),
        );
        final updater = GitHubUpdater(httpClient: mockClient);

        final res = await updater.checkForUpdates(currentVersion: '0.2.0');
        expect(res.isUpdateAvailable, isFalse);
        expect(res.httpStatusCode, 404);
        expect(res.error, contains('404'));
        expect(res.diagnosticSummary, contains('HTTP 404'));
      },
    );

    test('matches dynamic OS/extension release assets (.msi, .AppImage, .apk) without fragile hardcoded filenames', () {
      final updater = GitHubUpdater();
      const dynamicAssets = [
        ReleaseAssetInfo(
          name: 'AppSetup-v2.0.0-x64.msi',
          downloadUrl: 'https://example.com/app.msi',
          sizeBytes: 20000000,
        ),
        ReleaseAssetInfo(
          name: 'ResearchReader-2.0.0-x86_64.AppImage',
          downloadUrl: 'https://example.com/app.AppImage',
          sizeBytes: 25000000,
        ),
        ReleaseAssetInfo(
          name: 'release-arm64-v8a.apk',
          downloadUrl: 'https://example.com/arm64.apk',
          sizeBytes: 58000000,
        ),
        ReleaseAssetInfo(
          name: 'release-armeabi-v7a.apk',
          downloadUrl: 'https://example.com/armv7.apk',
          sizeBytes: 46000000,
        ),
      ];

      expect(
        updater
            .selectAssetForPlatform(
              dynamicAssets,
              platformOverride: 'windows',
              archOverride: 'x64',
            )
            ?.name,
        'AppSetup-v2.0.0-x64.msi',
      );
      expect(
        updater
            .selectAssetForPlatform(
              dynamicAssets,
              platformOverride: 'linux',
              archOverride: 'x64',
            )
            ?.name,
        'ResearchReader-2.0.0-x86_64.AppImage',
      );
      expect(
        updater
            .selectAssetForPlatform(
              dynamicAssets,
              platformOverride: 'android',
              archOverride: 'arm64',
            )
            ?.name,
        'release-arm64-v8a.apk',
      );
    });

    test('verifies SHA-256 checksum on download and rejects tampered files', () async {
      final tempDir = await Directory.systemTemp.createTemp('rr_upd_');
      addTearDown(() async {
        if (await tempDir.exists()) await tempDir.delete(recursive: true);
      });

      final payload = utf8.encode('FAKE-INSTALLER-BINARY-PAYLOAD-V020');
      final tmpFile = File('${tempDir.path}/expected.bin');
      await tmpFile.writeAsBytes(payload);
      final expectedSha = await HashUtils.sha256File(tmpFile);

      final validClient = MockClient.streaming((req, _) async {
        if (req.url.toString().endsWith('SHA256SUMS.txt')) {
          final txt =
              '$expectedSha  ResearchReader-0.3.0-Windows-x64-Setup.exe\n';
          return http.StreamedResponse(Stream.value(utf8.encode(txt)), 200);
        }
        return http.StreamedResponse(Stream.value(payload), 200);
      });

      final updater = GitHubUpdater(httpClient: validClient);
      final downloaded = await updater.downloadAndVerifyInstaller(
        asset: const ReleaseAssetInfo(
          name: 'ResearchReader-0.3.0-Windows-x64-Setup.exe',
          downloadUrl: 'https://example.com/win.exe',
          sizeBytes: 34,
        ),
        checksumAsset: const ReleaseAssetInfo(
          name: 'SHA256SUMS.txt',
          downloadUrl: 'https://example.com/SHA256SUMS.txt',
          sizeBytes: 128,
        ),
        customDownloadDir: tempDir.path,
      );
      expect(downloaded.checksumVerified, isTrue);
      expect(downloaded.file.existsSync(), isTrue);

      // Tampered checksum must throw and remove file
      final badClient = MockClient.streaming((req, _) async {
        if (req.url.toString().endsWith('SHA256SUMS.txt')) {
          const badSum =
              '0000000000000000000000000000000000000000000000000000000000000000  ResearchReader-0.3.0-Windows-x64-Setup.exe\n';
          return http.StreamedResponse(Stream.value(utf8.encode(badSum)), 200);
        }
        return http.StreamedResponse(Stream.value(payload), 200);
      });
      final badUpdater = GitHubUpdater(httpClient: badClient);
      await expectLater(
        badUpdater.downloadAndVerifyInstaller(
          asset: const ReleaseAssetInfo(
            name: 'ResearchReader-0.3.0-Windows-x64-Setup.exe',
            downloadUrl: 'https://example.com/win.exe',
            sizeBytes: 34,
          ),
          checksumAsset: const ReleaseAssetInfo(
            name: 'SHA256SUMS.txt',
            downloadUrl: 'https://example.com/SHA256SUMS.txt',
            sizeBytes: 128,
          ),
          customDownloadDir: tempDir.path,
        ),
        throwsStateError,
      );
    });
  });
}
