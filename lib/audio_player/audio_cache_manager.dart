import 'dart:io';
import 'dart:typed_data';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../core/utils/hash_utils.dart';
import '../storage/repositories/research_repository.dart';

/// Local WAV audio cache that avoids regenerating unchanged paragraph narration.
class AudioCacheManager {
  AudioCacheManager(this.repository, {this.customCacheDir});

  final ResearchRepository repository;
  final String? customCacheDir;

  Future<Directory> _cacheDir() async {
    final dirPath =
        customCacheDir ??
        p.join((await getApplicationSupportDirectory()).path, 'audio_cache');
    final dir = Directory(dirPath);
    if (!await dir.exists()) {
      await dir.create(recursive: true);
    }
    return dir;
  }

  String computeKey({
    required String spokenText,
    required String voiceId,
    required double speed,
    required int pauseAfterMs,
  }) {
    final normalizedSpeed = speed.toStringAsFixed(2);
    return HashUtils.sha256String(
      '$voiceId|$normalizedSpeed|$pauseAfterMs|$spokenText',
    );
  }

  Future<File?> getCachedWav(String cacheKey) async {
    final indexedPath = await repository.getCachedAudioPath(cacheKey);
    if (indexedPath != null) {
      final f = File(indexedPath);
      if (await f.exists() && await f.length() > 44) {
        return f;
      }
    }
    final dir = await _cacheDir();
    final direct = File(p.join(dir.path, '$cacheKey.wav'));
    if (await direct.exists() && await direct.length() > 44) {
      return direct;
    }
    return null;
  }

  Future<File> putCachedWav({
    required String cacheKey,
    required String paperId,
    required String blockId,
    required String voiceId,
    required double speed,
    required Uint8List wavBytes,
    int durationMs = 0,
  }) async {
    final dir = await _cacheDir();
    final file = File(p.join(dir.path, '$cacheKey.wav'));
    await file.writeAsBytes(wavBytes, flush: true);
    await repository.saveCachedAudioEntry(
      cacheKey: cacheKey,
      paperId: paperId,
      blockId: blockId,
      voiceId: voiceId,
      speed: speed,
      filePath: file.path,
      durationMs: durationMs,
    );
    return file;
  }

  Future<int> getTotalCacheSizeBytes() async {
    final dir = await _cacheDir();
    if (!await dir.exists()) return 0;
    var total = 0;
    await for (final entity in dir.list()) {
      if (entity is File) {
        total += await entity.length();
      }
    }
    return total;
  }

  Future<void> clearAll() async {
    final dir = await _cacheDir();
    if (await dir.exists()) {
      await for (final entity in dir.list()) {
        if (entity is File) {
          await entity.delete();
        }
      }
    }
    await repository.clearAudioCacheEntries();
  }
}
