import 'dart:convert';
import 'dart:io';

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
  final bool isUpdateAvailable;
  final ReleaseAssetInfo? matchingAsset;
  final ReleaseAssetInfo? checksumAsset;
  final String? error;
}

class UpdateDownloadProgress {
  const UpdateDownloadProgress({required this.fraction, required this.stage});

  final double fraction;
  final String stage;
}

/// Built-in GitHub Releases auto-updater supporting:
/// - `GET /repos/siwakotiutsav/research-reader-by-utsav/releases/latest`
/// - SemVer comparison against [AppConstants.version]
/// - Automatic OS & architecture installer matching
/// - SHA-256 verification against `SHA256SUMS.txt` when present
/// - Streaming download progress, cancellation, and OS installer launch
class GitHubUpdater {
  GitHubUpdater({http.Client? httpClient}) : _injectedClient = httpClient;

  final http.Client? _injectedClient;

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
      var resp = await client
          .get(
            Uri.parse(AppConstants.githubLatestReleaseApiUrl),
            headers: headers,
          )
          .timeout(const Duration(seconds: 12));

      Map<String, dynamic>? releaseJson;

      if (resp.statusCode == 200) {
        releaseJson = jsonDecode(resp.body) as Map<String, dynamic>;
      } else if (resp.statusCode == 404) {
        // Fallback to list releases (handles repos with only prereleases or checks if private)
        final listResp = await client
            .get(Uri.parse(AppConstants.githubReleasesApiUrl), headers: headers)
            .timeout(const Duration(seconds: 12));
        if (listResp.statusCode == 200) {
          final items = jsonDecode(listResp.body) as List<dynamic>;
          if (items.isEmpty) {
            return UpdateCheckResult(
              currentVersion: currentVersion,
              error: 'No published GitHub releases found yet.',
            );
          }
          releaseJson = items.first as Map<String, dynamic>;
        } else {
          return UpdateCheckResult(
            currentVersion: currentVersion,
            error:
                'Unable to reach releases (HTTP ${listResp.statusCode}). The repository may be private or temporarily unavailable.',
          );
        }
      } else if (resp.statusCode == 403) {
        return UpdateCheckResult(
          currentVersion: currentVersion,
          error: 'GitHub API rate limit reached. Please try again later.',
        );
      } else {
        return UpdateCheckResult(
          currentVersion: currentVersion,
          error: 'Update check failed with HTTP ${resp.statusCode}.',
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
        isUpdateAvailable: isNewer,
        matchingAsset: matchingAsset,
        checksumAsset: checksumAsset,
      );
    } on SocketException {
      return UpdateCheckResult(
        currentVersion: currentVersion,
        error: 'No internet connection. Connect to the internet to check for updates.',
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

  /// Selects the best matching release installer for the host OS & CPU arch.
  ReleaseAssetInfo? selectAssetForPlatform(
    List<ReleaseAssetInfo> assets, {
    String? platformOverride,
    String? archOverride,
  }) {
    final os = (platformOverride ?? Platform.operatingSystem).toLowerCase();
    final arch = (archOverride ?? _detectArch()).toLowerCase();
    final isArm = arch.contains('arm') || arch.contains('aarch64');

    if (os == 'windows') {
      if (isArm) {
        final armWin = assets
            .where(
              (a) =>
                  a.name.toLowerCase().contains('windows') &&
                  a.name.toLowerCase().contains('arm64') &&
                  a.name.toLowerCase().endsWith('.exe'),
            )
            .firstOrNull;
        if (armWin != null) return armWin;
      }
      return assets
          .where(
            (a) =>
                a.name.toLowerCase().contains('windows') &&
                a.name.toLowerCase().endsWith('.exe'),
          )
          .firstOrNull;
    }

    if (os == 'macos') {
      return assets
          .where(
            (a) =>
                a.name.toLowerCase().contains('macos') &&
                a.name.toLowerCase().endsWith('.dmg'),
          )
          .firstOrNull;
    }

    if (os == 'linux') {
      final preferred = assets
          .where(
            (a) =>
                a.name.toLowerCase().contains('ubuntu') &&
                a.name.toLowerCase().endsWith('.deb') &&
                (isArm
                    ? a.name.toLowerCase().contains('arm64')
                    : a.name.toLowerCase().contains('x64')),
          )
          .firstOrNull;
      return preferred ??
          assets
              .where((a) => a.name.toLowerCase().endsWith('.deb'))
              .firstOrNull;
    }

    if (os == 'android') {
      return assets
          .where(
            (a) =>
                a.name.toLowerCase().contains('android') &&
                a.name.toLowerCase().contains('arm64') &&
                a.name.toLowerCase().endsWith('.apk'),
          )
          .firstOrNull;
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
        const UpdateDownloadProgress(
          fraction: 0.02,
          stage: 'Starting download...',
        ),
      );
      final req = http.Request('GET', Uri.parse(asset.downloadUrl));
      final resp = await client.send(req);
      if (resp.statusCode != 200) {
        throw HttpException('Download failed with HTTP ${resp.statusCode}');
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
              ? 'Verified (SHA-256 OK) — ready to install'
              : 'Download complete — ready to install',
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

  /// Launches the downloaded installer on the current OS platform.
  Future<bool> launchInstaller(File installerFile) async {
    if (!await installerFile.exists()) return false;
    try {
      if (Platform.isWindows) {
        await Process.start(
          installerFile.path,
          const [],
          mode: ProcessStartMode.detached,
        );
        return true;
      }
      if (Platform.isMacOS) {
        await Process.start('open', [
          installerFile.path,
        ], mode: ProcessStartMode.detached);
        return true;
      }
      if (Platform.isLinux) {
        await Process.start('xdg-open', [
          installerFile.path,
        ], mode: ProcessStartMode.detached);
        return true;
      }
    } catch (_) {
      return false;
    }
    return false;
  }

  String _detectArch() {
    final envArch =
        Platform.environment['PROCESSOR_ARCHITECTURE'] ?? Platform.version;
    return envArch.toLowerCase();
  }
}
