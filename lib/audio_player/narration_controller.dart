import 'dart:async';
import 'dart:io';

import 'package:audio_service/audio_service.dart';
import 'package:audio_session/audio_session.dart';
import 'package:audioplayers/audioplayers.dart';
import 'package:flutter/foundation.dart';

import '../core/models/annotation_model.dart';
import '../core/models/app_settings.dart';
import '../core/models/paper.dart';
import '../core/models/parsed_document.dart';
import '../reading_engine/narration_pipeline.dart';
import '../speech_engine/model_download_manager.dart';
import '../speech_engine/native_tts_engine.dart';
import '../speech_engine/sherpa_onnx_engine.dart';
import '../speech_engine/voice_catalog.dart';
import '../storage/repositories/research_repository.dart';
import 'audio_cache_manager.dart';

enum PlaybackStatus { idle, synthesizing, playing, paused, completed, error }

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

/// Core audiobook narration controller supporting:
/// - Offline Sherpa-ONNX (Kokoro & Piper) + Native OS TTS fallback
/// - Local WAV caching & upcoming paragraph prefetching
/// - Play/Pause/Resume/Stop, Next/Prev Paragraph, Next/Prev Section, Seek ±15s
/// - Speed, Volume, Voice selection, Sleep timer
/// - Automatic SQLite reading progress persistence & restoration
class NarrationController extends ChangeNotifier {
  NarrationController({
    required this.repository,
    required this.audioCache,
    required this.voiceModelManager,
    this.pipeline = const NarrationPipeline(),
    SherpaOnnxTtsEngine? sherpaEngine,
    NativeOfflineTtsEngine? nativeEngine,
    this.enablePlatformAudio = true,
  }) : _sherpaEngine = sherpaEngine ?? SherpaOnnxTtsEngine(),
       _nativeEngine = nativeEngine ?? NativeOfflineTtsEngine() {
    if (enablePlatformAudio) {
      _initAudioSubsystem();
    }
  }

  final ResearchRepository repository;
  final AudioCacheManager audioCache;
  final VoiceModelManager voiceModelManager;
  final NarrationPipeline pipeline;
  final SherpaOnnxTtsEngine _sherpaEngine;
  final NativeOfflineTtsEngine _nativeEngine;
  final bool enablePlatformAudio;

  AudioPlayer? _audioPlayer;
  ResearchAudioHandler? _mediaHandler;
  StreamSubscription<void>? _playerCompleteSub;
  StreamSubscription<Duration>? _playerPosSub;
  StreamSubscription<Duration>? _playerDurSub;
  Timer? _sleepTimer;
  Timer? _pauseDelayTimer;
  int _playbackSessionToken = 0;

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

      // Configure audio focus & interruption handling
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

      // Register Android media notification & lock-screen controls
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
        } catch (_) {
          // Safe fallback if Android service registration isn't available in test env
        }
      }
    } catch (_) {}
  }

  void updateSettings(NarrationSettings newSettings) {
    final needsRebuild =
        newSettings.skipCitations != _settings.skipCitations ||
        newSettings.skipReferencesSection != _settings.skipReferencesSection ||
        newSettings.skipFigureCaptions != _settings.skipFigureCaptions ||
        newSettings.skipTables != _settings.skipTables ||
        newSettings.skipFootnotes != _settings.skipFootnotes ||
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
        mode: _readingMode,
      );
      _currentIndex = _findClosestSegmentForBlock(prevBlockIdx);
    }
    notifyListeners();
  }

  /// Loads a parsed paper and automatically restores saved reading progress
  /// unless [mode] explicitly requests starting elsewhere.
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

    _pauseDelayTimer?.cancel();
    final token = ++_playbackSessionToken;
    final segment = _queue[_currentIndex];

    _status = PlaybackStatus.synthesizing;
    _statusMessage = null;
    _segmentPosition = Duration.zero;
    _segmentDuration = Duration.zero;
    notifyListeners();

    await _persistProgress();

    final voice = VoiceCatalog.findById(_settings.selectedVoiceId);

    // Try Sherpa-ONNX offline neural model if selected & installed
    if (voice.engineType != VoiceEngineType.systemNative) {
      final modelDir = await voiceModelManager.getInstalledModelDirectory(
        voice,
      );
      if (modelDir != null && _sherpaEngine.ensureBindings()) {
        final wavFile = await _synthesizeOrGetCached(
          segment: segment,
          voice: voice,
          modelDir: modelDir,
        );
        if (token != _playbackSessionToken) return;
        if (wavFile != null && enablePlatformAudio && _audioPlayer != null) {
          _usingNativeEngine = false;
          await _audioPlayer!.setVolume(_settings.volume.clamp(0.0, 1.0));
          await _audioPlayer!.play(DeviceFileSource(wavFile.path));
          _status = PlaybackStatus.playing;
          _updateMediaSession();
          notifyListeners();
          _prefetchUpcoming(voice: voice, modelDir: modelDir);
          return;
        }
      }
    }

    // Seamless offline fallback to native OS TTS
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
    if (token != _playbackSessionToken) return;

    if (ok) {
      _status = PlaybackStatus.playing;
      _updateMediaSession();
    } else {
      _status = PlaybackStatus.error;
      _statusMessage = 'No native TTS voice available on this platform. Download a Sherpa-ONNX Kokoro or Piper voice in Settings → Voices.';
    }
    notifyListeners();
  }

  Future<File?> _synthesizeOrGetCached({
    required NarrationSegment segment,
    required VoiceProfile voice,
    required String modelDir,
  }) async {
    final key = audioCache.computeKey(
      spokenText: segment.spokenText,
      voiceId: voice.id,
      speed: _settings.playbackSpeed,
      pauseAfterMs: segment.pauseAfterMs,
    );
    final existing = await audioCache.getCachedWav(key);
    if (existing != null) return existing;

    final loaded = await _sherpaEngine.loadModel(
      profile: voice,
      modelDir: modelDir,
    );
    if (!loaded) return null;

    final result = _sherpaEngine.synthesize(
      text: segment.spokenText,
      speakerId: voice.speakerId,
      speed: _settings.playbackSpeed,
      trailingSilenceMs: segment.pauseAfterMs,
    );
    if (result == null) return null;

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

  Future<void> _prefetchUpcoming({
    required VoiceProfile voice,
    required String modelDir,
  }) async {
    final start = _currentIndex + 1;
    final end = (_currentIndex + 2).clamp(0, _queue.length - 1);
    for (var i = start; i <= end; i++) {
      if (i >= _queue.length) break;
      try {
        await _synthesizeOrGetCached(
          segment: _queue[i],
          voice: voice,
          modelDir: modelDir,
        );
      } catch (_) {
        break;
      }
    }
  }

  Future<void> pause() async {
    _pauseDelayTimer?.cancel();
    if (_status != PlaybackStatus.playing &&
        _status != PlaybackStatus.synthesizing) {
      return;
    }
    if (enablePlatformAudio) {
      if (_usingNativeEngine) {
        await _nativeEngine.pause();
      } else {
        await _audioPlayer?.pause();
      }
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
        await _audioPlayer!.resume();
        _status = PlaybackStatus.playing;
        _updateMediaSession();
        notifyListeners();
        return;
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
    _playbackSessionToken++;
    _pauseDelayTimer?.cancel();
    if (enablePlatformAudio) {
      await _nativeEngine.stop();
      await _audioPlayer?.stop();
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
    // Jump to start of current section if not already there, else previous section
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
    // In native TTS mode, forward/backward jumps cleanly by paragraph
    if (delta.isNegative) {
      await previousParagraph();
    } else {
      await nextParagraph();
    }
  }

  Future<void> setSpeed(double speed) async {
    final clamped = speed.clamp(0.5, 2.5);
    _settings = _settings.copyWith(playbackSpeed: clamped);
    await _persistProgress();
    notifyListeners();
    if (isPlaying) {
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

  Future<void> setVoice(String voiceId) async {
    _settings = _settings.copyWith(selectedVoiceId: voiceId);
    await _persistProgress();
    notifyListeners();
    if (isPlaying) {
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
    final loaded = await _sherpaEngine.loadModel(
      profile: profile,
      modelDir: dir,
    );
    if (!loaded) return;
    final res = _sherpaEngine.synthesize(
      text: sample,
      speakerId: profile.speakerId,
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
          ? currentSegment?.pauseAfterMs ?? 350
          : 80;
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
    _sleepTimer?.cancel();
    _pauseDelayTimer?.cancel();
    _playerCompleteSub?.cancel();
    _playerPosSub?.cancel();
    _playerDurSub?.cancel();
    _audioPlayer?.dispose();
    _nativeEngine.dispose();
    _sherpaEngine.dispose();
    super.dispose();
  }
}
