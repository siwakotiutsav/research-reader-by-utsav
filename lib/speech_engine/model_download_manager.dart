import 'dart:io';
import 'dart:isolate';

import 'package:archive/archive.dart';
import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../core/models/app_settings.dart';
import '../core/utils/cancellation_token.dart';
import 'voice_catalog.dart';

class ModelDownloadProgress {
  const ModelDownloadProgress({
    required this.voiceId,
    required this.fraction,
    required this.stage,
  });

  final String voiceId;
  final double fraction;
  final String stage;
}

/// Manages local storage, streaming download, off-main-thread archive
/// extraction, verification, and deletion of Kokoro v1.0 & Piper voice models.
class VoiceModelManager {
  VoiceModelManager({this.customRootDir});

  final String? customRootDir;
  final Map<String, CancellationToken> _activeTokens = {};

  Future<Directory> getModelsRootDirectory() async {
    final base =
        customRootDir ??
        p.join((await getApplicationSupportDirectory()).path, 'voice_models');
    final dir = Directory(base);
    if (!await dir.exists()) {
      await dir.create(recursive: true);
    }
    return dir;
  }

  /// Checks whether the preferred Kokoro (`af_heart`) bundle is installed locally.
  Future<bool> isDefaultKokoroInstalled() async {
    final dir = await getInstalledModelDirectory(
      VoiceCatalog.defaultKokoroProfile,
    );
    return dir != null;
  }

  Future<String?> getInstalledModelDirectory(VoiceProfile profile) async {
    if (profile.engineType == VoiceEngineType.systemNative) return null;
    if (profile.archiveFolderName == null) return null;

    final root = await getModelsRootDirectory();
    final folder = Directory(p.join(root.path, profile.archiveFolderName!));
    if (!await folder.exists()) return null;

    final modelCandidates = [
      if (profile.modelFileName != null) profile.modelFileName!,
      'model.int8.onnx',
      'kokoro-v1.0.onnx',
      'model.onnx',
    ];
    final hasModel = modelCandidates.any(
      (f) => File(p.join(folder.path, f)).existsSync(),
    );
    final hasTokens = File(
      p.join(folder.path, profile.tokensFileName ?? 'tokens.txt'),
    ).existsSync();

    if (profile.engineType == VoiceEngineType.sherpaKokoro) {
      final hasVoices = [
        if (profile.voicesFileName != null) profile.voicesFileName!,
        'voices-v1.0.bin',
        'voices.bin',
      ].any((f) => File(p.join(folder.path, f)).existsSync());
      return (hasModel && hasTokens && hasVoices) ? folder.path : null;
    }

    return (hasModel && hasTokens) ? folder.path : null;
  }

  Future<List<VoiceProfile>> listProfilesWithInstallState() async {
    final result = <VoiceProfile>[];
    for (final profile in VoiceCatalog.profiles) {
      if (profile.engineType == VoiceEngineType.systemNative) {
        result.add(profile.copyWith(isInstalled: true));
      } else {
        final dir = await getInstalledModelDirectory(profile);
        result.add(profile.copyWith(isInstalled: dir != null));
      }
    }
    return result;
  }

  void cancelDownload(String voiceId) {
    _activeTokens[voiceId]?.cancel();
  }

  Future<String> downloadAndInstall(
    VoiceProfile profile, {
    void Function(ModelDownloadProgress progress)? onProgress,
    CancellationToken? cancelToken,
  }) async {
    if (profile.downloadUrl == null || profile.archiveFolderName == null) {
      throw ArgumentError('Voice ${profile.id} has no downloadable package.');
    }
    final token = cancelToken ?? CancellationToken();
    _activeTokens[profile.id] = token;

    final root = await getModelsRootDirectory();
    final tempArchive = File(
      p.join(root.path, '${profile.archiveFolderName!}.tar.bz2.part'),
    );

    final client = http.Client();
    token.addListener(client.close);

    try {
      onProgress?.call(
        ModelDownloadProgress(
          voiceId: profile.id,
          fraction: 0.02,
          stage: 'Connecting to model repository...',
        ),
      );

      final req = http.Request('GET', Uri.parse(profile.downloadUrl!));
      final resp = await client.send(req);
      if (resp.statusCode != 200) {
        throw HttpException(
          'Download failed with HTTP ${resp.statusCode}',
          uri: Uri.parse(profile.downloadUrl!),
        );
      }

      final totalBytes = resp.contentLength ?? 0;
      var received = 0;
      final sink = tempArchive.openWrite();

      try {
        await for (final chunk in resp.stream) {
          if (token.isCancelled) {
            throw const CancelledException('Download cancelled by user');
          }
          sink.add(chunk);
          received += chunk.length;
          final frac = totalBytes > 0
              ? (received / totalBytes * 0.82).clamp(0.02, 0.82)
              : 0.4;
          final mb = (received / (1024 * 1024)).toStringAsFixed(1);
          final totalMb = totalBytes > 0
              ? ' / ${(totalBytes / (1024 * 1024)).toStringAsFixed(0)} MB'
              : '';
          onProgress?.call(
            ModelDownloadProgress(
              voiceId: profile.id,
              fraction: frac,
              stage: 'Downloading ($mb MB$totalMb)...',
            ),
          );
        }
      } finally {
        await sink.flush();
        await sink.close();
      }

      token.throwIfCancelled();

      onProgress?.call(
        ModelDownloadProgress(
          voiceId: profile.id,
          fraction: 0.88,
          stage: 'Extracting offline neural voice bundle in background...',
        ),
      );

      // Extract archive on a background isolate so the UI stays 60fps smooth
      final archivePath = tempArchive.path;
      final rootPath = root.path;
      await Isolate.run(
        () => _extractTarBz2InBackground(archivePath, rootPath),
      );

      if (await tempArchive.exists()) {
        await tempArchive.delete();
      }

      final verifiedDir = await getInstalledModelDirectory(profile);
      if (verifiedDir == null) {
        throw StateError(
          'Extracted archive is missing expected Kokoro/Piper ONNX model files.',
        );
      }

      onProgress?.call(
        ModelDownloadProgress(
          voiceId: profile.id,
          fraction: 1.0,
          stage: 'Installed',
        ),
      );
      return verifiedDir;
    } catch (_) {
      if (await tempArchive.exists()) {
        try {
          await tempArchive.delete();
        } catch (_) {}
      }
      rethrow;
    } finally {
      client.close();
      _activeTokens.remove(profile.id);
    }
  }

  static void _extractTarBz2InBackground(String archivePath, String rootPath) {
    final bytes = File(archivePath).readAsBytesSync();
    final tarBytes = BZip2Decoder().decodeBytes(bytes);
    final archive = TarDecoder().decodeBytes(tarBytes);

    for (final entry in archive) {
      final targetPath = p.normalize(p.join(rootPath, entry.name));
      // Prevent zip/tar slip path traversal
      if (!p.isWithin(rootPath, targetPath) && targetPath != rootPath) {
        continue;
      }
      if (entry.isFile) {
        final outFile = File(targetPath);
        outFile.parent.createSync(recursive: true);
        outFile.writeAsBytesSync(entry.content as List<int>);
      } else {
        Directory(targetPath).createSync(recursive: true);
      }
    }
  }

  Future<void> deleteModel(VoiceProfile profile) async {
    if (profile.archiveFolderName == null) return;
    final root = await getModelsRootDirectory();
    final folder = Directory(p.join(root.path, profile.archiveFolderName!));
    if (await folder.exists()) {
      await folder.delete(recursive: true);
    }
  }
}
