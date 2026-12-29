import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../core/constants/app_constants.dart';
import '../core/utils/cancellation_token.dart';
import '../core/utils/hash_utils.dart';

/// Semantic Version (SemVer 2.0) parser and comparator.
class SemVer implements Comparable<SemVer> {
  const SemVer({
    required this.major,
    required this.minor,
    required this.patch,
    this.preRelease = '',
  });

  final int major;
  final int minor;
  final int patch;
  final String preRelease;

  bool get isPreRelease => preRelease.isNotEmpty;

  static SemVer? tryParse(String raw) {
    final cleaned = raw
        .trim()
        .replaceFirst(RegExp(r'^[vV]'), '')
        .split('+')
        .first;
    final match = RegExp(r'^(\d+)\.(\d+)\.(\d+)(?:-([0-9A-Za-z.\-]+))?$')
        .firstMatch(cleaned);
    if (match == null) return null;
    return SemVer(
      major: int.parse(match.group(1)!),
      minor: int.parse(match.group(2)!),
      patch: int.parse(match.group(3)!),
      preRelease: match.group(4) ?? '',
    );
  }

  @override
  int compareTo(SemVer other) {
    if (major != other.major) return major.compareTo(other.major);
    if (minor != other.minor) return minor.compareTo(other.minor);
    if (patch != other.patch) return patch.compareTo(other.patch);

    // Release version has higher precedence than pre-release of same M.m.p
    if (!isPreRelease && other.isPreRelease) return 1;
    if (isPreRelease && !other.isPreRelease) return -1;
    if (!isPreRelease && !other.isPreRelease) return 0;

    final aParts = preRelease.split('.');
    final bParts = other.preRelease.split('.');
    final len = aParts.length < bParts.length ? aParts.length : bParts.length;
    for (var i = 0; i < len; i++) {
      final aInt = int.tryParse(aParts[i]);
      final bInt = int.tryParse(bParts[i]);
      if (aInt != null && bInt != null) {
        if (aInt != bInt) return aInt.compareTo(bInt);
      } else if (aParts[i] != bParts[i]) {
        return aParts[i].compareTo(bParts[i]);
      }
    }
    return aParts.length.compareTo(bParts.length);
  }

  bool isNewerThan(SemVer current) => compareTo(current) > 0;

  @override
  String toString() => isPreRelease
      ? '$major.$minor.$patch-$preRelease'
      : '$major.$minor.$patch';
}

class ReleaseAssetInfo {
  const ReleaseAssetInfo({
    required this.name,
    required this.downloadUrl,
    required this.sizeBytes,
  });

  final String name;
  final String downloadUrl;
  final int sizeBytes;
}

class UpdateCheckResult {
  const UpdateCheckResult({
    required this.currentVersion,
    this.latestVersion,
    this.tagName,
    this.releaseName,
    this.releaseNotes,
    this.htmlUrl,
    this.httpStatusCode,
    this.checkedUrl = AppConstants.githubLatestReleaseApiUrl,
    this.totalAssetsFound = 0,
    this.isUpdateAvailable = false,
    this.matchingAsset,
    this.checksumAsset,
    this.error,
  });

  final String currentVersion;
  final String? latestVersion;
  final String? tagName;
  final String? releaseName;
  final String? releaseNotes;
  final String? htmlUrl;
  final int? httpStatusCode;
  final String checkedUrl;
  final int totalAssetsFound;
  final bool isUpdateAvailable;
  final ReleaseAssetInfo? matchingAsset;
  final ReleaseAssetInfo? checksumAsset;
  final String? error;

  String get diagnosticSummary {
    final parts = <String>[
      if (httpStatusCode != null) 'HTTP $httpStatusCode',
      'Current: v$currentVersion',
      if (tagName != null && tagName!.isNotEmpty) 'Latest: $tagName',
      if (matchingAsset != null)
        'Matched: ${matchingAsset!.name}'
      else if (totalAssetsFound > 0)
        'No OS asset matched ($totalAssetsFound assets in release)',
    ];
    return parts.join(' · ');
  }
}

class UpdateDownloadProgress {
  const UpdateDownloadProgress({required this.fraction, required this.stage});

  final double fraction;
  final String stage;
}

class InstallerLaunchResult {
  const InstallerLaunchResult({
    required this.launched,
    required this.message,
    this.needsPermission = false,
  });

  final bool launched;
  final String message;
  final bool needsPermission;
}

/// Built-in GitHub Releases auto-updater supporting:
/// - `GET /repos/siwakotiutsav/research-reader-by-utsav/releases/latest`
/// - Dynamic OS/extension asset matching (`.exe`/`.msi`, `.dmg`/`.pkg`,
///   `.AppImage`/`.deb`, `.apk` with ABI/arch scoring — zero fragile filenames)
/// - SemVer comparison & explicit diagnostic reporting (never silent failures)
/// - SHA-256 verification against `SHA256SUMS.txt` when present
/// - Desktop OS launcher & Android FileProvider APK self-installer
class GitHubUpdater {
  GitHubUpdater({http.Client? httpClient, MethodChannel? apkInstallerChannel})
    : _injectedClient = httpClient,
      _apkInstallerChannel =
          apkInstallerChannel ??
          const MethodChannel('com.utsav.research_reader/apk_installer');

  final http.Client? _injectedClient;
  final MethodChannel _apkInstallerChannel;

  Future<UpdateCheckResult> checkForUpdates({
    String currentVersion = AppConstants.version,
    String? targetPlatformOverride,
    String? targetArchOverride,
  }) async {
    final client = _injectedClient ?? http.Client();
    try {
      const headers = {
        'Accept': 'application/vnd.github+json',
        'User-Agent': 'ResearchReaderByUtsav/${AppConstants.version}',
      };
      var checkedUrl = AppConstants.githubLatestReleaseApiUrl;
      var resp = await client
          .get(Uri.parse(checkedUrl), headers: headers)
          .timeout(const Duration(seconds: 12));

      Map<String, dynamic>? releaseJson;

      if (resp.statusCode == 200) {
        releaseJson = jsonDecode(resp.body) as Map<String, dynamic>;
      } else if (resp.statusCode == 404) {
        checkedUrl = AppConstants.githubReleasesApiUrl;
        final listResp = await client
            .get(Uri.parse(checkedUrl), headers: headers)
            .timeout(const Duration(seconds: 12));
        if (listResp.statusCode == 200) {
          final items = jsonDecode(listResp.body) as List<dynamic>;
          if (items.isEmpty) {
            return UpdateCheckResult(
              currentVersion: currentVersion,
              httpStatusCode: listResp.statusCode,
              checkedUrl: checkedUrl,
              error: 'No published GitHub releases found yet (HTTP 200, 0 releases).',
            );
          }
          releaseJson = items.first as Map<String, dynamic>;
          resp = listResp;
        } else {
          return UpdateCheckResult(
            currentVersion: currentVersion,
            httpStatusCode: listResp.statusCode,
            checkedUrl: checkedUrl,
            error:
                'Unable to reach GitHub Releases (HTTP ${listResp.statusCode}). The repository may be private, offline, or temporarily unavailable.',
          );
        }
      } else if (resp.statusCode == 403) {
        return UpdateCheckResult(
          currentVersion: currentVersion,
          httpStatusCode: 403,
          checkedUrl: checkedUrl,
          error: 'GitHub API rate limit reached (HTTP 403). Please wait a few minutes and retry.',
        );
      } else {
        return UpdateCheckResult(
          currentVersion: currentVersion,
          httpStatusCode: resp.statusCode,
          checkedUrl: checkedUrl,
          error:
              'Update check failed with HTTP ${resp.statusCode} from $checkedUrl.',
        );
      }

      final tagName = releaseJson['tag_name'] as String? ?? '';
      final parsedLatest = SemVer.tryParse(tagName);
      final parsedCurrent = SemVer.tryParse(currentVersion);
      final isNewer =
          parsedLatest != null &&
          parsedCurrent != null &&
          parsedLatest.isNewerThan(parsedCurrent);

      final rawAssets = releaseJson['assets'] as List<dynamic>? ?? const [];
      final assets = rawAssets.map((a) {
        final m = a as Map<String, dynamic>;
        return ReleaseAssetInfo(
          name: m['name'] as String? ?? '',
          downloadUrl: m['browser_download_url'] as String? ?? '',
          sizeBytes: m['size'] as int? ?? 0,
        );
      }).toList();

      final matchingAsset = selectAssetForPlatform(
        assets,
        platformOverride: targetPlatformOverride,
        archOverride: targetArchOverride,
      );
      final checksumAsset = assets
          .where((a) => a.name.toUpperCase().contains('SHA256SUMS'))
          .firstOrNull;

      return UpdateCheckResult(
        currentVersion: currentVersion,
        latestVersion: parsedLatest?.toString() ?? tagName,
        tagName: tagName,
        releaseName: releaseJson['name'] as String? ?? tagName,
        releaseNotes: releaseJson['body'] as String? ?? '',
        htmlUrl: releaseJson['html_url'] as String? ?? AppConstants.repoUrl,
        httpStatusCode: resp.statusCode,
        checkedUrl: checkedUrl,
        totalAssetsFound: assets.length,
        isUpdateAvailable: isNewer,
        matchingAsset: matchingAsset,
        checksumAsset: checksumAsset,
      );
    } on SocketException catch (e) {
      return UpdateCheckResult(
        currentVersion: currentVersion,
        error:
            'Network unreachable (${e.message}). Connect to the internet to check for updates.',
      );
    } catch (e) {
      return UpdateCheckResult(
        currentVersion: currentVersion,
        error: 'Update check failed: $e',
      );
    } finally {
      if (_injectedClient == null) client.close();
    }
  }

  /// Dynamically selects the best matching release installer by OS/extension
  /// pattern and architecture score (never depends on hardcoded filenames).
  ReleaseAssetInfo? selectAssetForPlatform(
    List<ReleaseAssetInfo> assets, {
    String? platformOverride,
    String? archOverride,
  }) {
    final os = (platformOverride ?? Platform.operatingSystem).toLowerCase();
    final arch = (archOverride ?? _detectArch()).toLowerCase();
    final isArm64 = arch.contains('arm64') || arch.contains('aarch64');
    final isArm32 =
        !isArm64 && (arch.contains('armv7') || arch.contains('armeabi'));
    final isX64 =
        arch.contains('x64') ||
        arch.contains('x86_64') ||
        arch.contains('amd64');

    ReleaseAssetInfo? pickBest(
      List<ReleaseAssetInfo> candidates,
      int Function(String lowerName) scorer,
    ) {
      if (candidates.isEmpty) return null;
      candidates.sort(
        (a, b) =>
            scorer(b.name.toLowerCase())
                .compareTo(scorer(a.name.toLowerCase())),
      );
      return candidates.first;
    }

    if (os == 'windows') {
      final candidates = assets.where((a) {
        final n = a.name.toLowerCase();
        return n.endsWith('.exe') || n.endsWith('.msi') || n.endsWith('.msix');
      }).toList();
      return pickBest(candidates, (n) {
        var score = 0;
        if (n.endsWith('.exe') || n.endsWith('.msi')) score += 10;
        if (n.contains('setup') || n.contains('installer')) score += 4;
        if (isArm64 && n.contains('arm64')) score += 8;
        if (!isArm64 && (n.contains('x64') || n.contains('amd64'))) score += 8;
        return score;
      });
    }

    if (os == 'macos') {
      final candidates = assets.where((a) {
        final n = a.name.toLowerCase();
        return n.endsWith('.dmg') || n.endsWith('.pkg');
      }).toList();
      return pickBest(candidates, (n) {
        var score = 0;
        if (n.endsWith('.dmg')) score += 10;
        if (isArm64 &&
            (n.contains('arm64') ||
                n.contains('applesilicon') ||
                n.contains('silicon'))) {
          score += 8;
        }
        if (isX64 && (n.contains('intel') || n.contains('x64'))) score += 8;
        return score;
      });
    }

    if (os == 'linux') {
      final candidates = assets.where((a) {
        final n = a.name.toLowerCase();
        return n.endsWith('.appimage') ||
            n.endsWith('.deb') ||
            n.endsWith('.rpm');
      }).toList();
      return pickBest(candidates, (n) {
        var score = 0;
        if (n.endsWith('.deb')) score += 10;
        if (n.endsWith('.appimage')) score += 9;
        if (isArm64 && (n.contains('arm64') || n.contains('aarch64'))) {
          score += 12;
        } else if (!isArm64 &&
            (n.contains('x64') ||
                n.contains('amd64') ||
                n.contains('x86_64'))) {
          score += 12;
        }
        return score;
      });
    }

    if (os == 'android') {
      final candidates = assets
          .where((a) => a.name.toLowerCase().endsWith('.apk'))
          .toList();
      return pickBest(candidates, (n) {
        var score = 10;
        if (isArm32 && n.contains('armeabi-v7a')) {
          score += 15;
        } else if (isX64 && (n.contains('x86_64') || n.contains('x64'))) {
          score += 15;
        } else if (n.contains('arm64')) {
          // Modern Android phones & tablets (Pixel 10 Pro, Tab S10 FE) are arm64-v8a
          score += 15;
        } else if (n.contains('universal')) {
          score += 10;
        }
        return score;
      });
    }

    return null;
  }

  /// Parses `SHA256SUMS.txt` content into a `{filename: lowercase_sha256}` map.
  static Map<String, String> parseSha256Sums(String content) {
    final map = <String, String>{};
    for (final line in content.split('\n')) {
      final trimmed = line.trim();
      if (trimmed.isEmpty) continue;
      final match = RegExp(r'^([a-fA-F0-9]{64})\s+\*?(.+)$')
          .firstMatch(trimmed);
      if (match != null) {
        map[p.basename(match.group(2)!.trim())] = match.group(1)!.toLowerCase();
      }
    }
    return map;
  }

  /// Downloads the release asset, verifies its SHA-256 checksum if
  /// [checksumAsset] is available, and returns the verified local installer path.
  Future<({File file, bool checksumVerified})> downloadAndVerifyInstaller({
    required ReleaseAssetInfo asset,
    ReleaseAssetInfo? checksumAsset,
    void Function(UpdateDownloadProgress progress)? onProgress,
    CancellationToken? cancelToken,
    String? customDownloadDir,
  }) async {
    final token = cancelToken ?? CancellationToken();
    final client = _injectedClient ?? http.Client();
    token.addListener(() {
      if (_injectedClient == null) client.close();
    });

    final dirPath =
        customDownloadDir ??
        p.join((await getTemporaryDirectory()).path, 'research_reader_updates');
    final dir = Directory(dirPath);
    if (!await dir.exists()) await dir.create(recursive: true);
    final destFile = File(p.join(dir.path, asset.name));

    try {
      onProgress?.call(
        UpdateDownloadProgress(
          fraction: 0.02,
          stage: 'Connecting to ${asset.name}...',
        ),
      );
      final req = http.Request('GET', Uri.parse(asset.downloadUrl));
      req.headers['User-Agent'] =
          'ResearchReaderByUtsav/${AppConstants.version}';
      final resp = await client.send(req);
      if (resp.statusCode != 200) {
        throw HttpException(
          'Asset download failed with HTTP ${resp.statusCode} (${asset.downloadUrl})',
        );
      }

      final total = resp.contentLength ?? asset.sizeBytes;
      var received = 0;
      final sink = destFile.openWrite();
      try {
        await for (final chunk in resp.stream) {
          if (token.isCancelled) throw const CancelledException();
          sink.add(chunk);
          received += chunk.length;
          final frac = total > 0
              ? (received / total * 0.90).clamp(0.02, 0.90)
              : 0.5;
          final mb = (received / (1024 * 1024)).toStringAsFixed(1);
          onProgress?.call(
            UpdateDownloadProgress(
              fraction: frac,
              stage: 'Downloading ${asset.name} ($mb MB)...',
            ),
          );
        }
      } finally {
        await sink.flush();
        await sink.close();
      }

      token.throwIfCancelled();

      var checksumVerified = false;
      if (checksumAsset != null) {
        onProgress?.call(
          const UpdateDownloadProgress(
            fraction: 0.95,
            stage: 'Verifying SHA-256 checksum...',
          ),
        );
        final sumResp = await client
            .get(Uri.parse(checksumAsset.downloadUrl))
            .timeout(const Duration(seconds: 12));
        if (sumResp.statusCode == 200) {
          final sums = parseSha256Sums(sumResp.body);
          final expected = sums[asset.name];
          if (expected != null) {
            final actual = (await HashUtils.sha256File(destFile)).toLowerCase();
            if (actual != expected) {
              await destFile.delete();
              throw StateError(
                'SHA-256 checksum mismatch for ${asset.name}. Download aborted for safety.',
              );
            }
            checksumVerified = true;
          }
        }
      }

      onProgress?.call(
        UpdateDownloadProgress(
          fraction: 1.0,
          stage: checksumVerified
              ? 'Verified (SHA-256 OK) — launching installer...'
              : 'Download complete — launching installer...',
        ),
      );
      return (file: destFile, checksumVerified: checksumVerified);
    } catch (_) {
      if (await destFile.exists()) {
        try {
          await destFile.delete();
        } catch (_) {}
      }
      rethrow;
    } finally {
      if (_injectedClient == null) client.close();
    }
  }

  /// Launches the downloaded installer on Desktop or via Android FileProvider.
  Future<InstallerLaunchResult> launchInstallerDetailed(
    File installerFile,
  ) async {
    if (!await installerFile.exists()) {
      return InstallerLaunchResult(
        launched: false,
        message:
            'Downloaded installer file not found at ${installerFile.path}.',
      );
    }
    try {
      if (!kIsWeb && Platform.isAndroid) {
        final resp = await _apkInstallerChannel
            .invokeMapMethod<String, dynamic>('installApk', {
              'filePath': installerFile.path,
            });
        final ok = resp?['ok'] == true;
        final needsPerm = resp?['needsPermission'] == true;
        final msg =
            resp?['message'] as String? ??
            (ok
                ? 'Android APK installer opened.'
                : 'Could not open Android APK installer.');
        return InstallerLaunchResult(
          launched: ok,
          needsPermission: needsPerm,
          message: msg,
        );
      }
      if (Platform.isWindows) {
        await Process.start(
          installerFile.path,
          const [],
          mode: ProcessStartMode.detached,
        );
        return InstallerLaunchResult(
          launched: true,
          message:
              'Windows installer launched (${p.basename(installerFile.path)}).',
        );
      }
      if (Platform.isMacOS) {
        await Process.start('open', [
          installerFile.path,
        ], mode: ProcessStartMode.detached);
        return InstallerLaunchResult(
          launched: true,
          message: 'macOS DMG opened (${p.basename(installerFile.path)}).',
        );
      }
      if (Platform.isLinux) {
        await Process.start('xdg-open', [
          installerFile.path,
        ], mode: ProcessStartMode.detached);
        return InstallerLaunchResult(
          launched: true,
          message: 'Linux package opened (${p.basename(installerFile.path)}).',
        );
      }
      return InstallerLaunchResult(
        launched: false,
        message: 'Saved installer to ${installerFile.path}.',
      );
    } catch (e) {
      return InstallerLaunchResult(
        launched: false,
        message: 'Installer launch failed: $e (saved at ${installerFile.path})',
      );
    }
  }

  /// Convenience wrapper returning boolean launch status.
  Future<bool> launchInstaller(File installerFile) async {
    return (await launchInstallerDetailed(installerFile)).launched;
  }

  String _detectArch() {
    final envArch =
        Platform.environment['PROCESSOR_ARCHITECTURE'] ?? Platform.version;
    return envArch.toLowerCase();
  }
}
