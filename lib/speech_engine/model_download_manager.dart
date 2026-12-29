import 'dart:io';

import 'package:archive/archive.dart';
import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../core/models/app_settings.dart';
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

/// Manages local storage, streaming download, archive extraction, verification,
/// and deletion of Sherpa-ONNX Kokoro and Piper offline voice models.
class VoiceModelManager {
  VoiceModelManager({this.customRootDir});

  final String? customRootDir;
  final Map<String, bool> _cancelFlags = {};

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

  Future<String?> getInstalledModelDirectory(VoiceProfile profile) async {
    if (profile.engineType == VoiceEngineType.systemNative) return null;
    if (profile.archiveFolderName == null || profile.modelFileName == null) {
      return null;
    }
    final root = await getModelsRootDirectory();
    final folder = Directory(p.join(root.path, profile.archiveFolderName!));
    if (!await folder.exists()) return null;
    final modelFile = File(p.join(folder.path, profile.modelFileName!));
    final tokensFile = File(
      p.join(folder.path, profile.tokensFileName ?? 'tokens.txt'),
    );
    if (await modelFile.exists() && await tokensFile.exists()) {
      return folder.path;
    }
    return null;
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
    _cancelFlags[voiceId] = true;
  }

  Future<String> downloadAndInstall(
    VoiceProfile profile, {
    void Function(ModelDownloadProgress progress)? onProgress,
  }) async {
    if (profile.downloadUrl == null || profile.archiveFolderName == null) {
      throw ArgumentError('Voice ${profile.id} has no downloadable package.');
    }
    _cancelFlags[profile.id] = false;

    final root = await getModelsRootDirectory();
    final tempArchive = File(
      p.join(root.path, '${profile.archiveFolderName!}.tar.bz2.part'),
    );

    final client = http.Client();
    try {
      onProgress?.call(
        ModelDownloadProgress(
          voiceId: profile.id,
          fraction: 0.02,
          stage: 'Connecting...',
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

      await for (final chunk in resp.stream) {
        if (_cancelFlags[profile.id] == true) {
          await sink.close();
          if (await tempArchive.exists()) await tempArchive.delete();
          throw StateError('Download cancelled by user');
        }
        sink.add(chunk);
        received += chunk.length;
        final frac = totalBytes > 0
            ? (received / totalBytes).clamp(0.0, 0.85)
            : 0.4;
        final mb = (received / (1024 * 1024)).toStringAsFixed(1);
        onProgress?.call(
          ModelDownloadProgress(
            voiceId: profile.id,
            fraction: frac,
            stage: 'Downloading ($mb MB)...',
          ),
        );
      }
      await sink.flush();
      await sink.close();

      onProgress?.call(
        ModelDownloadProgress(
          voiceId: profile.id,
          fraction: 0.90,
          stage: 'Extracting offline neural model...',
        ),
      );

      final bytes = await tempArchive.readAsBytes();
      final tarBytes = BZip2Decoder().decodeBytes(bytes);
      final archive = TarDecoder().decodeBytes(tarBytes);

      for (final entry in archive) {
        final targetPath = p.normalize(p.join(root.path, entry.name));
        // Prevent zip/tar slip path traversal
        if (!p.isWithin(root.path, targetPath) && targetPath != root.path) {
          continue;
        }
        if (entry.isFile) {
          final outFile = File(targetPath);
          await outFile.parent.create(recursive: true);
          await outFile.writeAsBytes(entry.content as List<int>);
        } else {
          await Directory(targetPath).create(recursive: true);
        }
      }

      if (await tempArchive.exists()) {
        await tempArchive.delete();
      }

      final verifiedDir = await getInstalledModelDirectory(profile);
      if (verifiedDir == null) {
        throw StateError(
          'Extracted archive is missing expected ONNX model files.',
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
    } finally {
      client.close();
      _cancelFlags.remove(profile.id);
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
