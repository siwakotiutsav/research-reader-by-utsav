import 'dart:async';
import 'dart:collection';
import 'dart:io';

import 'package:audio_service/audio_service.dart';
import 'package:audio_session/audio_session.dart';
import 'package:audioplayers/audioplayers.dart';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../core/models/annotation_model.dart';
import '../core/models/app_settings.dart';
import '../core/models/paper.dart';
import '../core/models/parsed_document.dart';
import '../core/utils/cancellation_token.dart';
import '../document_parser/layout_models.dart';
import '../document_parser/scientific_document_parser.dart';
import '../reading_engine/narration_pipeline.dart';
import '../speech_engine/model_download_manager.dart';
import '../speech_engine/native_tts_engine.dart';
import '../speech_engine/tts_worker_isolate.dart';
import '../speech_engine/voice_catalog.dart';
import '../storage/repositories/research_repository.dart';
import 'audio_cache_manager.dart';
import 'speech_buffer.dart';
import 'wav_exporter.dart';

enum EngineWarmupState { idle, warming, ready }

enum PlaybackStatus {
  idle,
  loadingPdf,
  downloadingVoice,
  synthesizing,
  playing,
  paused,
  completed,
  error,
}

extension PlaybackStatusLabel on PlaybackStatus {
  String get label => switch (this) {
    PlaybackStatus.idle => 'Idle',
    PlaybackStatus.loadingPdf => 'Loading PDF',
    PlaybackStatus.downloadingVoice => 'Downloading Voice',
    PlaybackStatus.synthesizing => 'Synthesizing',
    PlaybackStatus.playing => 'Playing',
    PlaybackStatus.paused => 'Paused',
    PlaybackStatus.completed => 'Completed',
    PlaybackStatus.error => 'Error',
  };
}

/// Media session bridge for Android lock-screen controls, media notification,
/// and headphone play/pause/skip events.
class ResearchAudioHandler extends BaseAudioHandler {
  ResearchAudioHandler({
    required this.onPlay,
    required this.onPause,
    required this.onStop,
    required this.onSkipNext,
    required this.onSkipPrevious,
  });

  final Future<void> Function() onPlay;
  final Future<void> Function() onPause;
  final Future<void> Function() onStop;
  final Future<void> Function() onSkipNext;
  final Future<void> Function() onSkipPrevious;

  void updateNowPlaying({
    required String id,
    required String title,
    required String subtitle,
    required bool playing,
    required Duration position,
    required Duration duration,
  }) {
    mediaItem.add(
      MediaItem(
        id: id,
        title: title,
        artist: subtitle,
        album: 'Research Reader by Utsav',
        duration: duration,
      ),
    );
    playbackState.add(
      PlaybackState(
        controls: [
          MediaControl.skipToPrevious,
          if (playing) MediaControl.pause else MediaControl.play,
          MediaControl.skipToNext,
          MediaControl.stop,
        ],
        systemActions: const {
          MediaAction.play,
          MediaAction.pause,
          MediaAction.skipToNext,
          MediaAction.skipToPrevious,
          MediaAction.stop,
        },
        processingState: AudioProcessingState.ready,
        playing: playing,
        updatePosition: position,
      ),
    );
  }

  @override
  Future<void> play() => onPlay();

  @override
  Future<void> pause() => onPause();

  @override
  Future<void> stop() => onStop();

  @override
  Future<void> skipToNext() => onSkipNext();

  @override
  Future<void> skipToPrevious() => onSkipPrevious();
}

void _traceAudio(String message) {
  if (kDebugMode && const bool.fromEnvironment('READER_METRICS')) {
    debugPrint('${DateTime.now().microsecondsSinceEpoch} $message');
  }
}

/// Lean, speed-first audiobook narration controller backed by:
/// - Persistent singleton [TtsWorkerIsolate] for Kokoro-ONNX (`af_heart`) / Piper
///   (loaded once, cached in memory; switching Kokoro voices never reloads)
/// - Priority 0 instant start (zero upfront buffer wait on Play or tap-to-read)
/// - Concurrent producer-consumer lookahead keeping up to **60s** ready ahead
/// - Local WAV caching, Full-Paper WAV export, and SQLite progress restore
class NarrationController extends ChangeNotifier {
  NarrationController({
    required this.repository,
    required this.audioCache,
    required this.voiceModelManager,
    this.pipeline = const NarrationPipeline(),
    NeuralTtsBackend? neuralBackend,
    NativeOfflineTtsEngine? nativeEngine,
    this.enablePlatformAudio = true,
  }) : _neuralBackend = neuralBackend ?? TtsWorkerIsolate.instance,
       _nativeEngine = nativeEngine ?? NativeOfflineTtsEngine() {
    if (enablePlatformAudio) {
      _initAudioSubsystem();
      unawaited(_restoreFollow());
    }
  }

  bool _followReading = false;
  bool get followReading => _followReading;
  int _locateRequest = 0;
  int get locateRequest => _locateRequest;
  bool _followChanged = false;

  Future<void> _restoreFollow() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      if (_followChanged || _isDisposed) return;
      _followReading = prefs.getBool('reader.follow') ?? false;
      _notifySafe();
    } catch (_) {
      // Preferences can be unavailable on first launch.
    }
  }

  Future<void> toggleFollow() async {
    _followChanged = true;
    _followReading = !_followReading;
    if (_followReading) _locateRequest++;
    _notifySafe();
    if (enablePlatformAudio) {
      try {
        final prefs = await SharedPreferences.getInstance();
        await prefs.setBool('reader.follow', _followReading);
      } catch (_) {
        // Keep the current session usable without preference storage.
      }
    }
  }

  void locateSentence() {
    _locateRequest++;
    _notifySafe();
  }

  final ResearchRepository repository;
  final AudioCacheManager audioCache;
  final VoiceModelManager voiceModelManager;
  final NarrationPipeline pipeline;
  final NeuralTtsBackend _neuralBackend;
  final NativeOfflineTtsEngine _nativeEngine;
  final bool enablePlatformAudio;

  /// Lookahead window size matching [SpeechBuffer.minChunksAhead].
  static const int lookaheadWindowSize = SpeechBuffer.minChunksAhead;
  static const int prefetchWindowSize = lookaheadWindowSize;
  final Map<int, File> _prefetchRingBuffer = <int, File>{};

  /// Tracks chunk indices lazily cached on disk in
  /// `appCacheDir/papers/<pdf_sha256>/<voice_id>/`.
  final Set<int> _prebakedIndices = <int>{};
  final Map<int, File> _bakedChunkWavs = <int, File>{};
  int _cacheVoiceEpoch = 0;
  CancellationToken? _prebakeCancelToken;
  bool _isPrebaking = false;
  bool _isFillingLookahead = false;
  bool _isDisposed = false;
  EngineWarmupState _engineWarmupState = EngineWarmupState.idle;
  int _peakParallelBakeWorkers = 0;

  // Full WAV Export state
  bool _isExportingWav = false;
  double _exportProgress = 0.0;
  String _exportStatus = '';
  CancellationToken? _exportCancelToken;
  bool get isExportingWav => _isExportingWav;
  double get exportProgress => _exportProgress;
  String get exportStatus => _exportStatus;
  void cancelWavExport() => _exportCancelToken?.cancel();

  /// Synthesizes (or reuses cached) PCM WAV segments for Full Reading and
  /// stitches them into a single valid 16-bit mono PCM `.wav` file.
  Future<Uint8List?> exportActiveModeWav({
    void Function(int done, int total, String status)? onProgress,
  }) async {
    if (_queue.isEmpty || _isExportingWav) return null;
    final token = CancellationToken();
    _exportCancelToken = token;
    _isExportingWav = true;
    _exportProgress = 0.0;
    _exportStatus = 'Preparing Full WAV (0/${_queue.length})...';
    notifyListeners();

    try {
      final items = <WavExportItem>[];
      final total = _queue.length;
      for (var i = 0; i < total; i++) {
        if (token.isCancelled || _isDisposed) return null;
        final seg = _queue[i];
        final voice = VoiceCatalog.findById(
          seg.voiceIdOverride ?? _settings.selectedVoiceId,
        );
        final modelDir = await voiceModelManager.getInstalledModelDirectory(
          voice,
        );
        if (modelDir == null || !_neuralBackend.isNativeSupported) {
          _exportStatus = 'Install Kokoro voice first to export WAV.';
          return null;
        }
        final cachedFile = _bakedChunkWavs[i];
        Uint8List? bytes;
        if (cachedFile != null && await cachedFile.exists()) {
          bytes = await cachedFile.readAsBytes();
        } else {
          final file = await _synthesizeOrGetCached(
            chunkIndex: i,
            segment: seg,
            voice: voice,
            modelDir: modelDir,
            priority: TtsJobPriority.backgroundBake,
            cancelToken: token,
          );
          if (file != null && await file.exists()) {
            bytes = await file.readAsBytes();
          }
        }
        if (bytes != null && bytes.isNotEmpty) {
          items.add(
            WavExportItem(
              wavBytes: bytes,
              isSectionBoundary:
                  seg.blockType == DocumentBlockType.sectionHeading ||
                  seg.blockType == DocumentBlockType.abstractHeading,
            ),
          );
        }
        _exportProgress = (i + 1) / total;
        final pct = (_exportProgress * 100).round();
        _exportStatus = 'Generating Full WAV: ${i + 1}/$total ($pct%)';
        onProgress?.call(i + 1, total, _exportStatus);
        _notifySafe();
      }
      if (items.isEmpty || token.isCancelled) return null;
      return WavExporter.stitchToMono16BitWav(items);
    } finally {
      _isExportingWav = false;
      _exportCancelToken = null;
      _notifySafe();
    }
  }

  void _notifySafe() {
    if (!_isDisposed) notifyListeners();
  }

  AudioPlayer? _audioPlayer;
  ResearchAudioHandler? _mediaHandler;
  StreamSubscription<void>? _playerCompleteSub;
  StreamSubscription<Duration>? _playerPosSub;
  StreamSubscription<Duration>? _playerDurSub;
  Timer? _sleepTimer;
  Timer? _pauseDelayTimer;

  int _playbackSessionToken = 0;
  CancellationToken? _activeCancelToken;
  CancellationToken? _prefetchCancelToken;

  Paper? _activePaper;
  ParsedDocument? _activeDocument;
  List<NarrationSegment> _queue = const [];
  int _currentIndex = 0;
  PlaybackStatus _status = PlaybackStatus.idle;
  ReadingMode _readingMode = ReadingMode.fullPaper;
  NarrationSettings _settings = const NarrationSettings(
    smartPreparation: false,
  );
  SpeechBuffer _reserve = SpeechBuffer();
  CancellationToken? _fill;
  bool _pausedBeforeSound = false;
  int? _inFlightIndex;
  Future<File?>? _inFlight;

  bool get _useConcurrentReserve => !_settings.downloadFullAudioForOffline;
  bool get waitingForReserve => false;
  bool get preparingOpening => _fill != null && _status == PlaybackStatus.idle;
  bool _streaming = false;
  bool _atFrontier = false;
  int _loadId = 0;
  void _prepareIdle() {
    if (_settings.smartPreparation &&
        _status == PlaybackStatus.idle &&
        !_isDisposed) {
      _fillReserve(opening: true);
    }
  }

  int get _activeRemainingMs {
    if (!isPlaying && !isPaused) return 0;
    final rem = (_segmentDuration - _segmentPosition).inMilliseconds;
    return rem > 0 ? rem : 0;
  }

  bool _isChunkReady(int i) =>
      _bakedChunkWavs.containsKey(i) || _prefetchRingBuffer.containsKey(i);

  int get bufferedMs => _reserve.contiguousMs(
    firstAhead,
    _queue.length,
    _isChunkReady,
    activeRemainingMs: _activeRemainingMs,
  );

  // Chunk coordinates keep the playhead stable while future durations are unknown.
  double get playedFraction {
    if (_queue.isEmpty) return 0;
    final total = _segmentDuration.inMilliseconds;
    final part = total > 0
        ? (_segmentPosition.inMilliseconds / total).clamp(0.0, 1.0)
        : 0.0;
    return ((_currentIndex + part) / _queue.length).clamp(0.0, 1.0);
  }

  int get firstAhead =>
      _currentIndex +
      ((isPlaying || isPaused && _segmentDuration.inMilliseconds > 0) ? 1 : 0);

  int get readyAheadMs => _reserve.contiguousMs(
    firstAhead,
    _queue.length,
    _isChunkReady,
    activeRemainingMs: _activeRemainingMs,
  );

  double get bufferSecondsAhead => readyAheadMs / 1000.0;

  int get readyChunksAhead =>
      _reserve.contiguousChunkCount(firstAhead, _queue.length, _isChunkReady);

  double get readyFraction {
    if (_queue.isEmpty) return 0;
    if (isFullPaperCached) return 1;
    var i = firstAhead;
    while (i < _queue.length &&
        i < firstAhead + SpeechBuffer.maxSegments &&
        _isChunkReady(i) &&
        (_reserve.durations[i] ?? 0) > 0) {
      i++;
    }
    return i == firstAhead
        ? playedFraction
        : (i / _queue.length).clamp(playedFraction, 1.0);
  }

  double? get synthesisRatio => _reserve.realTimeFactor;
  int get bufferMisses => _reserve.misses;

  void _cancelReserve() {
    _fill?.cancel();
    _fill = null;
    _inFlight = null;
    _inFlightIndex = null;
  }

  void playNow() {
    if (!isPlaying && _queue.isNotEmpty) {
      unawaited(playCurrentSegment());
    }
  }

  /// Concurrent producer loop: keeps up to **60 seconds** / **4 chunks**
  /// synthesized ahead of playback without ever blocking the active chunk.
  void _fillReserve({bool opening = false}) {
    if (!_useConcurrentReserve ||
        _fill != null ||
        _isDisposed ||
        _queue.isEmpty ||
        !_neuralBackend.isNativeSupported) {
      return;
    }
    final token = CancellationToken();
    _fill = token;
    final voice = VoiceCatalog.findById(_settings.selectedVoiceId);
    final paperId = _activePaper?.id;
    final epochSnapshot = _cacheVoiceEpoch;
    _isFillingLookahead = true;
    _notifySafe();
    unawaited(() async {
      try {
        final dir = await voiceModelManager.getInstalledModelDirectory(voice);
        if (dir == null || token.isCancelled) return;
        while (!token.isCancelled &&
            !_isDisposed &&
            (isPlaying || (opening && _status == PlaybackStatus.idle))) {
          if (_cacheVoiceEpoch != epochSnapshot ||
              _activePaper?.id != paperId) {
            break;
          }
          final initial = opening && !isPlaying;
          final first = _currentIndex + (initial ? 0 : 1);
          final shouldKeepFilling = _reserve.needsMoreAhead(
            first,
            _queue.length,
            _isChunkReady,
            activeRemainingMs: _activeRemainingMs,
          );
          if (!shouldKeepFilling) break;
          var index = first;
          while (index < _queue.length &&
              index - first < SpeechBuffer.maxSegments &&
              _isChunkReady(index)) {
            index++;
          }
          if (index == _queue.length ||
              index - first >= SpeechBuffer.maxSegments) {
            break;
          }
          final segment = _queue[index];
          final segVoice = VoiceCatalog.findById(
            segment.voiceIdOverride ?? _settings.selectedVoiceId,
          );
          final pending = _synthesizeOrGetCached(
            chunkIndex: index,
            segment: segment,
            voice: segVoice,
            modelDir: dir,
            priority: TtsJobPriority.backgroundBake,
            cancelToken: token,
          );
          _inFlightIndex = index;
          _inFlight = pending;
          final file = await pending;
          if (token.isCancelled ||
              file == null ||
              index >= _queue.length ||
              _cacheVoiceEpoch != epochSnapshot ||
              _activePaper?.id != paperId) {
            break;
          }
          _inFlight = null;
          _inFlightIndex = null;
          if (index < _currentIndex) {
            continue;
          }
          if (_queue[index].spokenText != segment.spokenText) continue;
          _bakedChunkWavs[index] = file;
          if (index == _currentIndex + 1) unawaited(_primeNext());
          _prefetchRingBuffer[index] = file;
          _prebakedIndices.add(index);
          if ((_reserve.durations[index] ?? 0) <= 0) {
            final bytes = await file.readAsBytes();
            _reserve.recordDuration(index, SpeechBuffer.wavDurationMs(bytes));
          }
          _notifySafe();
        }
      } catch (_) {
        // Speculative lookahead failure must never interrupt playback.
      } finally {
        if (_fill == token) {
          _fill = null;
          _inFlight = null;
          _inFlightIndex = null;
          _isFillingLookahead = false;
          _notifySafe();
        }
      }
    }());
  }

  int _lastReserveCheck = -1;
  Duration _segmentPosition = Duration.zero;
  Duration _segmentDuration = Duration.zero;
  DateTime? _sleepTimerEndsAt;
  String? _statusMessage;
  bool _usingNativeEngine = true;

  Paper? get activePaper => _activePaper;
  ParsedDocument? get activeDocument => _activeDocument;
  List<NarrationSegment> get queue => _queue;
  int get currentIndex => _currentIndex;
  PlaybackStatus get status => _status;
  String get statusLabel => _status.label;
  ReadingMode get readingMode => _readingMode;
  NarrationSettings get settings => _settings;
  Duration get segmentPosition => _segmentPosition;
  Duration get segmentDuration => _segmentDuration;
  DateTime? get sleepTimerEndsAt => _sleepTimerEndsAt;
  String? get statusMessage => _statusMessage;
  bool get isPlaying => _status == PlaybackStatus.playing;
  bool get isPaused => _status == PlaybackStatus.paused;
  bool get isSynthesizing => _status == PlaybackStatus.synthesizing;

  bool get hasActivePaper => _activePaper != null && _queue.isNotEmpty;
  int get neuralModelLoadCount => _neuralBackend.modelLoadCount;
  String get activeExecutionProvider => _neuralBackend.activeExecutionProvider;
  Set<int> get prefetchedSegmentIndices =>
      Set<int>.unmodifiable(_prefetchRingBuffer.keys);

  bool get isPrebaking => _isPrebaking;
  bool get isFillingLookahead => _isFillingLookahead || _fill != null;
  int get prebakedChunkCount => _prebakedIndices.length;
  int get prebakeTotalChunks => _queue.length;
  double get prebakeProgress => _queue.isEmpty
      ? 0.0
      : (_prebakedIndices.length / _queue.length).clamp(0.0, 1.0);
  bool isChunkPrebaked(int index) => _prebakedIndices.contains(index);

  bool get isFullPaperCached =>
      !_streaming &&
      _queue.isNotEmpty &&
      _prebakedIndices.length >= _queue.length;
  EngineWarmupState get engineWarmupState => _engineWarmupState;
  bool get isEngineReady => _engineWarmupState == EngineWarmupState.ready;
  int get peakParallelBakeWorkers => _peakParallelBakeWorkers;
  String get engineWarmupLabel => switch (_engineWarmupState) {
    EngineWarmupState.warming => 'Warming Engine...',
    EngineWarmupState.ready => 'Engine Ready (Offline)',
    EngineWarmupState.idle => 'Warming Engine...',
  };

  /// Counts how many upcoming chunks in `[N+1 .. N+4]` are ready.
  int get lookaheadBufferedCount {
    if (_queue.isEmpty) return 0;
    var count = 0;
    final end = (_currentIndex + lookaheadWindowSize).clamp(
      0,
      _queue.length - 1,
    );
    for (var i = _currentIndex + 1; i <= end; i++) {
      if (_prefetchRingBuffer.containsKey(i) ||
          _bakedChunkWavs.containsKey(i)) {
        count++;
      }
    }
    return count;
  }

  String? get prebakeStatusLabel {
    if (_queue.isEmpty) return null;
    final done = _prebakedIndices.length;
    final total = _queue.length;
    if (done >= total) return '100% Cached · Ready Offline';
    if (_isPrebaking) {
      final pct = (prebakeProgress * 100).round().clamp(0, 99);
      return 'Downloading offline audio: $done/$total chunks ($pct%)';
    }
    if (readyAheadMs > 0 && (isPlaying || isPaused)) {
      final seconds = readyAheadMs ~/ 1000;
      return '$seconds s ${isPlaying ? "ready ahead" : "ready"}';
    }
    if (done > 0) {
      return '$done/$total chunks cached';
    }
    return null;
  }

  NarrationSegment? get currentSegment =>
      (_currentIndex >= 0 && _currentIndex < _queue.length)
      ? _queue[_currentIndex]
      : null;

  double get overallProgress => _queue.isEmpty
      ? 0.0
      : ((_currentIndex + 1) / _queue.length).clamp(0.0, 1.0);

  Duration? get remainingSleepTime {
    if (_sleepTimerEndsAt == null) return null;
    final diff = _sleepTimerEndsAt!.difference(DateTime.now());
    return diff.isNegative ? Duration.zero : diff;
  }

  void setLoadingPdfState(bool loading) {
    if (loading) {
      _status = PlaybackStatus.loadingPdf;
      _statusMessage = 'Parsing PDF layout & reading order...';
    } else if (_status == PlaybackStatus.loadingPdf) {
      _status = PlaybackStatus.idle;
      _statusMessage = null;
    }
    notifyListeners();
  }

  void setDownloadingVoiceState(bool downloading) {
    if (downloading) {
      _status = PlaybackStatus.downloadingVoice;
      _statusMessage = 'Downloading offline Kokoro voice engine...';
    } else if (_status == PlaybackStatus.downloadingVoice) {
      _status = PlaybackStatus.idle;
      _statusMessage = null;
    }
    notifyListeners();
  }

  /// Pre-warms parser regex tables and Kokoro-ONNX (`af_heart`) singleton with
  /// a silent 1-word warmup synthesis at launch.
  Future<void> prewarmAllAtLaunch() async {
    _engineWarmupState = EngineWarmupState.warming;
    _notifySafe();
    try {
      const warmupLayout = ExtractedDocumentLayout(
        pages: [
          ExtractedPageLayout(
            pageNumber: 1,
            pageWidth: 612,
            pageHeight: 792,
            spans: [
              ExtractedTextSpan(
                text: 'Warmup Research Paper',
                left: 72,
                top: 72,
                right: 400,
                bottom: 92,
                fontSize: 18,
              ),
              ExtractedTextSpan(
                text: 'Abstract: Warming offline engine [1].',
                left: 72,
                top: 130,
                right: 460,
                bottom: 144,
                fontSize: 11,
              ),
            ],
          ),
        ],
      );
      final quickDoc = const ScientificDocumentParser().parse(
        paperId: '_warmup_',
        layout: warmupLayout,
      );
      pipeline.buildQueue(document: quickDoc, settings: _settings);

      await prewarmActiveVoice();
    } catch (_) {
      // Never block app launch on warmup failure
    } finally {
      _engineWarmupState = EngineWarmupState.ready;
      _notifySafe();
    }
  }

  /// Pre-loads the singleton Kokoro/Piper model once in the background worker
  /// isolate (with silent 1-word kernel warmup).
  Future<void> prewarmActiveVoice() async {
    try {
      if (_neuralBackend is TtsWorkerIsolate &&
          _settings.parallelSynthesisWorkers > 0) {
        _neuralBackend.configureWorkerCount(_settings.parallelSynthesisWorkers);
      }
      final voice = VoiceCatalog.findById(_settings.selectedVoiceId);
      if (voice.engineType == VoiceEngineType.systemNative) return;
      final modelDir = await voiceModelManager.getInstalledModelDirectory(
        voice,
      );
      if (modelDir != null) {
        await _neuralBackend.prewarmModel(
          profile: voice,
          modelDir: modelDir,
          useExperimentalNnapi: _settings.androidExperimentalNnapi,
        );
      }
    } catch (_) {}
  }

  void _cancelActiveWorkAndFlush({
    bool clearPrebake = false,
    bool cancelPrebake = true,
  }) {
    _dropStandby();
    _cancelReserve();
    _playbackSessionToken++;
    _pauseDelayTimer?.cancel();
    _activeCancelToken?.cancel();
    _activeCancelToken = null;
    _prefetchCancelToken?.cancel();
    _prefetchCancelToken = null;
    _isFillingLookahead = false;
    if (cancelPrebake) {
      _prebakeCancelToken?.cancel();
      _prebakeCancelToken = null;
      _isPrebaking = false;
    }
    _prefetchRingBuffer.clear();
    if (clearPrebake) {
      _cacheVoiceEpoch++;
      _reserve = SpeechBuffer();
      _prebakedIndices.clear();
      _bakedChunkWavs.clear();
    }
    _neuralBackend.cancelPending();
  }

  String _activePaperHashKey() {
    final hash = _activePaper?.fileHash.trim() ?? '';
    if (hash.isNotEmpty) return hash;
    return _activePaper?.id ?? 'paper';
  }

  Future<void> _hydrateFromPersistentPaperCache({int? only}) async {
    if (_activePaper == null || _queue.isEmpty) return;
    final voice = VoiceCatalog.findById(_settings.selectedVoiceId);
    if (voice.engineType == VoiceEngineType.systemNative) return;
    final expectedEpoch = _cacheVoiceEpoch;
    final expectedPaperId = _activePaper!.id;
    final expectedVoiceId = voice.id;
    final expectedSpeed = _settings.playbackSpeed;

    final manifest = await audioCache.loadPaperManifest(
      pdfSha256: _activePaperHashKey(),
      voiceId: expectedVoiceId,
      expectedSpeed: expectedSpeed,
      verify: false,
    );
    if (manifest == null ||
        manifest.chunks.isEmpty ||
        _isDisposed ||
        _cacheVoiceEpoch != expectedEpoch ||
        _activePaper?.id != expectedPaperId ||
        _settings.selectedVoiceId != expectedVoiceId ||
        (_settings.playbackSpeed - expectedSpeed).abs() > 0.015) {
      return;
    }

    for (final entry in manifest.chunks.entries) {
      final idx = entry.key;
      if (only != null && idx != only) continue;
      final cached = entry.value;
      if (idx < 0 || idx >= _queue.length) continue;
      final segment = _queue[idx];
      if (cached.displayText != segment.displayText ||
          cached.phrasedText != segment.spokenText) {
        continue;
      }
      final wavFile = File(cached.audioPath);
      if (!wavFile.uri.pathSegments.last.startsWith('chunk_') &&
          wavFile.uri.pathSegments.last !=
              '${audioCache.computeKey(spokenText: segment.spokenText, voiceId: voice.id, speed: expectedSpeed, pauseAfterMs: segment.pauseAfterMs)}.wav') {
        continue;
      }
      if (!await audioCache.validPcm(wavFile)) continue;
      if (_isDisposed ||
          _cacheVoiceEpoch != expectedEpoch ||
          _activePaper?.id != expectedPaperId ||
          _settings.selectedVoiceId != expectedVoiceId) {
        return;
      }
      _prebakedIndices.add(idx);
      _bakedChunkWavs[idx] = wavFile;
      var durMs = cached.durationMs;
      if (durMs <= 0) {
        try {
          durMs = SpeechBuffer.wavDurationMs(await wavFile.readAsBytes());
        } catch (_) {}
      }
      if (durMs > 0) _reserve.recordDuration(idx, durMs);
    }
    _notifySafe();
  }

  /// Explicit opt-in "Download Full Audio for Offline" action.
  void downloadFullPaperForOffline({int startIndex = 0}) {
    startBackgroundPrebake(startIndex: startIndex);
  }

  void startBackgroundPrebake({int startIndex = 0}) {
    if (_activePaper == null || _queue.isEmpty) return;
    final voice = VoiceCatalog.findById(_settings.selectedVoiceId);
    if (voice.engineType == VoiceEngineType.systemNative ||
        !_neuralBackend.isNativeSupported) {
      return;
    }
    if (_prebakedIndices.length >= _queue.length) {
      _isPrebaking = false;
      _notifySafe();
      return;
    }

    _prebakeCancelToken?.cancel();
    final token = CancellationToken();
    _prebakeCancelToken = token;
    final paperId = _activePaper!.id;
    final voiceId = voice.id;
    final speedSnapshot = _settings.playbackSpeed;
    final expectedEpoch = _cacheVoiceEpoch;
    _isPrebaking = true;
    _notifySafe();

    unawaited(() async {
      try {
        final modelDir = await voiceModelManager.getInstalledModelDirectory(
          voice,
        );
        if (modelDir == null ||
            token.isCancelled ||
            _isDisposed ||
            _cacheVoiceEpoch != expectedEpoch ||
            _activePaper?.id != paperId) {
          _isPrebaking = false;
          _notifySafe();
          return;
        }

        await _hydrateFromPersistentPaperCache();
        if (token.isCancelled ||
            _isDisposed ||
            _cacheVoiceEpoch != expectedEpoch ||
            _activePaper?.id != paperId) {
          return;
        }

        bool isStillValid() =>
            !token.isCancelled &&
            !_isDisposed &&
            _cacheVoiceEpoch == expectedEpoch &&
            _activePaper?.id == paperId &&
            _settings.selectedVoiceId == voiceId &&
            (_settings.playbackSpeed - speedSnapshot).abs() < 0.015;

        // 1. Priority 0 (Instant Play)
        final total0 = _queue.length;
        final clampedStart = startIndex.clamp(0, total0 - 1);
        final priorityZeroTargets = <int>[
          clampedStart,
          if (clampedStart + 1 < total0) clampedStart + 1,
        ];
        for (final idx in priorityZeroTargets) {
          if (!isStillValid() || idx >= _queue.length) break;
          if (_prebakedIndices.contains(idx)) continue;
          try {
            final wav = await _synthesizeOrGetCached(
              chunkIndex: idx,
              segment: _queue[idx],
              voice: voice,
              modelDir: modelDir,
              priority: TtsJobPriority.instant,
              cancelToken: token,
            );
            if (wav != null && isStillValid()) {
              _prebakedIndices.add(idx);
              _bakedChunkWavs[idx] = wav;
              if (idx >= _currentIndex &&
                  idx <= _currentIndex + prefetchWindowSize) {
                _prefetchRingBuffer[idx] = wav;
              }
              _notifySafe();
            }
          } catch (_) {}
        }

        // 2. Priority 1 (Bounded Parallel Worker Pool)
        final configured = _settings.parallelSynthesisWorkers > 0
            ? _settings.parallelSynthesisWorkers
            : _neuralBackend.maxConcurrentWorkers;
        final workerCount = configured.clamp(1, 4);
        var activeNow = 0;

        var pass = 0;
        while (isStillValid() && pass < 3) {
          pass++;
          final total = _queue.length;
          if (total == 0) break;
          final s = startIndex.clamp(0, total - 1);
          final pending = Queue<int>();
          for (var i = s; i < total; i++) {
            if (!_prebakedIndices.contains(i)) pending.add(i);
          }
          for (var i = 0; i < s; i++) {
            if (!_prebakedIndices.contains(i)) pending.add(i);
          }
          if (pending.isEmpty) break;

          var bakedAnyInPass = false;
          final poolSize = workerCount.clamp(1, pending.length);

          Future<void> runWorker() async {
            while (isStillValid() && pending.isNotEmpty) {
              final idx = pending.removeFirst();
              if (idx >= _queue.length || _prebakedIndices.contains(idx)) {
                continue;
              }
              activeNow++;
              if (activeNow > _peakParallelBakeWorkers) {
                _peakParallelBakeWorkers = activeNow;
              }
              try {
                final wav = await _synthesizeOrGetCached(
                  chunkIndex: idx,
                  segment: _queue[idx],
                  voice: voice,
                  modelDir: modelDir,
                  priority: TtsJobPriority.backgroundBake,
                  cancelToken: token,
                );
                if (wav != null && isStillValid()) {
                  _prebakedIndices.add(idx);
                  _bakedChunkWavs[idx] = wav;
                  bakedAnyInPass = true;
                  if (idx >= _currentIndex &&
                      idx <= _currentIndex + prefetchWindowSize) {
                    _prefetchRingBuffer[idx] = wav;
                  }
                  _notifySafe();
                }
              } catch (_) {
                // Skip failed chunk safely without stalling parallel pool
              } finally {
                activeNow--;
              }
            }
          }

          await Future.wait(List.generate(poolSize, (_) => runWorker()));
          if (_prebakedIndices.length >= _queue.length || !bakedAnyInPass) {
            break;
          }
        }
      } finally {
        if (_prebakeCancelToken == token) {
          _isPrebaking = false;
          _notifySafe();
        }
      }
    }());
  }

  // A single muted-by-inactivity standby source absorbs file open and decode
  // costs without starting an additional speech model or playing out of order.
  AudioPlayer? _standby;
  String? _standbyPath;
  bool _primed = false;
  void _dropStandby() {
    final old = _standby;
    _standby = null;
    _primed = false;
    _standbyPath = null;
    if (old != null) unawaited(old.dispose().catchError((Object _) {}));
  }

  Future<void> _primeNext() async {
    if (!enablePlatformAudio ||
        _isDisposed ||
        _usingNativeEngine ||
        !isPlaying ||
        !(_settings.smartPreparation ||
            _settings.downloadFullAudioForOffline)) {
      return;
    }
    final next = _bakedChunkWavs[_currentIndex + 1];
    if (next == null || next.path == _standbyPath) return;
    _dropStandby();
    final player = AudioPlayer();
    _standby = player;
    _standbyPath = next.path;
    try {
      await player.setSource(DeviceFileSource(next.path));
      if (identical(_standby, player)) _primed = true;
    } catch (_) {
      if (identical(_standby, player)) _dropStandby();
    }
  }

  void _attachPlayer(AudioPlayer player) {
    _playerCompleteSub?.cancel();
    _playerDurSub?.cancel();
    _playerPosSub?.cancel();
    _playerLogSub?.cancel();
    _audioPlayer = player;
    _playerCompleteSub = player.onPlayerComplete.listen((_) {
      if (identical(_audioPlayer, player)) _handleSegmentFinished();
    });
    _playerPosSub = player.onPositionChanged.listen((pos) {
      if (!identical(_audioPlayer, player)) return;
      _segmentPosition = pos;
      if (isPlaying && _fill == null && pos.inSeconds != _lastReserveCheck) {
        _lastReserveCheck = pos.inSeconds;
        if (_currentIndex + 1 < _queue.length &&
            bufferedMs < SpeechBuffer.minTargetMs) {
          _fillReserve();
        }
      }
      notifyListeners();
    });
    _playerDurSub = player.onDurationChanged.listen((dur) {
      if (!identical(_audioPlayer, player)) return;
      _segmentDuration = dur;
      notifyListeners();
    });
    _playerLogSub = player.onLog.listen((msg) {
      if (!identical(_audioPlayer, player)) return;
      final lower = msg.toLowerCase();
      if (lower.contains('error') || lower.contains('failed')) {
        _traceAudio('[RR Audio] AudioPlayer log error: $msg');
        if (_status == PlaybackStatus.playing) {
          _status = PlaybackStatus.error;
          _statusMessage = 'Audio playback error: $msg';
          notifyListeners();
        }
      }
    });
  }

  StreamSubscription<String>? _playerLogSub;

  Future<void> _ensureAudioSessionActive() async {
    if (kIsWeb || !(Platform.isAndroid || Platform.isIOS || Platform.isMacOS)) {
      return;
    }
    try {
      final session = await AudioSession.instance;
      await session.setActive(true);
    } catch (e) {
      _traceAudio('[RR Audio] AudioSession setActive failed: $e');
    }
  }

  Future<void> _initAudioSubsystem() async {
    try {
      _attachPlayer(AudioPlayer());
      await _nativeEngine.initialize(
        onComplete: _handleSegmentFinished,
        onError: () {
          _status = PlaybackStatus.error;
          _statusMessage =
              'Offline speech engine encountered a playback error.';
          notifyListeners();
        },
      );

      if (!kIsWeb &&
          (Platform.isAndroid || Platform.isIOS || Platform.isMacOS)) {
        final session = await AudioSession.instance;
        await session.configure(const AudioSessionConfiguration.speech());
        session.interruptionEventStream.listen((event) {
          if (event.begin && isPlaying) {
            pause();
          }
        });
        session.becomingNoisyEventStream.listen((_) {
          if (isPlaying) pause();
        });
      }

      if (!kIsWeb && Platform.isAndroid) {
        try {
          _mediaHandler = await AudioService.init(
            builder: () => ResearchAudioHandler(
              onPlay: resume,
              onPause: pause,
              onStop: stop,
              onSkipNext: nextParagraph,
              onSkipPrevious: previousParagraph,
            ),
            config: const AudioServiceConfig(
              androidNotificationChannelId: 'com.utsav.research_reader.audio',
              androidNotificationChannelName: 'Research Reader Narration',
              androidNotificationOngoing: true,
            ),
          );
        } catch (_) {}
      }
    } catch (e) {
      _traceAudio('[RR Audio] _initAudioSubsystem failed: $e');
    }
  }

  void updateSettings(NarrationSettings newSettings) {
    final needsRebuild =
        newSettings.researchPaperMode != _settings.researchPaperMode ||
        newSettings.skipCitations != _settings.skipCitations ||
        newSettings.skipReferencesSection != _settings.skipReferencesSection ||
        newSettings.skipTrailingBoilerplateSections !=
            _settings.skipTrailingBoilerplateSections ||
        newSettings.skipFigureCaptions != _settings.skipFigureCaptions ||
        newSettings.includeTableRanges != _settings.includeTableRanges ||
        newSettings.skipTables != _settings.skipTables ||
        newSettings.skipFootnotes != _settings.skipFootnotes ||
        newSettings.summarizeFiguresAndTables !=
            _settings.summarizeFiguresAndTables ||
        newSettings.equationMode != _settings.equationMode ||
        newSettings.customPronunciations != _settings.customPronunciations ||
        newSettings.readingRules.toJson().toString() !=
            _settings.readingRules.toJson().toString();

    final changedMode =
        newSettings.smartPreparation != _settings.smartPreparation ||
        newSettings.downloadFullAudioForOffline !=
            _settings.downloadFullAudioForOffline;
    final changedSpeech =
        newSettings.selectedVoiceId != _settings.selectedVoiceId ||
        newSettings.playbackSpeed != _settings.playbackSpeed ||
        newSettings.sentencePauseMs != _settings.sentencePauseMs ||
        newSettings.paragraphPauseMs != _settings.paragraphPauseMs ||
        newSettings.sectionPauseMs != _settings.sectionPauseMs;
    if (changedMode || changedSpeech || needsRebuild) {
      _dropStandby();
      _prebakeCancelToken?.cancel();
      _isPrebaking = false;
      _cancelReserve();
      _prefetchCancelToken?.cancel();
      if (changedSpeech || needsRebuild) {
        _cacheVoiceEpoch++;
        _reserve = SpeechBuffer();
        _prebakedIndices.clear();
        _bakedChunkWavs.clear();
        _prefetchRingBuffer.clear();
      }
    }
    _settings = newSettings;
    if (enablePlatformAudio) {
      _audioPlayer?.setVolume(newSettings.volume.clamp(0.0, 1.0));
    }

    if ((needsRebuild || changedSpeech) &&
        _activeDocument != null &&
        _activePaper != null) {
      final prevBlockIdx = currentSegment?.blockIndex ?? 0;
      _queue = pipeline.buildQueue(
        document: _activeDocument!,
        settings: _settings,
        mode: _readingMode == ReadingMode.continueReading
            ? ReadingMode.fullPaper
            : _readingMode,
      );
      _currentIndex = _findClosestSegmentForBlock(prevBlockIdx);
    }
    if (changedMode || changedSpeech || needsRebuild) {
      if (_settings.downloadFullAudioForOffline && _queue.isNotEmpty) {
        startBackgroundPrebake(startIndex: _currentIndex);
      } else {
        _prepareIdle();
      }
    }
    if ((changedMode || changedSpeech || needsRebuild) && isPlaying) {
      _fillReserve();
    }
    notifyListeners();
  }

  Future<void> loadPaper({
    required Paper paper,
    required ParsedDocument document,
    ReadingMode mode = ReadingMode.continueReading,
    Set<String> selectedSectionIds = const {},
    int? startFromBlockIndex,
    bool autoPlay = false,
  }) async {
    final load = ++_loadId;
    await stop(persist: false);
    if (load != _loadId || _isDisposed) return;
    _streaming = false;
    _atFrontier = false;
    _activePaper = paper;
    _activeDocument = document;
    _readingMode = mode;

    final effectiveBuildMode = mode == ReadingMode.continueReading
        ? ReadingMode.fullPaper
        : mode;

    _queue = pipeline.buildQueue(
      document: document,
      settings: _settings,
      mode: effectiveBuildMode,
      selectedSectionIds: selectedSectionIds,
      startFromBlockIndex: startFromBlockIndex,
    );

    if (mode == ReadingMode.continueReading) {
      final saved = await repository.getReadingProgress(paper.id);
      if (load != _loadId || _isDisposed) return;
      if (saved != null && _queue.isNotEmpty) {
        _currentIndex = _findClosestSegmentForBlock(saved.currentBlockIndex);
        if (saved.voiceId.isNotEmpty) {
          _settings = _settings.copyWith(
            selectedVoiceId: saved.voiceId,
            playbackSpeed: saved.playbackSpeed,
          );
        }
      } else {
        _currentIndex = 0;
      }
    } else {
      _currentIndex = 0;
    }

    _status = PlaybackStatus.idle;
    _statusMessage = null;
    _cacheVoiceEpoch++;
    _reserve = SpeechBuffer();
    _prebakedIndices.clear();
    _bakedChunkWavs.clear();
    if (_settings.smartPreparation && !autoPlay) _prepareIdle();
    // Validate just the requested legacy entry first. Avoid opening every
    // audio file before the user can hear a paper with a long history.
    await _hydrateFromPersistentPaperCache(
      only: autoPlay ? _currentIndex : null,
    );
    if (load != _loadId || _isDisposed) return;
    notifyListeners();

    if (autoPlay && _queue.isNotEmpty) {
      await playCurrentSegment();
      if (load == _loadId && !_isDisposed) {
        unawaited(_hydrateFromPersistentPaperCache().catchError((Object _) {}));
      }
    } else if (_settings.downloadFullAudioForOffline &&
        _queue.isNotEmpty &&
        _prebakedIndices.length < _queue.length) {
      startBackgroundPrebake(startIndex: _currentIndex);
    }
  }

  /// Open paper immediately with zero upfront TTS wait (zero 13–15s delay).
  Future<void> startStreamingFromPageOne({
    required Paper quickPaper,
    required ParsedDocument pageOneDocument,
    bool autoPlay = false,
  }) async {
    if (_activePaper?.id == quickPaper.id &&
        _activeDocument != null &&
        _activeDocument!.blocks.any((b) => b.pageNumber > 1)) {
      return;
    }
    final load = ++_loadId;
    await stop(persist: false);
    if (load != _loadId || _isDisposed) return;
    _atFrontier = false;
    _streaming = true;
    _activePaper = quickPaper;
    _activeDocument = pageOneDocument;
    _readingMode = ReadingMode.fullPaper;
    _queue = pipeline.buildQueue(
      document: pageOneDocument,
      settings: _settings,
      mode: ReadingMode.fullPaper,
    );
    if (_queue.length > 1 &&
        _queue.last.blockType == DocumentBlockType.bodyParagraph &&
        !RegExp(r'[.!?]$').hasMatch(_queue.last.displayText)) {
      _queue = _queue.sublist(0, _queue.length - 1);
    }
    _currentIndex = 0;
    _cacheVoiceEpoch++;
    _reserve = SpeechBuffer();
    _prebakedIndices.clear();
    _bakedChunkWavs.clear();
    _status = PlaybackStatus.idle;
    _statusMessage = null;
    if (_settings.smartPreparation && !autoPlay) _prepareIdle();
    // Validate just the requested legacy entry first. Avoid opening every
    // audio file before the user can hear a paper with a long history.
    await _hydrateFromPersistentPaperCache(
      only: autoPlay ? _currentIndex : null,
    );
    if (load != _loadId || _isDisposed) return;
    notifyListeners();

    if (autoPlay && _queue.isNotEmpty) {
      await playCurrentSegment();
      if (load == _loadId && !_isDisposed) {
        unawaited(_hydrateFromPersistentPaperCache().catchError((Object _) {}));
      }
    } else if (_settings.downloadFullAudioForOffline &&
        _queue.isNotEmpty &&
        _prebakedIndices.length < _queue.length) {
      startBackgroundPrebake(startIndex: 0);
    }
  }

  /// Seamlessly appends the full multi-page text queue once background layout
  /// detection / PDF text extraction finishes.
  void upgradeToFullDocumentSeamless({
    required Paper fullPaper,
    required ParsedDocument fullDocument,
  }) {
    if (_activePaper?.id != fullPaper.id) return;
    _streaming = false;
    _activePaper = fullPaper;
    _activeDocument = fullDocument;

    final fullQueue = pipeline.buildQueue(
      document: fullDocument,
      settings: _settings,
      mode: _readingMode == ReadingMode.continueReading
          ? ReadingMode.fullPaper
          : _readingMode,
    );
    if (fullQueue.isEmpty) return;

    final anchor = currentSegment;
    final located = fullQueue.indexWhere(
      (s) =>
          s.sourceId == anchor?.sourceId &&
          s.displayText == anchor?.displayText,
    );
    final clampedIndex = located >= 0
        ? located
        : _currentIndex.clamp(0, fullQueue.length - 1);
    if (_inFlightIndex case final int i) {
      if (i >= fullQueue.length ||
          i >= _queue.length ||
          fullQueue[i].spokenText != _queue[i].spokenText) {
        _fill?.cancel();
        _fill = null;
        _inFlight = null;
        _inFlightIndex = null;
      }
    }
    bool changed(int i) =>
        i >= fullQueue.length ||
        i >= _queue.length ||
        fullQueue[i].spokenText != _queue[i].spokenText;
    _bakedChunkWavs.removeWhere((i, _) => changed(i));
    _prefetchRingBuffer.removeWhere((i, _) => changed(i));
    _prebakedIndices.removeWhere(changed);
    _reserve.durations.removeWhere((i, _) => changed(i));
    if (_queue.asMap().keys.any(changed)) {
      _prebakeCancelToken?.cancel();
      _isPrebaking = false;
      _dropStandby();
    }
    _queue = fullQueue;
    _currentIndex = clampedIndex;
    if (_atFrontier) {
      _atFrontier = false;
      if (isPlaying) _handleSegmentFinished();
    }
    _prepareIdle();
    notifyListeners();

    if (_useConcurrentReserve && isPlaying && !_usingNativeEngine) {
      _fillReserve();
    } else if (_settings.downloadFullAudioForOffline &&
        _prebakedIndices.length < _queue.length &&
        !_isPrebaking) {
      startBackgroundPrebake(startIndex: _currentIndex);
    }
  }

  /// Jumps accurately to the exact sentence matching a clicked PDF page &
  /// normalized tap point, canceling stale lookahead and playing immediately.
  Future<bool> playFromPdfTap({
    required int pageNumber,
    required double normalizedX,
    required double normalizedY,
  }) async {
    if (_queue.isEmpty) return false;

    for (var i = 0; i < _queue.length; i++) {
      final seg = _queue[i];
      for (final hr in seg.effectiveHighlightRects) {
        if (hr.pageNumber != pageNumber) continue;
        final b = hr.bounds;
        if (normalizedX >= b.left - 0.015 &&
            normalizedX <= b.right + 0.015 &&
            normalizedY >= b.top - 0.01 &&
            normalizedY <= b.bottom + 0.01) {
          await playFromSegmentIndex(i);
          return true;
        }
      }
    }

    for (var i = 0; i < _queue.length; i++) {
      final seg = _queue[i];
      if (seg.pageNumber != pageNumber || seg.bounds == null) continue;
      final b = seg.bounds!;
      if (normalizedX >= b.left - 0.02 &&
          normalizedX <= b.right + 0.02 &&
          normalizedY >= b.top - 0.015 &&
          normalizedY <= b.bottom + 0.015) {
        await playFromSegmentIndex(i);
        return true;
      }
    }

    int? bestIdx;
    var bestDist = double.infinity;
    final tappedLeftHalf = normalizedX < 0.5;
    for (var i = 0; i < _queue.length; i++) {
      final seg = _queue[i];
      for (final hr in seg.effectiveHighlightRects) {
        if (hr.pageNumber != pageNumber) continue;
        final b = hr.bounds;
        final segCenterX = (b.left + b.right) / 2.0;
        final isFullWidth = (b.right - b.left) > 0.52;
        if (!isFullWidth && (segCenterX < 0.5) != tappedLeftHalf) {
          continue;
        }
        final cy = (b.top + b.bottom) / 2.0;
        final dist =
            (cy - normalizedY).abs() + (segCenterX - normalizedX).abs() * 0.25;
        if (dist < bestDist) {
          bestDist = dist;
          bestIdx = i;
        }
      }
    }

    if (bestIdx != null) {
      await playFromSegmentIndex(bestIdx);
      return true;
    }
    return false;
  }

  Future<void> playFromBlockIndex(int blockIndex) async {
    if (_activePaper == null || _activeDocument == null) return;
    if (_queue.isEmpty) {
      _queue = pipeline.buildQueue(
        document: _activeDocument!,
        settings: _settings,
        mode: ReadingMode.fullPaper,
      );
    }
    _currentIndex = _findClosestSegmentForBlock(blockIndex);
    await playCurrentSegment();
  }

  Future<void> playFromSegmentIndex(int segmentIndex) async {
    if (_queue.isEmpty) return;
    _currentIndex = segmentIndex.clamp(0, _queue.length - 1);
    await playCurrentSegment();
  }

  /// Priority 0 instant start: cancels stale lookahead on jumps, synthesizes
  /// ONLY the current target chunk immediately, starts speaking the moment it
  /// finishes, and kicks off the **60s** concurrent producer right behind it.
  Future<void> playCurrentSegment({
    bool keepReserve = false,
    bool advancing = false,
  }) async {
    if (_queue.isEmpty) {
      _status = PlaybackStatus.idle;
      _statusMessage = 'No narratable text segments found in this document.';
      notifyListeners();
      return;
    }

    final alreadyBakedFile =
        _prefetchRingBuffer[_currentIndex] ?? _bakedChunkWavs[_currentIndex];
    final hasInstantCachedWav = alreadyBakedFile != null;

    final preservedLookahead = <int, File>{};
    if (keepReserve || advancing) {
      for (
        var i = _currentIndex + 1;
        i <= _currentIndex + lookaheadWindowSize;
        i++
      ) {
        final f = _prefetchRingBuffer[i];
        if (f != null) {
          preservedLookahead[i] = f;
        }
      }
    }
    if ((keepReserve || preparingOpening) &&
        _useConcurrentReserve &&
        (_inFlightIndex == null || _inFlightIndex! >= _currentIndex)) {
      _playbackSessionToken++;
      _activeCancelToken?.cancel();
      _pauseDelayTimer?.cancel();
      if (advancing && !hasInstantCachedWav) _reserve.misses++;
    } else {
      _cancelActiveWorkAndFlush(
        cancelPrebake:
            !_settings.downloadFullAudioForOffline || !hasInstantCachedWav,
      );
    }
    final token = _playbackSessionToken;
    _prefetchRingBuffer.removeWhere(
      (i, _) =>
          i < _currentIndex || i > _currentIndex + SpeechBuffer.maxSegments,
    );
    _prefetchRingBuffer.addAll(preservedLookahead);
    if (enablePlatformAudio && !advancing) {
      try {
        if (_usingNativeEngine) await _nativeEngine.stop();
        if (token != _playbackSessionToken) return;
        await _audioPlayer?.stop();
      } catch (_) {}
    }

    if (token != _playbackSessionToken || _isDisposed) return;
    final cancelToken = CancellationToken();
    _activeCancelToken = cancelToken;

    final segment0 = _queue[_currentIndex];
    _traceAudio(
      '[RR Audio] t0=playTrigger idx=$_currentIndex advancing=$advancing cached=$hasInstantCachedWav chars=${segment0.spokenText.length}',
    );
    _atFrontier = false;
    _status = PlaybackStatus.synthesizing;
    _statusMessage = null;
    _segmentPosition = Duration.zero;
    _segmentDuration = Duration.zero;
    notifyListeners();

    try {
      // Never block Priority-0 click-to-speak on SQLite disk I/O.
      unawaited(_persistProgress().catchError((Object _) {}));
      if (token != _playbackSessionToken || cancelToken.isCancelled) return;

      final segment = _queue[_currentIndex];
      final voice = VoiceCatalog.findById(
        segment.voiceIdOverride ?? _settings.selectedVoiceId,
      );

      if (voice.engineType != VoiceEngineType.systemNative) {
        final modelDir = await voiceModelManager.getInstalledModelDirectory(
          voice,
        );
        if (token != _playbackSessionToken || cancelToken.isCancelled) return;

        if (modelDir != null && _neuralBackend.isNativeSupported) {
          File? wavFile = hasInstantCachedWav
              ? alreadyBakedFile
              : (_bakedChunkWavs[_currentIndex] ??
                    _prefetchRingBuffer.remove(_currentIndex));
          if (wavFile != null && !await wavFile.exists()) {
            wavFile = null;
          }
          if (wavFile == null &&
              _inFlightIndex == _currentIndex &&
              _inFlight != null) {
            try {
              wavFile = await _inFlight;
            } catch (_) {
              /* retry in foreground */
            }
            if (token != _playbackSessionToken || cancelToken.isCancelled) {
              return;
            }
          }
          if (wavFile == null) {
            _traceAudio(
              '[RR Audio] t1=chunkQueued idx=$_currentIndex voice=${voice.id} modelDir=$modelDir',
            );
          }
          wavFile ??= await _synthesizeOrGetCached(
            chunkIndex: _currentIndex,
            segment: segment,
            voice: voice,
            modelDir: modelDir,
            priority: TtsJobPriority.instant,
            cancelToken: cancelToken,
          );
          if (token != _playbackSessionToken || cancelToken.isCancelled) return;

          if (wavFile == null) {
            final reason =
                _neuralBackend.lastError ??
                'Kokoro synthesis returned no audio samples.';
            _traceAudio('[RR Audio] ERROR idx=$_currentIndex reason=$reason');
            _status = PlaybackStatus.error;
            _statusMessage = 'Kokoro synthesis failed: $reason';
            notifyListeners();
            return;
          }

          _prebakedIndices.add(_currentIndex);
          _bakedChunkWavs[_currentIndex] = wavFile;
          _prefetchRingBuffer.remove(_currentIndex);
          var measuredMs = _reserve.durations[_currentIndex] ?? 0;
          if (measuredMs <= 0) {
            try {
              measuredMs = SpeechBuffer.wavDurationMs(
                await wavFile.readAsBytes(),
              );
              if (measuredMs > 0) {
                _reserve.recordDuration(_currentIndex, measuredMs);
              }
            } catch (_) {}
          }
          if (measuredMs > 0) {
            _segmentDuration = Duration(milliseconds: measuredMs);
          }
          _usingNativeEngine = false;
          if (enablePlatformAudio && _audioPlayer != null) {
            await _ensureAudioSessionActive();
            if (token != _playbackSessionToken || cancelToken.isCancelled) {
              return;
            }
            final primed =
                _primed && _standby != null && _standbyPath == wavFile.path;
            if (primed) {
              final previous = _audioPlayer!;
              _attachPlayer(_standby!);
              _standby = null;
              _standbyPath = null;
              _primed = false;
              if (measuredMs > 0) {
                _segmentDuration = Duration(milliseconds: measuredMs);
              }
              unawaited(previous.dispose().catchError((Object _) {}));
            }
            await _audioPlayer!.setVolume(_settings.volume.clamp(0.0, 1.0));
            if (token != _playbackSessionToken || cancelToken.isCancelled) {
              return;
            }
            if (primed) {
              try {
                await _audioPlayer!.resume();
              } catch (_) {
                if (token != _playbackSessionToken) return;
                await _audioPlayer!.play(DeviceFileSource(wavFile.path));
              }
            } else {
              await _audioPlayer!.play(DeviceFileSource(wavFile.path));
            }
            if (token != _playbackSessionToken || cancelToken.isCancelled) {
              return;
            }
          }
          _traceAudio(
            '[RR Audio] t4=audioStarted idx=$_currentIndex durationMs=$measuredMs file=${wavFile.path}',
          );
          _status = PlaybackStatus.playing;
          // Expose already-cached lookahead chunks immediately for 0ms transitions & accurate ready pill
          for (
            var i = _currentIndex + 1;
            i <= _currentIndex + lookaheadWindowSize && i < _queue.length;
            i++
          ) {
            final cached = _bakedChunkWavs[i];
            if (cached != null) _prefetchRingBuffer[i] = cached;
          }
          unawaited(_primeNext());
          _updateMediaSession();
          notifyListeners();
          if (_settings.downloadFullAudioForOffline) {
            if (_prebakedIndices.length < _queue.length && !_isPrebaking) {
              final nextStart = (_currentIndex + 1).clamp(0, _queue.length - 1);
              startBackgroundPrebake(startIndex: nextStart);
            }
          } else {
            _fillReserve();
          }
          return;
        }
      }

      // Offline fallback to native OS TTS when Kokoro isn't installed yet
      _usingNativeEngine = true;
      if (!enablePlatformAudio) {
        _status = PlaybackStatus.playing;
        notifyListeners();
        return;
      }

      final ok = await _nativeEngine.speak(
        text: segment.spokenText,
        speed: _settings.playbackSpeed,
        volume: _settings.volume,
      );
      if (token != _playbackSessionToken || cancelToken.isCancelled) return;

      if (ok) {
        _status = PlaybackStatus.playing;
        _updateMediaSession();
      } else {
        _status = PlaybackStatus.error;
        _statusMessage = 'Kokoro voice engine is not installed yet and no native OS TTS voice is available. Install Kokoro (af_heart) in Settings → Voices.';
      }
      notifyListeners();
    } on CancelledException {
      return;
    } catch (e) {
      if (token != _playbackSessionToken) return;
      _status = PlaybackStatus.error;
      _statusMessage = 'Narration chunk failed safely: $e';
      _traceAudio('[RR Audio] ERROR exception idx=$_currentIndex: $e');
      notifyListeners();
    }
  }

  final _syntheses = <(int, String), Future<({File file, int durationMs})?>>{};
  Future<File?> _synthesizeOrGetCached({
    required int chunkIndex,
    required NarrationSegment segment,
    required VoiceProfile voice,
    required String modelDir,
    TtsJobPriority priority = TtsJobPriority.backgroundBake,
    bool forceResynthesize = false,
    CancellationToken? cancelToken,
  }) async {
    final pdfSha256 = _activePaperHashKey();
    final epoch = _cacheVoiceEpoch;
    final key = audioCache.computeKey(
      spokenText: segment.spokenText,
      voiceId: voice.id,
      speed: _settings.playbackSpeed,
      pauseAfterMs: segment.pauseAfterMs,
    );
    if (!forceResynthesize) {
      final existing = await audioCache.getCachedWav(key);
      if (existing != null && await audioCache.validPcm(existing)) {
        final bytes = await existing.readAsBytes();
        final ms = SpeechBuffer.wavDurationMs(bytes);
        if (ms > 0 && epoch == _cacheVoiceEpoch) {
          _reserve.recordDuration(chunkIndex, ms);
          _traceAudio(
            '[RR Audio] t3=cacheHit idx=$chunkIndex bytes=${bytes.length} durationMs=$ms',
          );
          return existing;
        }
      }
    }
    if (epoch != _cacheVoiceEpoch) return null;
    if (cancelToken?.isCancelled == true) return null;

    final elapsed = Stopwatch()..start();
    final sharedKey = (epoch, key);
    final prior = _syntheses[sharedKey];
    if (prior != null) {
      final done = await prior;
      if (done != null &&
          epoch == _cacheVoiceEpoch &&
          cancelToken?.isCancelled != true) {
        _reserve.recordDuration(chunkIndex, done.durationMs);
        return done.file;
      }
      if (cancelToken?.isCancelled == true || epoch != _cacheVoiceEpoch) {
        return null;
      }
    }
    final share = Completer<({File file, int durationMs})?>();
    _syntheses[sharedKey] = share.future;
    try {
      _traceAudio(
        '[RR Audio] t2=synthStart idx=$chunkIndex voice=${voice.id} chars=${segment.spokenText.length} priority=${priority.name}',
      );
      final result = await _neuralBackend.synthesize(
        profile: voice,
        modelDir: modelDir,
        text: segment.spokenText,
        speed: _settings.playbackSpeed,
        trailingSilenceMs: segment.pauseAfterMs,
        useExperimentalNnapi: _settings.androidExperimentalNnapi,
        priority: priority,
        cancelToken: cancelToken,
      );
      if (result == null ||
          epoch != _cacheVoiceEpoch ||
          chunkIndex >= _queue.length ||
          _queue[chunkIndex].spokenText != segment.spokenText ||
          cancelToken?.isCancelled == true ||
          _isDisposed ||
          _activePaper == null) {
        return null;
      }
      _traceAudio(
        '[RR Audio] t3=pcmReturned idx=$chunkIndex bytes=${result.wavBytes.length} sampleRate=${result.sampleRate} durationMs=${result.durationMs} inferMs=${elapsed.elapsedMilliseconds}',
      );

      _reserve.observe(
        chunkIndex,
        result.durationMs,
        elapsed.elapsedMilliseconds,
        silenceMs: segment.pauseAfterMs,
      );
      final saved = await audioCache.savePaperChunk(
        pdfSha256: pdfSha256,
        paperId: _activePaper!.id,
        voiceId: voice.id,
        speed: _settings.playbackSpeed,
        totalChunks: _queue.length,
        chunkId: chunkIndex,
        blockId: segment.blockId,
        blockIndex: segment.blockIndex,
        sectionTitle: segment.sectionTitle,
        phrasedText: segment.spokenText,
        displayText: segment.displayText,
        pageIndex: segment.pageNumber,
        bboxes: segment.effectiveHighlightRects,
        wavBytes: result.wavBytes,
        deferMetadata:
            priority == TtsJobPriority.instant &&
            !_settings.downloadFullAudioForOffline,
        cacheKey: key,
        durationMs: result.durationMs,
        isAiSummarized: segment.isAiSummarized,
        isFigureOrTable: segment.isFigureOrTableHighlight,
      );
      share.complete((file: saved, durationMs: result.durationMs));
      return saved;
    } finally {
      if (!share.isCompleted) share.complete(null);
      if (identical(_syntheses[sharedKey], share.future)) {
        _syntheses.remove(sharedKey);
      }
    }
  }

  Future<void> clearAudio() async {
    await stop();
    _cancelActiveWorkAndFlush(clearPrebake: true);
    await audioCache.clearAll();
    _notifySafe();
  }

  Future<void> pause() async {
    _cancelReserve();
    _pausedBeforeSound = isSynthesizing;
    _pauseDelayTimer?.cancel();
    _prefetchCancelToken?.cancel();
    if (_status != PlaybackStatus.playing &&
        _status != PlaybackStatus.synthesizing) {
      return;
    }
    if (_status == PlaybackStatus.synthesizing) {
      _cancelActiveWorkAndFlush();
    }
    if (enablePlatformAudio) {
      try {
        if (_usingNativeEngine) {
          await _nativeEngine.pause();
        } else {
          await _audioPlayer?.pause();
        }
      } catch (_) {}
    }
    _status = PlaybackStatus.paused;
    await _persistProgress();
    _updateMediaSession();
    notifyListeners();
  }

  Future<void> resume() async {
    if (_queue.isEmpty) return;
    if (_status == PlaybackStatus.paused) {
      if (!_pausedBeforeSound &&
          enablePlatformAudio &&
          !_usingNativeEngine &&
          _audioPlayer != null) {
        try {
          await _audioPlayer!.resume();
          _status = PlaybackStatus.playing;
          _fillReserve();
          _updateMediaSession();
          notifyListeners();
          return;
        } catch (_) {}
      }
      await playCurrentSegment();
      return;
    }
    if (_status == PlaybackStatus.idle ||
        _status == PlaybackStatus.completed ||
        _status == PlaybackStatus.error) {
      if (_status == PlaybackStatus.completed) {
        _currentIndex = 0;
      }
      await playCurrentSegment();
    }
  }

  Future<void> togglePlayPause() async {
    if (isPlaying || isSynthesizing) {
      await pause();
    } else {
      await resume();
    }
  }

  Future<void> stop({bool persist = true}) async {
    _cancelActiveWorkAndFlush();
    if (enablePlatformAudio) {
      try {
        await _nativeEngine.stop();
        await _audioPlayer?.stop();
      } catch (_) {}
    }
    _status = PlaybackStatus.idle;
    _segmentPosition = Duration.zero;
    if (persist) {
      await _persistProgress();
    }
    notifyListeners();
  }

  Future<void> nextParagraph() async {
    if (_queue.isEmpty) return;
    if (_currentIndex < _queue.length - 1) {
      _currentIndex++;
      await playCurrentSegment();
    }
  }

  Future<void> previousParagraph() async {
    if (_queue.isEmpty) return;
    if (_currentIndex > 0) {
      _currentIndex--;
      await playCurrentSegment();
    }
  }

  Future<void> nextSection() async {
    if (_queue.isEmpty) return;
    final currentSec = currentSegment?.sectionId;
    for (var i = _currentIndex + 1; i < _queue.length; i++) {
      if (_queue[i].sectionId != currentSec && _queue[i].sectionId != null) {
        _currentIndex = i;
        await playCurrentSegment();
        return;
      }
    }
  }

  Future<void> previousSection() async {
    if (_queue.isEmpty) return;
    final currentSec = currentSegment?.sectionId;
    var firstInCurrent = _currentIndex;
    while (firstInCurrent > 0 &&
        _queue[firstInCurrent - 1].sectionId == currentSec) {
      firstInCurrent--;
    }
    if (firstInCurrent < _currentIndex) {
      _currentIndex = firstInCurrent;
      await playCurrentSegment();
      return;
    }
    for (var i = firstInCurrent - 1; i >= 0; i--) {
      final sec = _queue[i].sectionId;
      if (sec != currentSec) {
        var secStart = i;
        while (secStart > 0 && _queue[secStart - 1].sectionId == sec) {
          secStart--;
        }
        _currentIndex = secStart;
        await playCurrentSegment();
        return;
      }
    }
  }

  Future<void> seekRelative(Duration delta) async {
    if (!_usingNativeEngine &&
        enablePlatformAudio &&
        _audioPlayer != null &&
        _segmentDuration > Duration.zero) {
      final targetMs = (_segmentPosition.inMilliseconds + delta.inMilliseconds)
          .clamp(0, _segmentDuration.inMilliseconds);
      await _audioPlayer!.seek(Duration(milliseconds: targetMs));
      _segmentPosition = Duration(milliseconds: targetMs);
      notifyListeners();
      return;
    }
    if (delta.isNegative) {
      await previousParagraph();
    } else {
      await nextParagraph();
    }
  }

  Future<void> setSpeed(double speed) async {
    final clamped = speed.clamp(0.5, 2.5);
    final wasActive = isPlaying || isSynthesizing;
    _cancelActiveWorkAndFlush(clearPrebake: true);
    _settings = _settings.copyWith(playbackSpeed: clamped);
    await _persistProgress();
    await _hydrateFromPersistentPaperCache();
    notifyListeners();
    if (wasActive) {
      await playCurrentSegment();
      if (load == _loadId && !_isDisposed) {
        unawaited(_hydrateFromPersistentPaperCache().catchError((Object _) {}));
      }
    } else if (_settings.downloadFullAudioForOffline &&
        _queue.isNotEmpty &&
        _prebakedIndices.length < _queue.length) {
      startBackgroundPrebake(startIndex: _currentIndex);
    }
  }

  Future<void> setVolume(double volume) async {
    final clamped = volume.clamp(0.0, 1.0);
    _settings = _settings.copyWith(volume: clamped);
    if (enablePlatformAudio) {
      await _audioPlayer?.setVolume(clamped);
    }
    notifyListeners();
  }

  Future<void> setVoice(String voiceId) async {
    final wasActive = isPlaying || isSynthesizing;
    _cancelActiveWorkAndFlush(clearPrebake: true);
    if (enablePlatformAudio) {
      try {
        await _nativeEngine.stop();
        await _audioPlayer?.stop();
      } catch (_) {}
    }

    _settings = _settings.copyWith(selectedVoiceId: voiceId);
    await _persistProgress();
    await _hydrateFromPersistentPaperCache();
    notifyListeners();

    if (wasActive) {
      await playCurrentSegment();
      if (load == _loadId && !_isDisposed) {
        unawaited(_hydrateFromPersistentPaperCache().catchError((Object _) {}));
      }
    } else if (_settings.downloadFullAudioForOffline &&
        _queue.isNotEmpty &&
        _prebakedIndices.length < _queue.length) {
      startBackgroundPrebake(startIndex: _currentIndex);
    }
  }

  Future<void> previewVoice(VoiceProfile profile) async {
    const sample =
        'Research Reader by Utsav. The model achieved ninety-four point five percent accuracy across one hundred twenty-eight participants.';
    if (profile.engineType == VoiceEngineType.systemNative) {
      await _nativeEngine.speak(
        text: sample,
        speed: _settings.playbackSpeed,
        volume: _settings.volume,
      );
      return;
    }
    final dir = await voiceModelManager.getInstalledModelDirectory(profile);
    if (dir == null) return;
    final res = await _neuralBackend.synthesize(
      profile: profile,
      modelDir: dir,
      text: sample,
      speed: _settings.playbackSpeed,
    );
    if (res != null && _audioPlayer != null) {
      await _audioPlayer!.play(BytesSource(res.wavBytes));
    }
  }

  void setSleepTimer(Duration? duration) {
    _sleepTimer?.cancel();
    if (duration == null) {
      _sleepTimerEndsAt = null;
      notifyListeners();
      return;
    }
    _sleepTimerEndsAt = DateTime.now().add(duration);
    _sleepTimer = Timer(duration, () async {
      _sleepTimerEndsAt = null;
      await pause();
    });
    notifyListeners();
  }

  @visibleForTesting
  void simulateSegmentCompletion() => _handleSegmentFinished();

  void _handleSegmentFinished() {
    if (_status != PlaybackStatus.playing) return;
    if (_currentIndex < _queue.length - 1) {
      final pauseMs = _usingNativeEngine
          ? currentSegment?.pauseAfterMs ?? 240
          : 0;
      _pauseDelayTimer?.cancel();
      _pauseDelayTimer = Timer(Duration(milliseconds: pauseMs), () {
        if (_status == PlaybackStatus.playing &&
            _currentIndex < _queue.length - 1) {
          _currentIndex++;
          playCurrentSegment(
            keepReserve: _useConcurrentReserve,
            advancing: true,
          );
        }
      });
    } else {
      if (_streaming) {
        _atFrontier = true;
        _statusMessage = 'Preparing next page…';
        _notifySafe();
        return;
      }
      _status = PlaybackStatus.completed;
      _persistProgress(completed: true);
      _updateMediaSession();
      notifyListeners();
    }
  }

  int _findClosestSegmentForBlock(int blockIndex) {
    if (_queue.isEmpty) return 0;
    for (var i = 0; i < _queue.length; i++) {
      if (_queue[i].blockIndex >= blockIndex) {
        return i;
      }
    }
    return _queue.length - 1;
  }

  Future<void> _persistProgress({bool completed = false}) async {
    final paper = _activePaper;
    final seg = currentSegment;
    if (paper == null || seg == null) return;
    final fraction = completed ? 1.0 : overallProgress;
    await repository.saveReadingProgress(
      ReadingProgress(
        paperId: paper.id,
        currentPage: seg.pageNumber,
        currentSectionId: seg.sectionId,
        currentBlockIndex: seg.blockIndex,
        playbackOffsetMs: _segmentPosition.inMilliseconds,
        voiceId: _settings.selectedVoiceId,
        playbackSpeed: _settings.playbackSpeed,
        progressFraction: fraction,
        updatedAt: DateTime.now(),
      ),
    );
  }

  void _updateMediaSession() {
    final paper = _activePaper;
    final seg = currentSegment;
    if (_mediaHandler == null || paper == null || seg == null) return;
    _mediaHandler!.updateNowPlaying(
      id: paper.id,
      title: paper.title,
      subtitle: seg.sectionTitle ?? paper.authorsDisplay,
      playing: isPlaying,
      position: _segmentPosition,
      duration: _segmentDuration,
    );
  }

  @override
  void dispose() {
    _isDisposed = true;
    _cancelActiveWorkAndFlush();
    _sleepTimer?.cancel();
    _playerCompleteSub?.cancel();
    _playerPosSub?.cancel();
    _playerDurSub?.cancel();
    _playerLogSub?.cancel();
    _audioPlayer?.dispose();
    _nativeEngine.dispose();
    super.dispose();
  }
}
