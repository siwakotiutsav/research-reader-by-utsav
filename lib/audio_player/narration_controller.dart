import 'dart:async';
import 'dart:io';

import 'package:audio_service/audio_service.dart';
import 'package:audio_session/audio_session.dart';
import 'package:audioplayers/audioplayers.dart';
import 'package:flutter/foundation.dart';

import '../ai_engine/ollama_service.dart';
import '../core/models/annotation_model.dart';
import '../core/models/app_settings.dart';
import '../core/models/paper.dart';
import '../core/models/parsed_document.dart';
import '../core/utils/cancellation_token.dart';
import '../reading_engine/narration_pipeline.dart';
import '../speech_engine/model_download_manager.dart';
import '../speech_engine/native_tts_engine.dart';
import '../speech_engine/tts_worker_isolate.dart';
import '../speech_engine/voice_catalog.dart';
import '../storage/repositories/research_repository.dart';
import 'audio_cache_manager.dart';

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
    this.enablePlatformAudio = true,
  }) : _neuralBackend = neuralBackend ?? TtsWorkerIsolate.instance,
       _nativeEngine = nativeEngine ?? NativeOfflineTtsEngine(),
       _ollamaService = ollamaService ?? OllamaAiService() {
    if (enablePlatformAudio) {
      _initAudioSubsystem();
    }
  }

  final ResearchRepository repository;
  final AudioCacheManager audioCache;
  final VoiceModelManager voiceModelManager;
  final NarrationPipeline pipeline;
  final NeuralTtsBackend _neuralBackend;
  final NativeOfflineTtsEngine _nativeEngine;
  final OllamaAiService _ollamaService;
  final bool enablePlatformAudio;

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
  NarrationSettings _settings = const NarrationSettings();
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

  /// Pre-loads the singleton Kokoro/Piper model once in the background worker
  /// isolate so first playback starts immediately with zero UI freeze.
  Future<void> prewarmActiveVoice() async {
    try {
      final voice = VoiceCatalog.findById(_settings.selectedVoiceId);
      if (voice.engineType == VoiceEngineType.systemNative) return;
      final modelDir = await voiceModelManager.getInstalledModelDirectory(
        voice,
      );
      if (modelDir != null) {
        await _neuralBackend.prewarmModel(profile: voice, modelDir: modelDir);
      }
    } catch (_) {}
  }

  void _cancelActiveWorkAndFlush() {
    _playbackSessionToken++;
    _pauseDelayTimer?.cancel();
    _activeCancelToken?.cancel();
    _activeCancelToken = null;
    _prefetchCancelToken?.cancel();
    _prefetchCancelToken = null;
    _neuralBackend.cancelPending();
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
        newSettings.skipFigureCaptions != _settings.skipFigureCaptions ||
        newSettings.skipTables != _settings.skipTables ||
        newSettings.skipFootnotes != _settings.skipFootnotes ||
        newSettings.summarizeFiguresAndTables !=
            _settings.summarizeFiguresAndTables ||
        newSettings.equationMode != _settings.equationMode ||
        newSettings.customPronunciations != _settings.customPronunciations;

    _settings = newSettings;
    if (enablePlatformAudio) {
      _audioPlayer?.setVolume(newSettings.volume.clamp(0.0, 1.0));
    }

    if (needsRebuild && _activeDocument != null && _activePaper != null) {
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
    notifyListeners();

    if (autoPlay && _queue.isNotEmpty) {
      await playCurrentSegment();
    }
  }

  /// Jumps accurately to the segment matching a clicked PDF page & normalized
  /// tap point (column-aware bounding-box hit-testing).
  Future<bool> playFromPdfTap({
    required int pageNumber,
    required double normalizedX,
    required double normalizedY,
  }) async {
    if (_queue.isEmpty) return false;

    // 1. Exact bounding-box hit on the tapped page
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

    // 2. Nearest bounding box in the SAME column half so we never jump across columns
    int? bestIdx;
    var bestDist = double.infinity;
    final tappedLeftHalf = normalizedX < 0.5;
    for (var i = 0; i < _queue.length; i++) {
      final seg = _queue[i];
      if (seg.pageNumber != pageNumber || seg.bounds == null) continue;
      final b = seg.bounds!;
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

  Future<void> playCurrentSegment() async {
    if (_queue.isEmpty) {
      _status = PlaybackStatus.idle;
      _statusMessage = 'No narratable text segments found in this document.';
      notifyListeners();
      return;
    }

    // Immediately cancel any previous in-flight synthesis, AI call, or audio playback
    _cancelActiveWorkAndFlush();
    if (enablePlatformAudio) {
      try {
        await _nativeEngine.stop();
        await _audioPlayer?.stop();
      } catch (_) {}
    }

    final token = _playbackSessionToken;
    final cancelToken = CancellationToken();
    _activeCancelToken = cancelToken;

    _status = PlaybackStatus.synthesizing;
    _statusMessage = null;
    _segmentPosition = Duration.zero;
    _segmentDuration = Duration.zero;
    notifyListeners();

    try {
      await _persistProgress();
      if (token != _playbackSessionToken || cancelToken.isCancelled) return;

      // Stage B optional Ollama AI summary enrichment for figures/tables
      var segment = _queue[_currentIndex];
      if (_settings.enableAiSmartReading &&
          segment.isFigureOrTableHighlight &&
          !segment.isAiSummarized) {
        final enriched = await pipeline.enrichSegmentWithLocalAi(
          segment: segment,
          settings: _settings,
          ollamaService: _ollamaService,
          cancelToken: cancelToken,
        );
        if (token != _playbackSessionToken || cancelToken.isCancelled) return;
        if (enriched.isAiSummarized) {
          _queue = List<NarrationSegment>.from(_queue)
            ..[_currentIndex] = enriched;
          segment = enriched;
          notifyListeners();
        }
      }

      final voice = VoiceCatalog.findById(_settings.selectedVoiceId);

      // Preferred path: off-main-thread singleton Sherpa-ONNX (Kokoro / Piper)
      if (voice.engineType != VoiceEngineType.systemNative) {
        final modelDir = await voiceModelManager.getInstalledModelDirectory(
          voice,
        );
        if (token != _playbackSessionToken || cancelToken.isCancelled) return;

        if (modelDir != null && _neuralBackend.isNativeSupported) {
          final wavFile = await _synthesizeOrGetCached(
            segment: segment,
            voice: voice,
            modelDir: modelDir,
            cancelToken: cancelToken,
          );
          if (token != _playbackSessionToken || cancelToken.isCancelled) return;

          if (wavFile != null) {
            _usingNativeEngine = false;
            if (enablePlatformAudio && _audioPlayer != null) {
              await _audioPlayer!.setVolume(_settings.volume.clamp(0.0, 1.0));
              await _audioPlayer!.play(DeviceFileSource(wavFile.path));
            }
            _status = PlaybackStatus.playing;
            _updateMediaSession();
            notifyListeners();
            _schedulePrefetch(
              voice: voice,
              modelDir: modelDir,
              sessionToken: token,
            );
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
    required NarrationSegment segment,
    required VoiceProfile voice,
    required String modelDir,
    CancellationToken? cancelToken,
  }) async {
    final key = audioCache.computeKey(
      spokenText: segment.spokenText,
      voiceId: voice.id,
      speed: _settings.playbackSpeed,
      pauseAfterMs: segment.pauseAfterMs,
    );
    final existing = await audioCache.getCachedWav(key);
    if (existing != null) return existing;
    if (cancelToken?.isCancelled == true) return null;

    final result = await _neuralBackend.synthesize(
      profile: voice,
      modelDir: modelDir,
      text: segment.spokenText,
      speed: _settings.playbackSpeed,
      trailingSilenceMs: segment.pauseAfterMs,
      cancelToken: cancelToken,
    );
    if (result == null || cancelToken?.isCancelled == true) return null;

    return audioCache.putCachedWav(
      cacheKey: key,
      paperId: _activePaper!.id,
      blockId: segment.blockId,
      voiceId: voice.id,
      speed: _settings.playbackSpeed,
      wavBytes: result.wavBytes,
      durationMs: result.durationMs,
    );
  }

  void _schedulePrefetch({
    required VoiceProfile voice,
    required String modelDir,
    required int sessionToken,
  }) {
    _prefetchCancelToken?.cancel();
    final token = CancellationToken();
    _prefetchCancelToken = token;

    unawaited(() async {
      final start = _currentIndex + 1;
      final end = (_currentIndex + 2).clamp(0, _queue.length - 1);
      for (var i = start; i <= end; i++) {
        if (token.isCancelled ||
            sessionToken != _playbackSessionToken ||
            i >= _queue.length) {
          break;
        }
        try {
          await _synthesizeOrGetCached(
            segment: _queue[i],
            voice: voice,
            modelDir: modelDir,
            cancelToken: token,
          );
        } catch (_) {
          break;
        }
      }
    }());
  }

  Future<void> pause() async {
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
      if (enablePlatformAudio && !_usingNativeEngine && _audioPlayer != null) {
        try {
          await _audioPlayer!.resume();
          _status = PlaybackStatus.playing;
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
    _settings = _settings.copyWith(playbackSpeed: clamped);
    await _persistProgress();
    notifyListeners();
    if (wasActive) {
      await playCurrentSegment();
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
    final wasActive = isPlaying || isSynthesizing;
    _cancelActiveWorkAndFlush();
    if (enablePlatformAudio) {
      try {
        await _nativeEngine.stop();
        await _audioPlayer?.stop();
      } catch (_) {}
    }

    _settings = _settings.copyWith(selectedVoiceId: voiceId);
    await _persistProgress();
    notifyListeners();

    if (wasActive) {
      await playCurrentSegment();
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

  void _handleSegmentFinished() {
    if (_status != PlaybackStatus.playing) return;
    if (_currentIndex < _queue.length - 1) {
      final pauseMs = _usingNativeEngine
          ? currentSegment?.pauseAfterMs ?? 240
          : 40;
      _pauseDelayTimer?.cancel();
      _pauseDelayTimer = Timer(Duration(milliseconds: pauseMs), () {
        if (_status == PlaybackStatus.playing &&
            _currentIndex < _queue.length - 1) {
          _currentIndex++;
          playCurrentSegment();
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
