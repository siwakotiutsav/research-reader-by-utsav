import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../core/models/parsed_document.dart';
import '../core/utils/hash_utils.dart';
import '../storage/repositories/research_repository.dart';

/// Persisted metadata for a single baked chunk inside
/// `appCacheDir/papers/<pdf_sha256>/<voice_id>/manifest.json`.
class PaperCachedChunkEntry {
  const PaperCachedChunkEntry({
    required this.chunkId,
    required this.blockId,
    required this.blockIndex,
    required this.phrasedText,
    required this.displayText,
    required this.pageIndex,
    required this.bboxes,
    required this.audioPath,
    this.sectionTitle,
    this.durationMs = 0,
    this.isAiSummarized = false,
    this.isFigureOrTable = false,
  });

  final int chunkId;
  final String blockId;
  final int blockIndex;
  final String? sectionTitle;
  final String phrasedText;
  final String displayText;
  final int pageIndex; // 1-indexed page number
  final List<PageHighlightRect> bboxes;
  final String audioPath;
  final int durationMs;
  final bool isAiSummarized;
  final bool isFigureOrTable;

  Map<String, dynamic> toJson() => {
    'chunk_id': chunkId,
    'block_id': blockId,
    'block_index': blockIndex,
    if (sectionTitle != null) 'section_title': sectionTitle,
    'phrased_text': phrasedText,
    'display_text': displayText,
    'page_index': pageIndex,
    'bboxes': bboxes
        .map(
          (r) => {
            'page_index': r.pageNumber,
            'x0': r.bounds.left,
            'y0': r.bounds.top,
            'x1': r.bounds.right,
            'y1': r.bounds.bottom,
          },
        )
        .toList(),
    'audio_path': audioPath,
    'duration_ms': durationMs,
    'is_ai_summarized': isAiSummarized,
    'is_figure_or_table': isFigureOrTable,
  };

  factory PaperCachedChunkEntry.fromJson(Map<String, dynamic> json) {
    final rawBoxes = (json['bboxes'] as List<dynamic>? ?? const [])
        .whereType<Map<String, dynamic>>()
        .map(
          (b) => PageHighlightRect(
            pageNumber:
                (b['page_index'] as num? ?? json['page_index'] as num? ?? 1)
                    .toInt(),
            bounds: NormalizedRect(
              left: (b['x0'] as num? ?? 0).toDouble(),
              top: (b['y0'] as num? ?? 0).toDouble(),
              right: (b['x1'] as num? ?? 1).toDouble(),
              bottom: (b['y1'] as num? ?? 0).toDouble(),
            ),
          ),
        )
        .toList();
    return PaperCachedChunkEntry(
      chunkId: (json['chunk_id'] as num? ?? 0).toInt(),
      blockId: json['block_id'] as String? ?? '',
      blockIndex: (json['block_index'] as num? ?? 0).toInt(),
      sectionTitle: json['section_title'] as String?,
      phrasedText: json['phrased_text'] as String? ?? '',
      displayText: json['display_text'] as String? ?? '',
      pageIndex: (json['page_index'] as num? ?? 1).toInt(),
      bboxes: rawBoxes,
      audioPath: json['audio_path'] as String? ?? '',
      durationMs: (json['duration_ms'] as num? ?? 0).toInt(),
      isAiSummarized: json['is_ai_summarized'] as bool? ?? false,
      isFigureOrTable: json['is_figure_or_table'] as bool? ?? false,
    );
  }
}

/// Full-paper persistent bake manifest stored at:
/// `appCacheDir/papers/<pdf_sha256>/<voice_id>/manifest.json`
class PaperAudioManifest {
  const PaperAudioManifest({
    required this.pdfSha256,
    required this.voiceId,
    required this.speed,
    required this.totalChunks,
    required this.chunks,
    required this.updatedAt,
  });

  final String pdfSha256;
  final String voiceId;
  final double speed;
  final int totalChunks;
  final Map<int, PaperCachedChunkEntry> chunks;
  final DateTime updatedAt;

  int get completedChunks => chunks.length;
  bool get isComplete => totalChunks > 0 && chunks.length >= totalChunks;

  Map<String, dynamic> toJson() => {
    'pdf_sha256': pdfSha256,
    'voice_id': voiceId,
    'speed': double.parse(speed.toStringAsFixed(2)),
    'total_chunks': totalChunks,
    'completed_chunks': chunks.length,
    'updated_at': updatedAt.toIso8601String(),
    'chunks':
        (chunks.values.toList()..sort((a, b) => a.chunkId.compareTo(b.chunkId)))
            .map((c) => c.toJson())
            .toList(),
  };

  factory PaperAudioManifest.fromJson(Map<String, dynamic> json) {
    final map = <int, PaperCachedChunkEntry>{};
    for (final raw in (json['chunks'] as List<dynamic>? ?? const [])) {
      if (raw is Map<String, dynamic>) {
        final entry = PaperCachedChunkEntry.fromJson(raw);
        map[entry.chunkId] = entry;
      }
    }
    return PaperAudioManifest(
      pdfSha256: json['pdf_sha256'] as String? ?? '',
      voiceId: json['voice_id'] as String? ?? '',
      speed: (json['speed'] as num? ?? 1.0).toDouble(),
      totalChunks: (json['total_chunks'] as num? ?? map.length).toInt(),
      chunks: map,
      updatedAt:
          DateTime.tryParse(json['updated_at'] as String? ?? '') ??
          DateTime.now(),
    );
  }
}

/// Persistent local WAV audio cache supporting both flat keyed lookups and
/// full-paper baked bundles at `appCacheDir/papers/<pdf_sha256>/<voice_id>/`
/// with `manifest.json` + `chunk_XXXX.wav` files.
class AudioCacheManager {
  AudioCacheManager(this.repository, {this.customCacheDir});

  final ResearchRepository repository;
  final String? customCacheDir;
  final Map<String, Future<void>> _manifestWriteLocks = {};

  Future<T> _withManifestLock<T>(String lockKey, Future<T> Function() action) {
    final prev = _manifestWriteLocks[lockKey] ?? Future<void>.value();
    final completer = Completer<T>();
    final next = prev.then((_) async {
      try {
        completer.complete(await action());
      } catch (e, st) {
        completer.completeError(e, st);
      }
    });
    _manifestWriteLocks[lockKey] = next;
    unawaited(
      next.whenComplete(() {
        if (identical(_manifestWriteLocks[lockKey], next)) {
          _manifestWriteLocks.remove(lockKey);
        }
      }),
    );
    return completer.future;
  }

  Future<Directory> _rootCacheDir() async {
    final dirPath =
        customCacheDir ??
        p.join((await getApplicationCacheDirectory()).path, 'audio_cache');
    final dir = Directory(dirPath);
    if (!await dir.exists()) {
      await dir.create(recursive: true);
    }
    return dir;
  }

  String _safeSegment(String raw) {
    final cleaned = raw.replaceAll(RegExp(r'[^A-Za-z0-9._-]'), '_');
    return cleaned.isEmpty ? 'default' : cleaned;
  }

  /// Resolves `appCacheDir/papers/<pdf_sha256>/<voice_id>/`.
  Future<Directory> paperVoiceCacheDir({
    required String pdfSha256,
    required String voiceId,
    bool create = true,
  }) async {
    final root = await _rootCacheDir();
    final dir = Directory(
      p.join(
        root.path,
        'papers',
        _safeSegment(pdfSha256),
        _safeSegment(voiceId),
      ),
    );
    if (create && !await dir.exists()) {
      await dir.create(recursive: true);
    }
    return dir;
  }

  // Native WavEncoder always writes a canonical 44-byte PCM16 header.
  Future<bool> validPcm(File file) async {
    try {
      final f = await file.open();
      try {
        final bytes = await f.read(44);
        if (bytes.length < 44) return false;
        final h = ByteData.sublistView(bytes);
        return h.getUint32(0) == 0x52494646 &&
            h.getUint32(8) == 0x57415645 &&
            h.getUint32(12) == 0x666d7420 &&
            h.getUint16(20, Endian.little) == 1 &&
            h.getUint32(24, Endian.little) > 0 &&
            h.getUint16(34, Endian.little) == 16 &&
            h.getUint32(36) == 0x64617461 &&
            h.getUint32(40, Endian.little) > 0 &&
            h.getUint32(40, Endian.little) + 44 == await f.length();
      } finally {
        await f.close();
      }
    } on FileSystemException {
      return false;
    }
  }

  int _generation = 0;
  int _serial = 0;

  /// Loads `appCacheDir/papers/<pdf_sha256>/<voice_id>/manifest.json` and
  /// filters out any chunk whose `.wav` file is missing or corrupt.
  Future<PaperAudioManifest?> loadPaperManifest({
    required String pdfSha256,
    required String voiceId,
    double? expectedSpeed,
    bool verify = true,
  }) async {
    if (pdfSha256.trim().isEmpty) return null;
    final dir = await paperVoiceCacheDir(
      pdfSha256: pdfSha256,
      voiceId: voiceId,
      create: false,
    );
    final manifestFile = File(p.join(dir.path, 'manifest.json'));
    if (!await manifestFile.exists()) return null;
    try {
      final raw = await manifestFile.readAsString();
      final decoded = jsonDecode(raw) as Map<String, dynamic>;
      final parsed = PaperAudioManifest.fromJson(decoded);
      if (expectedSpeed != null &&
          (parsed.speed - expectedSpeed).abs() > 0.015) {
        return null;
      }
      if (!verify) return parsed;
      final validChunks = <int, PaperCachedChunkEntry>{};
      for (final entry in parsed.chunks.entries) {
        final f = File(entry.value.audioPath);
        if (await f.exists() && await f.length() > 44) {
          validChunks[entry.key] = entry.value;
        }
      }
      return PaperAudioManifest(
        pdfSha256: parsed.pdfSha256,
        voiceId: parsed.voiceId,
        speed: parsed.speed,
        totalChunks: parsed.totalChunks,
        chunks: validChunks,
        updatedAt: parsed.updatedAt,
      );
    } catch (_) {
      return null;
    }
  }

  /// Checks whether `chunk_XXXX.wav` already exists inside
  /// `appCacheDir/papers/<pdf_sha256>/<voice_id>/`.
  Future<File?> getPaperChunkWav({
    required String pdfSha256,
    required String voiceId,
    required int chunkId,
    String? expectedText,
    double? expectedSpeed,
  }) async {
    if (pdfSha256.trim().isEmpty) return null;
    final manifest = await loadPaperManifest(
      pdfSha256: pdfSha256,
      voiceId: voiceId,
      expectedSpeed: expectedSpeed,
    );
    final entry = manifest?.chunks[chunkId];
    if (entry != null &&
        (expectedText == null || expectedText == entry.phrasedText)) {
      final f = File(entry.audioPath);
      if (await f.exists() && await f.length() > 44) {
        return f;
      }
    }
    return null;
  }

  /// Saves `chunk_XXXX.wav` inside `appCacheDir/papers/<pdf_sha256>/<voice_id>/`
  /// and atomically updates `manifest.json` with `(chunk_id, phrased_text,
  /// page_index, bboxes, audio_path)`.
  Future<File> savePaperChunk({
    required String pdfSha256,
    required String paperId,
    required String voiceId,
    required double speed,
    required int totalChunks,
    required int chunkId,
    required String blockId,
    required int blockIndex,
    required String? sectionTitle,
    required String phrasedText,
    required String displayText,
    required int pageIndex,
    required List<PageHighlightRect> bboxes,
    required Uint8List wavBytes,
    required String cacheKey,
    int durationMs = 0,
    bool isAiSummarized = false,
    bool isFigureOrTable = false,
    bool deferMetadata = false,
  }) async {
    final dir = await paperVoiceCacheDir(
      pdfSha256: pdfSha256,
      voiceId: voiceId,
      create: true,
    );
    final generation = _generation;
    final wavFile = File(p.join(dir.path, '$cacheKey.wav'));
    final tmp = File('${wavFile.path}.${_serial++}.tmp');
    await tmp.writeAsBytes(wavBytes);
    if (generation != _generation) {
      await tmp.delete();
      throw StateError('Cache cleared');
    }
    await tmp.rename(wavFile.path);

    final metadata = _withManifestLock<void>(dir.path, () async {
      if (generation != _generation) return;
      final existing = await loadPaperManifest(
        pdfSha256: pdfSha256,
        voiceId: voiceId,
        expectedSpeed: speed,
        verify: false,
      );
      final merged = Map<int, PaperCachedChunkEntry>.from(
        existing?.chunks ?? const {},
      );
      merged[chunkId] = PaperCachedChunkEntry(
        chunkId: chunkId,
        blockId: blockId,
        blockIndex: blockIndex,
        sectionTitle: sectionTitle,
        phrasedText: phrasedText,
        displayText: displayText,
        pageIndex: pageIndex,
        bboxes: bboxes,
        audioPath: wavFile.path,
        durationMs: durationMs,
        isAiSummarized: isAiSummarized,
        isFigureOrTable: isFigureOrTable,
      );

      final updatedManifest = PaperAudioManifest(
        pdfSha256: pdfSha256,
        voiceId: voiceId,
        speed: speed,
        totalChunks: totalChunks,
        chunks: merged,
        updatedAt: DateTime.now(),
      );

      final manifestFile = File(p.join(dir.path, 'manifest.json'));
      final tmpFile = File('${manifestFile.path}.tmp');
      await tmpFile.writeAsString(
        const JsonEncoder.withIndent('  ').convert(updatedManifest.toJson()),
        flush: true,
      );
      await tmpFile.rename(manifestFile.path);

      await repository.saveCachedAudioEntry(
        cacheKey: cacheKey,
        paperId: paperId,
        blockId: blockId,
        voiceId: voiceId,
        speed: speed,
        filePath: wavFile.path,
        durationMs: durationMs,
      );
    });
    if (deferMetadata) {
      unawaited(metadata.catchError((Object _) {}));
    } else {
      await metadata;
    }
    return wavFile;
  }

  String computeKey({
    required String spokenText,
    required String voiceId,
    required double speed,
    required int pauseAfterMs,
  }) {
    final normalizedSpeed = speed.toString();
    return HashUtils.sha256String(
      'kokoro-v1.0/pcm16|$voiceId|$normalizedSpeed|$pauseAfterMs|$spokenText',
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
    final dir = await _rootCacheDir();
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
    final dir = await _rootCacheDir();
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
    final dir = await _rootCacheDir();
    if (!await dir.exists()) return 0;
    var total = 0;
    await for (final entity in dir.list(recursive: true, followLinks: false)) {
      if (entity is File) {
        total += await entity.length();
      }
    }
    return total;
  }

  Future<void> clearAll() async {
    _generation++;
    await Future.wait(_manifestWriteLocks.values.toList());
    final dir = await _rootCacheDir();
    if (await dir.exists()) {
      await for (final entity in dir.list(followLinks: false)) {
        try {
          await entity.delete(recursive: true);
        } catch (_) {}
      }
    }
    await repository.clearAudioCacheEntries();
  }
}
