import 'dart:async';
import 'dart:collection';
import 'dart:io';

import 'package:audio_service/audio_service.dart';
import 'package:audio_session/audio_session.dart';
import 'package:audioplayers/audioplayers.dart';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../ai_engine/android_litert_lm_service.dart';
import '../ai_engine/android_mlkit_genai_service.dart';
import '../ai_engine/local_gguf_llm_service.dart';
import '../ai_engine/local_rag_qa.dart';
import '../ai_engine/ollama_service.dart';
import '../ai_engine/smart_narration_provider.dart';
import '../core/models/annotation_model.dart';
import '../core/models/app_settings.dart';
import '../core/models/paper.dart';
import '../core/models/parsed_document.dart';
import '../core/models/reading_rules.dart';
import '../core/utils/cancellation_token.dart';
import '../document_parser/layout_models.dart';
import '../document_parser/scientific_document_parser.dart';
import '../reading_engine/listening_modes.dart';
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
  aiReady,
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
    PlaybackStatus.aiReady => 'AI Ready',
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

/// Non-blocking audiobook narration controller backed by:
/// - Persistent singleton [TtsWorkerIsolate] for Kokoro-ONNX / Piper synthesis
///   (loaded once, cached in memory; switching Kokoro voices never reloads)
/// - Cooperative [CancellationToken] flushing on Stop / Skip / Jump / Voice Switch
/// - Two-stage preprocessing: Stage A deterministic + optional Stage B Ollama AI
/// - Local WAV caching, upcoming sentence prefetch, and SQLite progress restore
class NarrationController extends ChangeNotifier {
  NarrationController({
    required this.repository,
    required this.audioCache,
    required this.voiceModelManager,
    this.pipeline = const NarrationPipeline(),
    NeuralTtsBackend? neuralBackend,
    NativeOfflineTtsEngine? nativeEngine,
    OllamaAiService? ollamaService,
    AndroidMlKitGenAiService? mlKitGenAiService,
    AndroidLiteRtLmService? liteRtLmService,
    LocalGgufLlmService? localGgufService,
    SmartNarrationProvider? smartNarrationProviderOverride,
    this.enablePlatformAudio = true,
  }) : _neuralBackend = neuralBackend ?? TtsWorkerIsolate.instance,
       _nativeEngine = nativeEngine ?? NativeOfflineTtsEngine(),
       _ollamaService = ollamaService ?? OllamaAiService(),
       _mlKitGenAiService = mlKitGenAiService ?? AndroidMlKitGenAiService(),
       _liteRtLmService = liteRtLmService ?? AndroidLiteRtLmService(),
       _localGgufService = localGgufService ?? LocalGgufLlmService(),
       _smartNarrationProvider = smartNarrationProviderOverride {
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
  final OllamaAiService _ollamaService;
  final AndroidMlKitGenAiService _mlKitGenAiService;
  final AndroidLiteRtLmService _liteRtLmService;
  final LocalGgufLlmService _localGgufService;
  final SmartNarrationProvider? _smartNarrationProvider;
  final bool enablePlatformAudio;

  /// Ring buffer holding ONLY the 3-chunk lookahead window `[N+1, N+2, N+3]`
  /// for gapless sentence-to-sentence playback with low CPU, RAM, and battery.
  static const int lookaheadWindowSize = 3;
  static const int prefetchWindowSize = lookaheadWindowSize;
  final Map<int, File> _prefetchRingBuffer = <int, File>{};

  /// Tracks chunk indices lazily cached on disk in
  /// `appCacheDir/papers/<pdf_sha256>/<voice_id>/` (re-reading serves directly
  /// from cache with zero re-synthesis).
  final Set<int> _prebakedIndices = <int>{};
  final Map<int, File> _bakedChunkWavs = <int, File>{};
  int _cacheVoiceEpoch = 0;
  CancellationToken? _prebakeCancelToken;
  CancellationToken? _aiLaneCancelToken;
  bool _isPrebaking = false;
  bool _isFillingLookahead = false;
  bool _isDisposed = false;
  EngineWarmupState _engineWarmupState = EngineWarmupState.idle;
  int _peakParallelBakeWorkers = 0;

  final LocalBm25Index _bm25Index = LocalBm25Index();
  final GroundedQaService _qaService = GroundedQaService();
  final List<QaAnswer> _qaHistory = [];
  bool _qaBusy = false;
  CancellationToken? _qaCancelToken;

  List<QaAnswer> get qaHistory => List.unmodifiable(_qaHistory);
  bool get qaBusy => _qaBusy;
  int get indexedRagChunkCount => _bm25Index.chunkCount;
  ListeningMode get listeningMode => _settings.listeningMode;

  bool _panelQaMode = false;
  bool get panelQaMode => _panelQaMode;
  void setPanelQaMode(bool enabled) {
    if (_panelQaMode == enabled) return;
    _panelQaMode = enabled;
    notifyListeners();
  }

  // Full WAV Export state
  bool _isExportingWav = false;
  double _exportProgress = 0.0;
  String _exportStatus = '';
  CancellationToken? _exportCancelToken;
  bool get isExportingWav => _isExportingWav;
  double get exportProgress => _exportProgress;
  String get exportStatus => _exportStatus;
  void cancelWavExport() => _exportCancelToken?.cancel();

  /// Synthesizes (or reuses cached) PCM WAV segments for the active mode
  /// (`Full`, `Summary`, or `Podcast`) and stitches them into a single valid
  /// 16-bit mono PCM `.wav` file with progress reporting & cancellation.
  Future<Uint8List?> exportActiveModeWav({
    void Function(int done, int total, String status)? onProgress,
  }) async {
    if (_queue.isEmpty || _isExportingWav) return null;
    final token = CancellationToken();
    _exportCancelToken = token;
    _isExportingWav = true;
    _exportProgress = 0.0;
    final modeLabel = _settings.listeningMode.label;
    _exportStatus = 'Preparing $modeLabel WAV (0/${_queue.length})...';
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
                  seg.blockType == DocumentBlockType.abstractHeading ||
                  seg.modeRole == 'summary_heading' ||
                  seg.modeRole == 'podcast_heading',
            ),
          );
        }
        _exportProgress = (i + 1) / total;
        final pct = (_exportProgress * 100).round();
        _exportStatus = 'Generating $modeLabel WAV: ${i + 1}/$total ($pct%)';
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

  List<NarrationSegment> _buildQueueForActiveMode({
    required ParsedDocument document,
    required NarrationSettings settings,
    ReadingMode mode = ReadingMode.fullPaper,
    Set<String> selectedSectionIds = const {},
    int? startFromBlockIndex,
  }) {
    if (mode == ReadingMode.fullPaper || mode == ReadingMode.continueReading) {
      if (settings.listeningMode == ListeningMode.summary) {
        return SummaryModeBuilder(pipeline: pipeline)
            .build(document: document, settings: settings);
      }
      if (settings.listeningMode == ListeningMode.podcast) {
        return PodcastModeBuilder(pipeline: pipeline)
            .build(document: document, settings: settings);
      }
    }
    return pipeline.buildQueue(
      document: document,
      settings: settings,
      mode: mode == ReadingMode.continueReading ? ReadingMode.fullPaper : mode,
      selectedSectionIds: selectedSectionIds,
      startFromBlockIndex: startFromBlockIndex,
    );
  }

  Future<void> setListeningMode(ListeningMode mode) async {
    if (_settings.listeningMode == mode) return;
    final next = _settings.copyWith(listeningMode: mode);
    updateSettings(next);
    if (_activeDocument != null && _queue.isNotEmpty) {
      _currentIndex = 0;
      notifyListeners();
      unawaited(_refineModeSegmentsAhead());
    }
  }

  Future<void> _refineModeSegmentsAhead() async {
    if (_settings.listeningMode == ListeningMode.full || _queue.isEmpty) return;
    final epoch = _cacheVoiceEpoch;
    final token = CancellationToken();
    for (var i = 0; i < _queue.length; i++) {
      if (epoch != _cacheVoiceEpoch || _isDisposed || token.isCancelled) return;
      final seg = _queue[i];
      if (seg.isAiSummarized) continue;
      final isModeTask =
          seg.modeRole == 'summary_intro' ||
          seg.modeRole == 'summary_results' ||
          seg.modeRole == 'summary_discussion' ||
          seg.modeRole == 'podcast_paragraph';
      if (!isModeTask) continue;
      try {
        final enriched = await pipeline.enrichSegmentWithProvider(
          segment: seg,
          settings: _settings,
          provider: _activeSmartNarrationProvider,
          cancelToken: token,
        );
        if (epoch != _cacheVoiceEpoch || _isDisposed) return;
        if (enriched.isAiSummarized && i < _queue.length) {
          _queue = List<NarrationSegment>.from(_queue)..[i] = enriched;
          _bakedChunkWavs.remove(i);
          _prefetchRingBuffer.remove(i);
          _prebakedIndices.remove(i);
          _reserve.durations.remove(i);
          notifyListeners();
        }
      } catch (_) {}
    }
  }

  Future<QaAnswer> askQuestion(
    String question, {
    bool speakReply = true,
  }) async {
    _qaCancelToken?.cancel();
    final cancel = CancellationToken();
    _qaCancelToken = cancel;
    _qaBusy = true;
    notifyListeners();

    try {
      final diag = _aiDiagnostic;
      final answer = await _qaService.ask(
        question: question,
        index: _bm25Index,
        providerName: diag.isAiActive
            ? diag.activeEngineName
            : 'Local Extractive Retriever',
        strictFactCheck: _settings.readingRules.strictFactCheckNumbers,
        cancelToken: cancel,
        generate: ({required prompt, required temperature, cancelToken}) {
          return _activeSmartNarrationProvider.generateGrounded(
            prompt: prompt,
            temperature: temperature,
            cancelToken: cancelToken,
          );
        },
        onSentence: speakReply && enablePlatformAudio
            ? (sentence) {
                if (cancel.isCancelled || _isDisposed) return;
                unawaited(_speakQaSentence(sentence, cancel));
              }
            : null,
      );
      _qaHistory.insert(0, answer);
      return answer;
    } finally {
      _qaBusy = false;
      _notifySafe();
    }
  }

  Future<void> _speakQaSentence(
    String sentence,
    CancellationToken token,
  ) async {
    if (token.isCancelled || sentence.trim().isEmpty) return;
    try {
      final voice = VoiceCatalog.findById('kokoro-af-heart');
      final modelDir = await voiceModelManager.getInstalledModelDirectory(
        voice,
      );
      if (modelDir != null && _neuralBackend.isNativeSupported) {
        final res = await _neuralBackend.synthesize(
          profile: voice,
          modelDir: modelDir,
          text: sentence,
          speed: _settings.playbackSpeed,
          trailingSilenceMs: 220,
          priority: TtsJobPriority.instant,
          cancelToken: token,
        );
        if (res != null && !token.isCancelled && _audioPlayer != null) {
          final temp = File(
            '${Directory.systemTemp.path}/rr_qa_${DateTime.now().microsecondsSinceEpoch}.wav',
          );
          await temp.writeAsBytes(res.wavBytes, flush: true);
          await _audioPlayer!.play(DeviceFileSource(temp.path));
          return;
        }
      }
      await _nativeEngine.speak(
        text: sentence,
        speed: _settings.playbackSpeed,
        volume: _settings.volume,
      );
    } catch (_) {}
  }

  void jumpToCitation(CitationRef citation) {
    if (_queue.isEmpty) return;
    final idx = _queue.indexWhere((s) => s.pageNumber == citation.pageIndex);
    if (idx >= 0) {
      _currentIndex = idx;
      _locateRequest++;
      notifyListeners();
    }
  }

  void clearQaHistory() {
    _qaCancelToken?.cancel();
    _qaHistory.clear();
    notifyListeners();
  }

  void _notifySafe() {
    if (!_isDisposed) notifyListeners();
  }

  AiEngineDiagnostic _aiDiagnostic = const AiEngineDiagnostic(
    activeEngineName: 'Deterministic Sanitizer',
    isAiActive: false,
    statusLabel: 'Deterministic Sanitizer',
    details: 'Always-on academic sanitizer active.',
  );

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
  // Remain idle until the app has supplied its persisted preferences.
  NarrationSettings _settings = const NarrationSettings(
    smartPreparation: false,
  );
  SpeechBuffer _reserve = SpeechBuffer();
  CancellationToken? _fill;
  Completer<void>? _opening;
  Timer? _deadline;
  Stopwatch? _openingClock;
  bool _waiting = false;
  bool _pausedBeforeSound = false;
  int? _inFlightIndex;
  Future<File?>? _inFlight;
  bool get _smart =>
      _settings.smartPreparation && !_settings.downloadFullAudioForOffline;
  bool get waitingForReserve => _waiting;
  bool get preparingOpening => _opening != null;
  int get _activeRemainingMs {
    if (!isPlaying && !isPaused) return 0;
    final rem = (_segmentDuration - _segmentPosition).inMilliseconds;
    return rem > 0 ? rem : 0;
  }

  bool _isChunkReady(int i) =>
      _bakedChunkWavs.containsKey(i) || _prefetchRingBuffer.containsKey(i);

  int get bufferedMs => _reserve.contiguousMs(
    _currentIndex + (isPlaying ? 1 : 0),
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
        _bakedChunkWavs.containsKey(i) &&
        (_reserve.durations[i] ?? 0) > 0) {
      i++;
    }
    return i == firstAhead
        ? playedFraction
        : (i / _queue.length).clamp(playedFraction, 1.0);
  }

  double? get synthesisRatio => _reserve.realTimeFactor;
  int get bufferMisses => _reserve.misses;

  void _releaseOpening() {
    _deadline?.cancel();
    _opening?.complete();
    _opening = null;
    _notifySafe();
  }

  void _cancelReserve() {
    _fill?.cancel();
    _fill = null;
    _inFlight = null;
    _inFlightIndex = null;
    _waiting = false;
    _deadline?.cancel();
    _opening?.complete();
    _opening = null;
  }

  void _prepareOpening() {
    if (!_smart ||
        _queue.isEmpty ||
        _isDisposed ||
        isPlaying ||
        isPaused ||
        isSynthesizing ||
        _opening != null ||
        !_neuralBackend.isNativeSupported ||
        VoiceCatalog.findById(_settings.selectedVoiceId).engineType ==
            VoiceEngineType.systemNative ||
        bufferedMs >= SpeechBuffer.openingMs) {
      return;
    }
    _opening = Completer<void>();
    _openingClock ??= Stopwatch()..start();
    final remaining = SpeechBuffer.deadline - _openingClock!.elapsed;
    if (remaining <= Duration.zero) {
      _releaseOpening();
      return;
    }
    _deadline = Timer(remaining, _releaseOpening);
    _notifySafe();
    _fillReserve();
  }

  Future<void> _requestPlay() async {
    final gate = _opening;
    final session = _playbackSessionToken;
    if (gate != null) {
      if (_waiting) return;
      _waiting = true;
      _notifySafe();
      await gate.future;
      if (!_waiting || session != _playbackSessionToken || _isDisposed) return;
      _waiting = false;
    }
    await playCurrentSegment(keepReserve: _smart);
  }

  void playNow() {
    if (_waiting) _releaseOpening();
  }

  // Only spend model time on unsynthesized, distant speech. Reject changes
  // to numbers and fall back to the deterministic text on a missed deadline.
  Future<NarrationSegment> _refineAhead(
    NarrationSegment original,
    CancellationToken token,
  ) async {
    if (!_settings.enableAiSmartReading ||
        bufferedMs < SpeechBuffer.openingMs ||
        (_reserve.realTimeFactor ?? 1) >= .85 ||
        _currentIndex == _inFlightIndex) {
      return original;
    }
    final ai = CancellationToken();
    token.addListener(ai.cancel);
    try {
      final result = await pipeline
          .enrichSegmentWithProvider(
            segment: original,
            settings: _settings,
            provider: _activeSmartNarrationProvider,
            cancelToken: ai,
          )
          .timeout(const Duration(milliseconds: 1200));
      final numbers = RegExp(r'[-+]?\d+(?:[.,]\d+)*%?');
      String values(String s) =>
          numbers.allMatches(s).map((m) => m[0]).join('|');
      if (!result.isAiSummarized ||
          values(original.displayText) != values(result.displayText)) {
        return original;
      }
      return result.copyWith(displayText: original.displayText);
    } catch (_) {
      return original;
    } finally {
      ai.cancel();
    }
  }

  void _fillReserve() {
    if (!_smart ||
        _fill != null ||
        _isDisposed ||
        _queue.isEmpty ||
        !_neuralBackend.isNativeSupported) {
      return;
    }
    final token = CancellationToken();
    _fill = token;
    final voice = VoiceCatalog.findById(_settings.selectedVoiceId);
    unawaited(() async {
      try {
        final dir = await voiceModelManager.getInstalledModelDirectory(voice);
        if (dir == null || token.isCancelled) return;
        while (!token.isCancelled && !_isDisposed) {
          final opening = _opening != null;
          if (!opening && !isPlaying) break;
          final first = _currentIndex + (opening ? 0 : 1);
          final shouldKeepFilling = opening
              ? _reserve.contiguousMs(first, _queue.length, _isChunkReady) <
                        SpeechBuffer.openingMs ||
                    _reserve.contiguousChunkCount(
                          first,
                          _queue.length,
                          _isChunkReady,
                        ) <
                        2
              : _reserve.needsMoreAhead(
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
          final original = _queue[index];
          final segment = opening
              ? original
              : await _refineAhead(original, token);
          if (token.isCancelled || index >= _queue.length) break;
          if (!opening && index <= _currentIndex) continue;
          if (_queue[index].spokenText != original.spokenText) continue;
          final segVoice = VoiceCatalog.findById(
            segment.voiceIdOverride ?? _settings.selectedVoiceId,
          );
          final pending = _synthesizeOrGetCached(
            chunkIndex: index,
            segment: segment,
            voice: segVoice,
            modelDir: dir,
            priority: index == _currentIndex
                ? TtsJobPriority.instant
                : TtsJobPriority.backgroundBake,
            cancelToken: token,
          );
          _inFlightIndex = index;
          _inFlight = pending;
          final file = await pending;
          if (token.isCancelled || file == null || index >= _queue.length) {
            break;
          }
          _inFlight = null;
          _inFlightIndex = null;
          if (_queue[index].spokenText != original.spokenText) continue;
          if (segment != original) _queue[index] = segment;
          _bakedChunkWavs[index] = file;
          _prebakedIndices.add(index);
          if ((_reserve.durations[index] ?? 0) <= 0) {
            final bytes = await file.readAsBytes();
            _reserve.recordDuration(index, SpeechBuffer.wavDurationMs(bytes));
          }
          _notifySafe();
        }
      } catch (_) {
        // A speculative failure must not prevent foreground TTS or OS fallback.
      } finally {
        if (_fill == token) {
          _fill = null;
          _inFlight = null;
          _inFlightIndex = null;
          if (_opening != null) _releaseOpening();
          _notifySafe();
        }
      }
    }());
  }

  Duration _segmentPosition = Duration.zero;
  Duration _segmentDuration = Duration.zero;
  DateTime? _sleepTimerEndsAt;
  String? _statusMessage;
  bool _usingNativeEngine = true;
  bool _isAiReady = false;
  String _activeAiProviderName = 'Deterministic Sanitizer';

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
  bool get isAiReady => _isAiReady;
  String get activeAiProviderName => _activeAiProviderName;
  AiEngineDiagnostic get aiDiagnostic => _aiDiagnostic;

  String get compactAiChipLabel {
    if (!_isAiReady) return 'Mode: Extractive';
    final name = _activeAiProviderName.toLowerCase();
    if (name.contains('qwen2.5-1.5b') || name.contains('qwen2.5')) {
      return 'AI: Qwen2.5-1.5B';
    }
    if (name.contains('llama-3.2') || name.contains('llama3.2')) {
      return 'AI: Llama-3.2-1B';
    }
    if (name.contains('gemma')) return 'AI: Gemma 3 1B';
    if (name.contains('gemini nano') || name.contains('aicore')) {
      return 'AI: Gemini Nano';
    }
    if (name.contains('ollama')) return 'AI: Ollama';
    return 'AI: Ready';
  }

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
      _queue.isNotEmpty && _prebakedIndices.length >= _queue.length;
  EngineWarmupState get engineWarmupState => _engineWarmupState;
  bool get isEngineReady => _engineWarmupState == EngineWarmupState.ready;
  int get peakParallelBakeWorkers => _peakParallelBakeWorkers;
  String get engineWarmupLabel => switch (_engineWarmupState) {
    EngineWarmupState.warming => 'Warming Engine...',
    EngineWarmupState.ready => 'Engine Ready (Offline)',
    EngineWarmupState.idle => 'Warming Engine...',
  };

  /// Counts how many upcoming chunks in `[N+1 .. N+3]` are ready in the
  /// in-memory lookahead buffer (or already lazily cached on disk).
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
    if (_smart &&
        (preparingOpening ||
            _waiting ||
            isPlaying ||
            isPaused ||
            bufferedMs > 0)) {
      final seconds = bufferedMs ~/ 1000;
      if (_waiting) return 'Preparing · $seconds s ready · Play now';
      if (preparingOpening) return 'Preparing · $seconds s ready';
      return '$seconds s ${isPlaying ? "ahead" : "ready"}';
    }
    final done = _prebakedIndices.length;
    final total = _queue.length;
    if (done >= total) return '100% Cached · Ready Offline';
    if (_isPrebaking) {
      final pct = (prebakeProgress * 100).round().clamp(0, 99);
      return 'Downloading offline audio: $done/$total chunks ($pct%)';
    }
    if (isPlaying || _isFillingLookahead) {
      final maxAhead = (_queue.length - 1 - _currentIndex).clamp(
        0,
        lookaheadWindowSize,
      );
      if (maxAhead > 0) {
        return 'JIT Buffer · $lookaheadBufferedCount/$maxAhead ahead';
      }
    }
    if (done > 0) {
      return '$done/$total chunks cached';
    }
    return null;
  }

  SmartNarrationProvider get _activeSmartNarrationProvider =>
      _smartNarrationProvider ??
      CascadingSmartNarrationProvider.forPlatform(
        settings: _localGgufService.isLoaded
            ? _settings.copyWith(enableAiSmartReading: true)
            : _settings,
        ollamaService: _ollamaService,
        mlKitService: _mlKitGenAiService,
        liteRtService: _liteRtLmService,
        ggufService: _localGgufService,
      );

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

  /// Pre-warms EVERYTHING at app launch (zero import lag):
  /// 1. Initializes PDF layout parser + academic sanitizer regex tables in memory.
  /// 2. Pre-loads singleton Kokoro-ONNX (`af_heart`) + `voices.bin` and runs a
  ///    silent 1-word warmup synthesis so ORT/XNNPACK kernels compile before any
  ///    PDF is imported.
  /// Updates the top-bar status pill: `Warming Engine...` -> `Engine Ready (Offline)`.
  Future<void> prewarmAllAtLaunch() async {
    _engineWarmupState = EngineWarmupState.warming;
    _notifySafe();
    try {
      // Warm up academic parser & sanitizer regexes into memory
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

      // Warm up Kokoro-ONNX singleton + silent 1-word kernel warmup
      await prewarmActiveVoice();
    } catch (_) {
      // Never block app launch on warmup failure
    } finally {
      _engineWarmupState = EngineWarmupState.ready;
      _notifySafe();
    }
  }

  /// Pre-loads the singleton Kokoro/Piper model once in the background worker
  /// isolate (with silent 1-word kernel warmup) so first playback starts
  /// immediately with zero UI freeze.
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

  /// Warms up the platform-specific on-device AI engine in the background at
  /// app launch and produces an explicit [AiEngineDiagnostic]:
  /// - Android Flagship (Pixel 10 Pro): Google ML Kit GenAI (AICore / Gemini Nano)
  /// - Android Non-AICore (Galaxy Tab S10 FE): Google AI Edge LiteRT-LM (Gemma 3 1B)
  /// - Desktop: Ollama (`qwen3:8b` / `qwen3:4b`) at `localhost:11434`
  Future<AiEngineDiagnostic> warmupPlatformAi() async {
    try {
      // Auto-load any downloaded offline GGUF model asynchronously at launch
      // so Summary, Podcast, and Q&A immediately use it without extra toggles.
      final ggufStatus = await _localGgufService.getStatus();
      if (ggufStatus.installed && !ggufStatus.initialized) {
        await _localGgufService.initialize();
      }
      if (!kIsWeb && Platform.isAndroid) {
        final aiCore = await _mlKitGenAiService.checkStatus();
        if (aiCore.isReady) {
          await _mlKitGenAiService.warmup();
        } else {
          final liteRt = await _liteRtLmService.getStatus();
          if (liteRt.installed && !liteRt.initialized) {
            await _liteRtLmService.initialize();
          }
        }
      }
      final provider = _activeSmartNarrationProvider;
      if (provider is CascadingSmartNarrationProvider) {
        final diag = await provider.diagnose();
        _aiDiagnostic = diag;
        _isAiReady = diag.isAiActive;
        _activeAiProviderName = diag.activeEngineName;
      } else {
        final ready = await provider.isReady();
        _isAiReady = ready;
        _activeAiProviderName = ready
            ? provider.providerName
            : 'Deterministic Sanitizer';
        _aiDiagnostic = AiEngineDiagnostic(
          activeEngineName: _activeAiProviderName,
          isAiActive: ready,
          statusLabel: ready
              ? 'AI Ready · $_activeAiProviderName'
              : 'Deterministic Sanitizer',
          details: ready
              ? 'Active Smart Narration backend: $_activeAiProviderName'
              : 'Using always-on Deterministic Sanitizer.',
        );
      }
      if (_isAiReady && _status == PlaybackStatus.idle) {
        _status = PlaybackStatus.aiReady;
      }
      notifyListeners();
      return _aiDiagnostic;
    } catch (e) {
      _isAiReady = false;
      _activeAiProviderName = 'Deterministic Sanitizer';
      _aiDiagnostic = AiEngineDiagnostic(
        activeEngineName: 'Deterministic Sanitizer',
        isAiActive: false,
        statusLabel: 'Fallback · Deterministic Sanitizer',
        details: 'AI probe error ($e). Using Deterministic Sanitizer.',
      );
      notifyListeners();
      return _aiDiagnostic;
    }
  }

  void _cancelActiveWorkAndFlush({
    bool clearPrebake = false,
    bool cancelPrebake = true,
  }) {
    _cancelReserve();
    _openingClock = null;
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
      _aiLaneCancelToken?.cancel();
      _aiLaneCancelToken = null;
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

  /// Hydrates `_prebakedIndices`, `_bakedChunkWavs`, and any AI-rewritten text
  /// from `appCacheDir/papers/<pdf_sha256>/<voice_id>/manifest.json` so
  /// reopening a previously baked paper starts instantaneously with zero
  /// re-synthesis.
  Future<void> _hydrateFromPersistentPaperCache() async {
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

    final updatedQueue = List<NarrationSegment>.from(_queue);
    var queueChanged = false;
    for (final entry in manifest.chunks.entries) {
      final idx = entry.key;
      final cached = entry.value;
      if (idx < 0 || idx >= updatedQueue.length) continue;
      final segment = updatedQueue[idx];
      if ((cached.isAiSummarized && !_settings.enableAiSmartReading) ||
          cached.displayText != segment.displayText ||
          (!cached.isAiSummarized &&
              cached.phrasedText != segment.spokenText)) {
        continue;
      }
      final wavFile = File(cached.audioPath);
      if (!await wavFile.exists() || await wavFile.length() <= 44) continue;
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
      if (cached.isAiSummarized &&
          cached.phrasedText.trim().isNotEmpty &&
          updatedQueue[idx].spokenText != cached.phrasedText) {
        updatedQueue[idx] = updatedQueue[idx].copyWith(
          spokenText: cached.phrasedText,
          isAiSummarized: true,
        );
        queueChanged = true;
      }
    }
    if (queueChanged && _cacheVoiceEpoch == expectedEpoch) {
      _queue = updatedQueue;
    }
    _notifySafe();
  }

  /// Quiet single-worker 3-chunk JIT lookahead buffer (`[N+1, N+2, N+3]`):
  /// - Runs strictly while playback is active (or immediately after pressing Listen).
  /// - Pre-synthesizes ONLY the next 3 upcoming sentences into `_prefetchRingBuffer`
  ///   and lazily caches each to disk in the background (`appCacheDir/papers/<sha>/<voice>/`).
  /// - STOPS immediately once the 3-chunk lookahead buffer is full so CPU, RAM,
  ///   and battery stay low!
  void _scheduleLookaheadBuffer({
    required VoiceProfile voice,
    required String modelDir,
    required int sessionToken,
    required int expectedEpoch,
  }) {
    _prefetchCancelToken?.cancel();
    final token = CancellationToken();
    _prefetchCancelToken = token;

    final minKeep = _currentIndex + 1;
    final maxKeep = _currentIndex + lookaheadWindowSize;
    _prefetchRingBuffer.removeWhere((idx, _) => idx < minKeep || idx > maxKeep);

    final start = _currentIndex + 1;
    final end = (_currentIndex + lookaheadWindowSize).clamp(
      0,
      _queue.length - 1,
    );
    if (start > end || _queue.isEmpty) {
      _isFillingLookahead = false;
      _notifySafe();
      return;
    }

    final paperId = _activePaper?.id;
    _isFillingLookahead = true;
    _notifySafe();

    unawaited(() async {
      try {
        for (var i = start; i <= end; i++) {
          if (token.isCancelled ||
              _isDisposed ||
              sessionToken != _playbackSessionToken ||
              _cacheVoiceEpoch != expectedEpoch ||
              _activePaper?.id != paperId ||
              i >= _queue.length) {
            break;
          }
          if (_prefetchRingBuffer.containsKey(i)) continue;
          final alreadyBaked = _bakedChunkWavs[i];
          if (alreadyBaked != null && await alreadyBaked.exists()) {
            _prefetchRingBuffer[i] = alreadyBaked;
            _notifySafe();
            continue;
          }
          try {
            final wav = await _synthesizeOrGetCached(
              chunkIndex: i,
              segment: _queue[i],
              voice: voice,
              modelDir: modelDir,
              priority: TtsJobPriority.backgroundBake,
              cancelToken: token,
            );
            if (wav != null &&
                !token.isCancelled &&
                !_isDisposed &&
                sessionToken == _playbackSessionToken &&
                _cacheVoiceEpoch == expectedEpoch &&
                _activePaper?.id == paperId) {
              _prefetchRingBuffer[i] = wav;
              _bakedChunkWavs[i] = wav;
              _prebakedIndices.add(i);
              _notifySafe();
            }
          } catch (_) {
            // Skip single lookahead error safely without halting playback
          }
        }
      } finally {
        if (_prefetchCancelToken == token) {
          _isFillingLookahead = false;
          _notifySafe();
        }
      }
    }());
  }

  /// Explicit opt-in "Download Full Audio for Offline" action (e.g. before a
  /// flight). OFF by default — normal import uses JIT + 3-chunk lookahead.
  void downloadFullPaperForOffline({int startIndex = 0}) {
    startBackgroundPrebake(startIndex: startIndex);
  }

  /// High-speed FULL-PAPER Parallel Synthesis Pool (Priority 0 -> Priority 1),
  /// invoked ONLY when opt-in `downloadFullAudioForOffline` is enabled or
  /// explicitly requested by the user:
  ///
  /// - **Priority 0 (Instant Play):** Synthesizes `startIndex` (Chunk 0 + Chunk 1
  ///   on import, or user-tapped chunk on jump) FIRST straight from the fast
  ///   deterministic sanitizer into Kokoro — ZERO LLM delay!
  /// - **Priority 1 (Bounded Parallel Pool, 0% -> 100%):** Launches `2..4`
  ///   concurrent chunk workers on Desktop (and `1..2` on Mobile) to synthesize
  ///   ALL remaining chunks of the entire paper into persistent local cache
  ///   (`appCacheDir/papers/<pdf_sha256>/<voice_id>/manifest.json` + WAVs).
  /// - **Decoupled AI Lane:** If Narration AI is enabled, runs asynchronously in
  ///   a separate non-blocking enhancement lane so Kokoro caching is NEVER
  ///   stalled behind an LLM.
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

    if (_settings.enableAiSmartReading) {
      _startAsyncAiEnhancementLane(
        paperId: paperId,
        voice: voice,
        expectedEpoch: expectedEpoch,
      );
    }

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

        // Hydrate any already-baked chunks on disk first (instant reopen)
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

        // 1. Priority 0 (Instant Play): synthesize startIndex and startIndex+1
        //    first straight from deterministic sanitizer -> Kokoro (zero LLM wait)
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

        // 2. Priority 1 (Bounded Parallel Worker Pool): bake ALL remaining
        //    chunks through 100% of the paper concurrently!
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

  /// Decoupled asynchronous Smart Narration AI enhancement lane.
  /// Runs completely off the Kokoro fast path so Chunk 0 playback and 0%->100%
  /// Kokoro caching are NEVER stalled behind an LLM.
  void _startAsyncAiEnhancementLane({
    required String paperId,
    required VoiceProfile voice,
    required int expectedEpoch,
  }) {
    _aiLaneCancelToken?.cancel();
    final aiToken = CancellationToken();
    _aiLaneCancelToken = aiToken;

    unawaited(() async {
      final modelDir = await voiceModelManager.getInstalledModelDirectory(
        voice,
      );
      if (modelDir == null ||
          aiToken.isCancelled ||
          _isDisposed ||
          _cacheVoiceEpoch != expectedEpoch ||
          _activePaper?.id != paperId) {
        return;
      }

      // Prioritize figure/table captions first, then body paragraphs (never Chunk 0)
      final total = _queue.length;
      final order = <int>[
        for (var i = 1; i < total; i++)
          if (_queue[i].isFigureOrTableHighlight) i,
        for (var i = 1; i < total; i++)
          if (!_queue[i].isFigureOrTableHighlight) i,
      ];

      for (final i in order) {
        if (aiToken.isCancelled ||
            _isDisposed ||
            _cacheVoiceEpoch != expectedEpoch ||
            _activePaper?.id != paperId ||
            i >= _queue.length) {
          break;
        }
        final seg = _queue[i];
        if (seg.isAiSummarized) continue;
        try {
          final enriched = await pipeline.enrichSegmentWithProvider(
            segment: seg,
            settings: _settings,
            provider: _activeSmartNarrationProvider,
            cancelToken: aiToken,
          );
          if (aiToken.isCancelled ||
              _isDisposed ||
              _cacheVoiceEpoch != expectedEpoch ||
              _activePaper?.id != paperId ||
              i >= _queue.length) {
            break;
          }
          if (enriched.isAiSummarized &&
              enriched.spokenText != _queue[i].spokenText) {
            _queue = List<NarrationSegment>.from(_queue)..[i] = enriched;
            // Re-bake only this enhanced chunk in background if not yet playing it
            if (i != _currentIndex || !isPlaying) {
              final wav = await _synthesizeOrGetCached(
                chunkIndex: i,
                segment: enriched,
                voice: voice,
                modelDir: modelDir,
                priority: TtsJobPriority.backgroundBake,
                forceResynthesize: true,
                cancelToken: aiToken,
              );
              if (wav != null &&
                  !aiToken.isCancelled &&
                  _cacheVoiceEpoch == expectedEpoch &&
                  _activePaper?.id == paperId) {
                _bakedChunkWavs[i] = wav;
                _prebakedIndices.add(i);
              }
            }
            _notifySafe();
          }
        } catch (_) {}
      }
    }());
  }

  Future<void> _initAudioSubsystem() async {
    try {
      _audioPlayer = AudioPlayer();
      _playerCompleteSub = _audioPlayer!.onPlayerComplete.listen((_) {
        _handleSegmentFinished();
      });
      _playerPosSub = _audioPlayer!.onPositionChanged.listen((pos) {
        _segmentPosition = pos;
        notifyListeners();
      });
      _playerDurSub = _audioPlayer!.onDurationChanged.listen((dur) {
        _segmentDuration = dur;
        notifyListeners();
      });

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
    } catch (_) {}
  }

  void updateSettings(NarrationSettings newSettings) {
    final needsRebuild =
        newSettings.researchPaperMode != _settings.researchPaperMode ||
        newSettings.skipCitations != _settings.skipCitations ||
        newSettings.skipReferencesSection != _settings.skipReferencesSection ||
        newSettings.skipTrailingBoilerplateSections !=
            _settings.skipTrailingBoilerplateSections ||
        newSettings.skipFigureCaptions != _settings.skipFigureCaptions ||
        newSettings.skipTables != _settings.skipTables ||
        newSettings.skipFootnotes != _settings.skipFootnotes ||
        newSettings.summarizeFiguresAndTables !=
            _settings.summarizeFiguresAndTables ||
        newSettings.equationMode != _settings.equationMode ||
        newSettings.customPronunciations != _settings.customPronunciations ||
        newSettings.listeningMode != _settings.listeningMode ||
        newSettings.readingRules.toJson().toString() !=
            _settings.readingRules.toJson().toString();

    final changedMode =
        newSettings.smartPreparation != _settings.smartPreparation ||
        newSettings.downloadFullAudioForOffline !=
            _settings.downloadFullAudioForOffline;
    final changedSpeech =
        newSettings.selectedVoiceId != _settings.selectedVoiceId ||
        newSettings.playbackSpeed != _settings.playbackSpeed ||
        newSettings.enableAiSmartReading != _settings.enableAiSmartReading ||
        newSettings.sentencePauseMs != _settings.sentencePauseMs ||
        newSettings.paragraphPauseMs != _settings.paragraphPauseMs ||
        newSettings.sectionPauseMs != _settings.sectionPauseMs;
    if (changedMode || changedSpeech || needsRebuild) {
      _cancelReserve();
      _prefetchCancelToken?.cancel();
      _aiLaneCancelToken?.cancel();
      _openingClock = null;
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
      _queue = _buildQueueForActiveMode(
        document: _activeDocument!,
        settings: _settings,
        mode: _readingMode == ReadingMode.continueReading
            ? ReadingMode.fullPaper
            : _readingMode,
      );
      _currentIndex = _findClosestSegmentForBlock(prevBlockIdx);
    }
    if (changedMode || changedSpeech || needsRebuild) {
      if (isPlaying) {
        _fillReserve();
      } else {
        _prepareOpening();
      }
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
    await stop(persist: false);

    _activePaper = paper;
    _activeDocument = document;
    _readingMode = mode;
    _bm25Index.indexDocument(document);

    final effectiveBuildMode = mode == ReadingMode.continueReading
        ? ReadingMode.fullPaper
        : mode;

    _queue = _buildQueueForActiveMode(
      document: document,
      settings: _settings,
      mode: effectiveBuildMode,
      selectedSectionIds: selectedSectionIds,
      startFromBlockIndex: startFromBlockIndex,
    );

    if (mode == ReadingMode.continueReading) {
      final saved = await repository.getReadingProgress(paper.id);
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
    } else if (startFromBlockIndex != null &&
        mode == ReadingMode.readFromHere) {
      _currentIndex = 0;
    } else {
      _currentIndex = 0;
    }

    _status = PlaybackStatus.idle;
    _statusMessage = null;
    _cacheVoiceEpoch++;
    _reserve = SpeechBuffer();
    _openingClock = null;
    _prebakedIndices.clear();
    _bakedChunkWavs.clear();
    await _hydrateFromPersistentPaperCache();
    notifyListeners();

    _prepareOpening();
    if (autoPlay && _queue.isNotEmpty) {
      await _requestPlay();
    } else if (_settings.downloadFullAudioForOffline &&
        _queue.isNotEmpty &&
        _prebakedIndices.length < _queue.length) {
      startBackgroundPrebake(startIndex: _currentIndex);
    }
  }

  /// Open without autoplay. Smart mode prepares a bounded reserve immediately.
  Future<void> startStreamingFromPageOne({
    required Paper quickPaper,
    required ParsedDocument pageOneDocument,
    bool autoPlay = true,
  }) async {
    await stop(persist: false);
    _activePaper = quickPaper;
    _activeDocument = pageOneDocument;
    _readingMode = ReadingMode.fullPaper;
    _queue = pipeline.buildQueue(
      document: pageOneDocument,
      settings: _settings,
      mode: ReadingMode.fullPaper,
    );
    _currentIndex = 0;
    _cacheVoiceEpoch++;
    _reserve = SpeechBuffer();
    _openingClock = null;
    _prebakedIndices.clear();
    _bakedChunkWavs.clear();
    _status = PlaybackStatus.idle;
    _statusMessage = null;
    await _hydrateFromPersistentPaperCache();
    notifyListeners();

    _prepareOpening();
    if (autoPlay && _queue.isNotEmpty) {
      await _requestPlay();
    } else if (_settings.downloadFullAudioForOffline &&
        _queue.isNotEmpty &&
        _prebakedIndices.length < _queue.length) {
      startBackgroundPrebake(startIndex: 0);
    }
  }

  /// Seamlessly appends the full multi-page text queue once lightweight
  /// background PDF text extraction finishes — WITHOUT interrupting playback
  /// and WITHOUT saturating CPU with upfront whole-paper synthesis!
  void upgradeToFullDocumentSeamless({
    required Paper fullPaper,
    required ParsedDocument fullDocument,
  }) {
    if (_activePaper?.id != fullPaper.id) return;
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

    // Keep the currently speaking index aligned without restarting audio
    final clampedIndex = _currentIndex.clamp(0, fullQueue.length - 1);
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
    _queue = fullQueue;
    _currentIndex = clampedIndex;
    notifyListeners();

    if (_smart) {
      if (_opening != null || (isPlaying && !_usingNativeEngine)) {
        _fillReserve();
      } else if (_status == PlaybackStatus.idle) {
        _prepareOpening();
      }
      return;
    }
    if (isPlaying && !_usingNativeEngine) {
      final voice = VoiceCatalog.findById(_settings.selectedVoiceId);
      final sessionSnapshot = _playbackSessionToken;
      final epochSnapshot = _cacheVoiceEpoch;
      unawaited(() async {
        final modelDir = await voiceModelManager.getInstalledModelDirectory(
          voice,
        );
        if (modelDir != null &&
            sessionSnapshot == _playbackSessionToken &&
            epochSnapshot == _cacheVoiceEpoch) {
          _scheduleLookaheadBuffer(
            voice: voice,
            modelDir: modelDir,
            sessionToken: sessionSnapshot,
            expectedEpoch: epochSnapshot,
          );
        }
      }());
    } else if (_settings.downloadFullAudioForOffline &&
        _prebakedIndices.length < _queue.length &&
        !_isPrebaking) {
      startBackgroundPrebake(startIndex: _currentIndex);
    }
  }

  /// Jumps accurately to the exact sentence matching a clicked PDF page &
  /// normalized tap point (per-sentence lineRect hit-testing + column-aware fallback).
  Future<bool> playFromPdfTap({
    required int pageNumber,
    required double normalizedX,
    required double normalizedY,
  }) async {
    if (_queue.isEmpty) return false;

    // 1. Exact per-sentence lineRect hit on the tapped page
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

    // 2. Fallback: exact block bounding-box hit on the tapped page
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

    // 3. Nearest bounding box in the SAME column half so we never jump across columns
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

    // Check whether this chunk is already in the JIT lookahead buffer or lazy
    // disk cache so transitions between sentences have 0ms wait!
    final alreadyBakedFile =
        _prefetchRingBuffer[_currentIndex] ?? _bakedChunkWavs[_currentIndex];
    final hasInstantCachedWav =
        alreadyBakedFile != null && alreadyBakedFile.existsSync();

    // Explicit jumps invalidate obsolete work. Natural transitions keep the producer.
    // Preserve surviving lookahead entries inside `[target+1 .. target+3]` when
    // advancing smoothly, or flush stale entries when jumping elsewhere.
    final preservedLookahead = <int, File>{};
    for (
      var i = _currentIndex + 1;
      i <= _currentIndex + lookaheadWindowSize;
      i++
    ) {
      final f = _prefetchRingBuffer[i];
      if (f != null && f.existsSync()) {
        preservedLookahead[i] = f;
      }
    }
    if (keepReserve &&
        _smart &&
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

    _status = PlaybackStatus.synthesizing;
    _statusMessage = null;
    _segmentPosition = Duration.zero;
    _segmentDuration = Duration.zero;
    notifyListeners();

    try {
      if (advancing && hasInstantCachedWav) {
        unawaited(_persistProgress().catchError((Object _) {}));
      } else {
        await _persistProgress();
      }
      if (token != _playbackSessionToken || cancelToken.isCancelled) return;

      // Fast-path deterministic sanitizer straight into Kokoro (never stall
      // playback behind an LLM; AI runs asynchronously in its own lane!).
      final segment = _queue[_currentIndex];

      final voice = VoiceCatalog.findById(
        segment.voiceIdOverride ?? _settings.selectedVoiceId,
      );

      // Preferred path: off-main-thread singleton Sherpa-ONNX (Kokoro / Piper)
      if (voice.engineType != VoiceEngineType.systemNative) {
        final modelDir = await voiceModelManager.getInstalledModelDirectory(
          voice,
        );
        if (token != _playbackSessionToken || cancelToken.isCancelled) return;

        if (modelDir != null && _neuralBackend.isNativeSupported) {
          // 1. Check baked full-paper cache / ring buffer first for 0ms handoff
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
          wavFile ??= await _synthesizeOrGetCached(
            chunkIndex: _currentIndex,
            segment: segment,
            voice: voice,
            modelDir: modelDir,
            priority: TtsJobPriority.instant,
            cancelToken: cancelToken,
          );
          if (token != _playbackSessionToken || cancelToken.isCancelled) return;

          if (wavFile != null) {
            _prebakedIndices.add(_currentIndex);
            _bakedChunkWavs[_currentIndex] = wavFile;
            _usingNativeEngine = false;
            if (enablePlatformAudio && _audioPlayer != null) {
              await _audioPlayer!.setVolume(_settings.volume.clamp(0.0, 1.0));
              if (token != _playbackSessionToken || cancelToken.isCancelled) {
                return;
              }
              await _audioPlayer!.play(DeviceFileSource(wavFile.path));
              if (token != _playbackSessionToken || cancelToken.isCancelled) {
                return;
              }
            }
            _status = PlaybackStatus.playing;
            _updateMediaSession();
            notifyListeners();
            // Use the selected reserve policy,
            // OR run opt-in full-paper offline download when explicitly enabled!
            if (_settings.downloadFullAudioForOffline) {
              if (_prebakedIndices.length < _queue.length && !_isPrebaking) {
                final nextStart = (_currentIndex + 1).clamp(
                  0,
                  _queue.length - 1,
                );
                startBackgroundPrebake(startIndex: nextStart);
              }
            } else {
              if (_smart) {
                _fillReserve();
              } else {
                _scheduleLookaheadBuffer(
                  voice: voice,
                  modelDir: modelDir,
                  sessionToken: token,
                  expectedEpoch: _cacheVoiceEpoch,
                );
              }
            }
            if (!_smart &&
                _settings.enableAiSmartReading &&
                _activePaper != null) {
              _startAsyncAiEnhancementLane(
                paperId: _activePaper!.id,
                voice: voice,
                expectedEpoch: _cacheVoiceEpoch,
              );
            }
            return;
          }
        }
      }

      // Seamless offline fallback to native OS TTS when Kokoro isn't installed yet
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
      notifyListeners();
    }
  }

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
    if (!forceResynthesize) {
      final existingPaperWav = await audioCache.getPaperChunkWav(
        pdfSha256: pdfSha256,
        voiceId: voice.id,
        chunkId: chunkIndex,
        expectedText: segment.spokenText,
        expectedSpeed: _settings.playbackSpeed,
      );
      if (existingPaperWav != null) {
        if ((_reserve.durations[chunkIndex] ?? 0) <= 0) {
          try {
            final ms = SpeechBuffer.wavDurationMs(
              await existingPaperWav.readAsBytes(),
            );
            _reserve.recordDuration(chunkIndex, ms);
          } catch (_) {}
        }
        return existingPaperWav;
      }
    }

    final key = audioCache.computeKey(
      spokenText: '$pdfSha256:${segment.spokenText}',
      voiceId: voice.id,
      speed: _settings.playbackSpeed,
      pauseAfterMs: segment.pauseAfterMs,
    );
    if (!forceResynthesize) {
      final existing = await audioCache.getCachedWav(key);
      // Old SQLite rows can point at an index file later overwritten by
      // a different speed or voice. Reuse those only via the text-checked manifest.
      if (existing != null &&
          !existing.uri.pathSegments.last.startsWith('chunk_')) {
        return existing;
      }
    }
    if (cancelToken?.isCancelled == true) return null;

    final elapsed = Stopwatch()..start();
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
        cancelToken?.isCancelled == true ||
        _isDisposed ||
        _activePaper == null) {
      return null;
    }

    _reserve.observe(
      chunkIndex,
      result.durationMs,
      elapsed.elapsedMilliseconds,
    );
    return audioCache.savePaperChunk(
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
      cacheKey: key,
      durationMs: result.durationMs,
      isAiSummarized: segment.isAiSummarized,
      isFigureOrTable: segment.isFigureOrTableHighlight,
    );
  }

  Future<void> pause() async {
    if (_waiting || preparingOpening) {
      _cancelReserve();
      _notifySafe();
      return;
    }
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
        _status == PlaybackStatus.aiReady ||
        _status == PlaybackStatus.completed ||
        _status == PlaybackStatus.error) {
      if (_status == PlaybackStatus.completed) {
        _currentIndex = 0;
      }
      await _requestPlay();
    }
  }

  Future<void> togglePlayPause() async {
    if (_waiting) {
      playNow();
      return;
    }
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
    final wasActive = isPlaying || isSynthesizing || _waiting;
    _cancelActiveWorkAndFlush(clearPrebake: true);
    _settings = _settings.copyWith(playbackSpeed: clamped);
    await _persistProgress();
    await _hydrateFromPersistentPaperCache();
    notifyListeners();
    if (wasActive) {
      await playCurrentSegment();
    } else if (_smart) {
      if (isPaused) _pausedBeforeSound = true;
      _prepareOpening();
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

  /// Switches the active voice immediately without freezing the UI:
  /// cancels any active synthesis/playback queue, flushes stale buffers,
  /// and seamlessly resumes from the exact current sentence.
  Future<void> setVoice(String voiceId) async {
    final wasActive = isPlaying || isSynthesizing || _waiting;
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
    } else if (_smart) {
      if (isPaused) _pausedBeforeSound = true;
      _prepareOpening();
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
          playCurrentSegment(keepReserve: _smart, advancing: true);
        }
      });
    } else {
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
    _audioPlayer?.dispose();
    _nativeEngine.dispose();
    super.dispose();
  }
}
