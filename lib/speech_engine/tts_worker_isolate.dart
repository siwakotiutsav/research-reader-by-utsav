import 'dart:async';
import 'dart:collection';
import 'dart:io';
import 'dart:isolate';

import 'package:path/path.dart' as p;
import 'package:sherpa_onnx/sherpa_onnx.dart' as sherpa;

import '../core/models/app_settings.dart';
import '../core/utils/cancellation_token.dart';
import '../core/utils/hash_utils.dart';
import 'sherpa_onnx_engine.dart';

/// Priority levels for the parallel TTS worker pool.
/// - [TtsJobPriority.instant]: Priority 0 (Chunk 0, Chunk 1, user tap-to-read jump)
/// - [TtsJobPriority.backgroundBake]: Priority 1 (0% -> 100% full-paper cache pool)
enum TtsJobPriority { instant, backgroundBake }

/// Tuned ONNX Runtime + XNNPACK threading configuration for low-latency,
/// contention-free Kokoro synthesis on Android ARM64 and multi-core Desktop CPUs.
class OrtXnnpackTuningConfig {
  const OrtXnnpackTuningConfig({
    required this.executionProvider,
    required this.allowIntraOpSpinning,
    required this.ortIntraOpNumThreads,
    required this.xnnpackIntraOpNumThreads,
    required this.parallelChunkWorkers,
  });

  /// Execution provider (`xnnpack` on Android default, `nnapi` opt-in, `cpu` desktop).
  final String executionProvider;

  /// Disables ORT intra-op spin-waiting (`kOrtSessionOptionsConfigAllowIntraOpSpinning = "0"`).
  final bool allowIntraOpSpinning;

  /// Set to `1` when XNNPACK owns the thread pool so ORT and XNNPACK threads never thrash.
  final int ortIntraOpNumThreads;

  /// Physical performance cores allocated to XNNPACK / ONNX execution.
  final int xnnpackIntraOpNumThreads;

  /// Bounded concurrent chunk worker isolates (2-4 Desktop, 1-2 Mobile).
  final int parallelChunkWorkers;

  Map<String, String> toOrtSessionOptions() => {
    'session.intra_op.allow_spinning': allowIntraOpSpinning ? '1' : '0',
    'session.intra_op_num_threads': '$ortIntraOpNumThreads',
    'ep.xnnpack.intra_op_num_threads': '$xnnpackIntraOpNumThreads',
  };

  factory OrtXnnpackTuningConfig.forHardware({
    required bool isAndroid,
    bool isWindows = false,
    required int availableProcessors,
    bool useExperimentalNnapi = false,
    int? configuredWorkers,
  }) {
    final provider = TtsWorkerIsolate.resolveExecutionProvider(
      isAndroid: isAndroid,
      isWindows: isWindows,
      useExperimentalNnapi: useExperimentalNnapi,
    );
    final perfCores = TtsWorkerIsolate.resolveIntraOpThreads(
      isAndroid: isAndroid,
      availableProcessors: availableProcessors,
    );
    final workers = TtsWorkerIsolate.resolveParallelWorkerCount(
      isAndroid: isAndroid,
      availableProcessors: availableProcessors,
      configuredWorkers: configuredWorkers,
    );
    return OrtXnnpackTuningConfig(
      executionProvider: provider,
      allowIntraOpSpinning: false,
      ortIntraOpNumThreads: isAndroid ? 1 : perfCores,
      xnnpackIntraOpNumThreads: perfCores,
      parallelChunkWorkers: workers,
    );
  }
}

/// Abstract backend interface for off-main-thread neural TTS synthesis.
/// Supports singleton warm-up (with silent 1-word kernel compile), priority
/// parallel worker pooling, and deterministic test fakes.
abstract class NeuralTtsBackend {
  bool get isNativeSupported;
  String? get loadedModelKey;
  int get modelLoadCount;
  bool get isWarmedUp;
  int get warmupSynthesisCount;
  String get activeExecutionProvider;
  int get maxConcurrentWorkers;
  String? get lastError => null;

  Future<bool> prewarmModel({
    required VoiceProfile profile,
    required String modelDir,
    bool useExperimentalNnapi = false,
  });

  Future<SynthesizedAudioResult?> synthesize({
    required VoiceProfile profile,
    required String modelDir,
    required String text,
    required double speed,
    int trailingSilenceMs = 350,
    bool useExperimentalNnapi = false,
    TtsJobPriority priority = TtsJobPriority.instant,
    CancellationToken? cancelToken,
  });

  /// Immediately invalidates any queued or in-flight synthesis work.
  void cancelPending();

  Future<void> dispose();
}

class _WorkerSlot {
  _WorkerSlot(this.id);

  final int id;
  Isolate? isolate;
  SendPort? sendPort;
  ReceivePort? receivePort;
  Completer<void>? startingCompleter;
  bool busy = false;
  int? activeRequestId;
}

class _QueuedTtsJob {
  _QueuedTtsJob({
    required this.requestId,
    required this.epoch,
    required this.priority,
    required this.payload,
    required this.completer,
    this.cancelToken,
  });

  final int requestId;
  final int epoch;
  final TtsJobPriority priority;
  final Map<String, dynamic> payload;
  final Completer<Map<String, dynamic>> completer;
  final CancellationToken? cancelToken;
}

/// Persistent priority parallel pool of warm Sherpa-ONNX worker Isolates:
/// 1. Worker 0 pre-warms at app launch AND runs a silent 1-word synthesis so
///    ONNX Runtime / XNNPACK kernels compile BEFORE any PDF is imported.
/// 2. Additional bounded workers (2-4 Desktop, 1-2 Mobile) spin up lazily on
///    demand during full-paper parallel caching without ever blocking the UI.
/// 3. Priority 0 (Chunk 0, Chunk 1, user tap-to-read) ALWAYS jumps ahead of
///    Priority 1 background full-paper bake chunks.
/// 4. Switching Kokoro voices (e.g. af_heart <-> am_michael) reuses cached
///    singleton ONNX models with 0 ms reload time.
class TtsWorkerIsolate implements NeuralTtsBackend {
  TtsWorkerIsolate._();

  static final TtsWorkerIsolate instance = TtsWorkerIsolate._();

  final List<_WorkerSlot> _slots = [];
  final Map<int, Completer<Map<String, dynamic>>> _pendingRequests = {};
  final Queue<_QueuedTtsJob> _highPriorityQueue = Queue<_QueuedTtsJob>();
  final Queue<_QueuedTtsJob> _backgroundQueue = Queue<_QueuedTtsJob>();

  bool _nativeSupported = true;
  String? _loadedModelKey;
  int _modelLoadCount = 0;
  bool _isWarmedUp = false;
  int _warmupSynthesisCount = 0;
  String? _lastError;
  String _activeExecutionProvider = Platform.isAndroid
      ? 'xnnpack'
      : (Platform.isWindows ? 'directml' : 'cpu');
  int _nextRequestId = 1;
  int _activeEpoch = 0;
  int? _configuredWorkers;

  @override
  bool get isNativeSupported => _nativeSupported;

  @override
  String? get loadedModelKey => _loadedModelKey;

  @override
  int get modelLoadCount => _modelLoadCount;

  @override
  bool get isWarmedUp => _isWarmedUp;

  @override
  int get warmupSynthesisCount => _warmupSynthesisCount;

  @override
  String get activeExecutionProvider => _activeExecutionProvider;

  @override
  String? get lastError => _lastError;

  @override
  int get maxConcurrentWorkers => resolveParallelWorkerCount(
    isAndroid: Platform.isAndroid,
    availableProcessors: Platform.numberOfProcessors,
    configuredWorkers: _configuredWorkers,
  );

  void configureWorkerCount(int? workers) {
    _configuredWorkers = workers;
  }

  /// Resolves the preferred ONNX execution provider for the current platform:
  /// - Windows Desktop: DirectML GPU first (falls back cleanly to CPU if unavailable)
  /// - Android: INT8 Kokoro + XNNPACK default (opt-in NNAPI only when enabled)
  /// - Linux/macOS: CPU
  static String resolveExecutionProvider({
    required bool isAndroid,
    bool isWindows = false,
    required bool useExperimentalNnapi,
  }) {
    if (isAndroid) return useExperimentalNnapi ? 'nnapi' : 'xnnpack';
    if (isWindows) return 'directml';
    return 'cpu';
  }

  /// Human-readable active backend badge displayed in Settings.
  static String formatBackendBadgeLabel(String provider) =>
      switch (provider.toLowerCase()) {
        'directml' => 'Kokoro: DirectML GPU',
        'cuda' => 'Kokoro: CUDA GPU',
        'webgpu' => 'Kokoro: WebGPU',
        'xnnpack' => 'Kokoro: XNNPACK CPU',
        'nnapi' => 'Kokoro: NNAPI GPU',
        _ => 'Kokoro: CPU',
      };

  /// Tunes XNNPACK / intra-op thread count to physical performance cores
  /// without oversubscribing efficiency cores (disabling ORT spinning).
  static int resolveIntraOpThreads({
    required bool isAndroid,
    required int availableProcessors,
  }) {
    if (isAndroid) {
      return (availableProcessors ~/ 2).clamp(2, 4);
    }
    return availableProcessors.clamp(1, 4);
  }

  /// Resolves bounded concurrent chunk synthesis workers:
  /// - Desktop multi-core: 2-4 workers (default half cores, clamped 2..4)
  /// - Android mobile: 1-2 workers (default 2 on 8+ core flagships, else 1)
  static int resolveParallelWorkerCount({
    required bool isAndroid,
    required int availableProcessors,
    int? configuredWorkers,
  }) {
    if (configuredWorkers != null && configuredWorkers > 0) {
      return isAndroid
          ? configuredWorkers.clamp(1, 2)
          : configuredWorkers.clamp(1, 4);
    }
    if (isAndroid) {
      return availableProcessors >= 8 ? 2 : 1;
    }
    if (availableProcessors <= 2) return 1;
    return (availableProcessors ~/ 2).clamp(2, 4);
  }

  Future<_WorkerSlot?> _ensureSlotStarted(int slotIndex) async {
    while (_slots.length <= slotIndex) {
      _slots.add(_WorkerSlot(_slots.length));
    }
    final slot = _slots[slotIndex];
    if (slot.sendPort != null) return _nativeSupported ? slot : null;
    if (slot.startingCompleter != null) {
      await slot.startingCompleter!.future;
      return (_nativeSupported && slot.sendPort != null) ? slot : null;
    }

    slot.startingCompleter = Completer<void>();
    try {
      slot.receivePort = ReceivePort();
      final handshakeCompleter = Completer<SendPort>();

      slot.receivePort!.listen((dynamic message) {
        if (message is SendPort) {
          if (!handshakeCompleter.isCompleted) {
            handshakeCompleter.complete(message);
          }
          return;
        }
        if (message is Map<String, dynamic>) {
          final reqId = message['requestId'] as int?;
          if (reqId != null) {
            if (slot.activeRequestId == reqId) {
              slot.busy = false;
              slot.activeRequestId = null;
            }
            final completer = _pendingRequests.remove(reqId);
            if (completer != null && !completer.isCompleted) {
              completer.complete(message);
            }
            _pumpQueue();
          }
        }
      });

      slot.isolate = await Isolate.spawn<SendPort>(
        _workerEntryPoint,
        slot.receivePort!.sendPort,
        debugName: 'ResearchReaderTtsWorker_$slotIndex',
      );
      slot.sendPort = await handshakeCompleter.future.timeout(
        const Duration(seconds: 10),
      );
      slot.startingCompleter!.complete();
      return slot;
    } catch (_) {
      if (slotIndex == 0) _nativeSupported = false;
      if (!slot.startingCompleter!.isCompleted) {
        slot.startingCompleter!.complete();
      }
      return null;
    } finally {
      slot.startingCompleter = null;
    }
  }

  void _pumpQueue() {
    if (!_nativeSupported) return;
    final limit = maxConcurrentWorkers;

    while (_highPriorityQueue.isNotEmpty || _backgroundQueue.isNotEmpty) {
      // Drop cancelled jobs at the front
      while (_highPriorityQueue.isNotEmpty &&
          (_highPriorityQueue.first.cancelToken?.isCancelled == true ||
              _highPriorityQueue.first.epoch < _activeEpoch)) {
        final dropped = _highPriorityQueue.removeFirst();
        _pendingRequests.remove(dropped.requestId);
        if (!dropped.completer.isCompleted) {
          dropped.completer.complete({'ok': false, 'cancelled': true});
        }
      }
      while (_backgroundQueue.isNotEmpty &&
          (_backgroundQueue.first.cancelToken?.isCancelled == true ||
              _backgroundQueue.first.epoch < _activeEpoch)) {
        final dropped = _backgroundQueue.removeFirst();
        _pendingRequests.remove(dropped.requestId);
        if (!dropped.completer.isCompleted) {
          dropped.completer.complete({'ok': false, 'cancelled': true});
        }
      }

      if (_highPriorityQueue.isEmpty && _backgroundQueue.isEmpty) return;

      // Find an idle started worker slot first
      _WorkerSlot? idleSlot;
      for (final s in _slots) {
        if (!s.busy && s.sendPort != null) {
          idleSlot = s;
          break;
        }
      }

      if (idleSlot != null) {
        final job = _highPriorityQueue.isNotEmpty
            ? _highPriorityQueue.removeFirst()
            : _backgroundQueue.removeFirst();
        idleSlot.busy = true;
        idleSlot.activeRequestId = job.requestId;
        idleSlot.sendPort!.send(job.payload);
        continue;
      }

      // Lazily spin up another worker up to maxConcurrentWorkers
      final startedOrStarting = _slots.length;
      if (startedOrStarting < limit) {
        final nextIdx = startedOrStarting;
        _ensureSlotStarted(nextIdx).then((slot) {
          if (slot != null) _pumpQueue();
        });
      }
      return;
    }
  }

  @override
  void cancelPending() {
    _activeEpoch++;
    for (final slot in _slots) {
      slot.sendPort?.send({'cmd': 'cancel', 'epoch': _activeEpoch});
    }
    while (_highPriorityQueue.isNotEmpty) {
      final job = _highPriorityQueue.removeFirst();
      _pendingRequests.remove(job.requestId);
      if (!job.completer.isCompleted) {
        job.completer.complete({'ok': false, 'cancelled': true});
      }
    }
    while (_backgroundQueue.isNotEmpty) {
      final job = _backgroundQueue.removeFirst();
      _pendingRequests.remove(job.requestId);
      if (!job.completer.isCompleted) {
        job.completer.complete({'ok': false, 'cancelled': true});
      }
    }
    final pending = Map<int, Completer<Map<String, dynamic>>>.from(
      _pendingRequests,
    );
    _pendingRequests.clear();
    for (final c in pending.values) {
      if (!c.isCompleted) {
        c.complete({'ok': false, 'cancelled': true});
      }
    }
    for (final slot in _slots) {
      slot.busy = false;
      slot.activeRequestId = null;
    }
  }

  /// Pre-warms Worker 0 with Kokoro-ONNX + `voices.bin` AND executes a tiny
  /// silent 1-word warmup synthesis so ONNX Runtime / XNNPACK kernels are
  /// compiled and allocated before any PDF is imported.
  @override
  Future<bool> prewarmModel({
    required VoiceProfile profile,
    required String modelDir,
    bool useExperimentalNnapi = false,
  }) async {
    if (profile.engineType == VoiceEngineType.systemNative) return false;
    final slot0 = await _ensureSlotStarted(0);
    if (slot0 == null) return false;

    final desiredProvider = resolveExecutionProvider(
      isAndroid: Platform.isAndroid,
      isWindows: Platform.isWindows,
      useExperimentalNnapi: useExperimentalNnapi,
    );
    final modelKey = '${profile.engineType.name}:$modelDir:$desiredProvider';
    if (_loadedModelKey == modelKey && _isWarmedUp) return true;

    final reqId = _nextRequestId++;
    final completer = Completer<Map<String, dynamic>>();
    _pendingRequests[reqId] = completer;

    final tuning = OrtXnnpackTuningConfig.forHardware(
      isAndroid: Platform.isAndroid,
      isWindows: Platform.isWindows,
      availableProcessors: Platform.numberOfProcessors,
      useExperimentalNnapi: useExperimentalNnapi,
      configuredWorkers: _configuredWorkers,
    );

    final payload = {
      'cmd': 'load',
      'requestId': reqId,
      'epoch': _activeEpoch,
      'engineType': profile.engineType.name,
      'modelDir': modelDir,
      'modelFileName': profile.modelFileName ?? 'model.onnx',
      'voicesFileName': profile.voicesFileName ?? 'voices.bin',
      'tokensFileName': profile.tokensFileName ?? 'tokens.txt',
      'lexiconFileName': profile.lexiconFileName ?? '',
      'useExperimentalNnapi': useExperimentalNnapi,
      'speakerId': profile.speakerId,
      'runSilentWarmup': true,
      'threads': tuning.xnnpackIntraOpNumThreads,
      'ortOptions': tuning.toOrtSessionOptions(),
    };

    if (!slot0.busy) {
      slot0.busy = true;
      slot0.activeRequestId = reqId;
      slot0.sendPort!.send(payload);
    } else {
      _highPriorityQueue.addFirst(
        _QueuedTtsJob(
          requestId: reqId,
          epoch: _activeEpoch,
          priority: TtsJobPriority.instant,
          payload: payload,
          completer: completer,
        ),
      );
      _pumpQueue();
    }

    try {
      final resp = await completer.future.timeout(const Duration(seconds: 45));
      if (resp['nativeUnsupported'] == true) {
        _nativeSupported = false;
        _lastError =
            resp['error'] as String? ??
            'Sherpa-ONNX native library unavailable';
        return false;
      }
      if (resp['ok'] == true) {
        _lastError = null;
        if (resp['reloaded'] == true) _modelLoadCount++;
        if (resp['warmedUp'] == true) {
          _isWarmedUp = true;
          _warmupSynthesisCount++;
        }
        _loadedModelKey = modelKey;
        final usedProvider = resp['provider'] as String?;
        if (usedProvider != null) _activeExecutionProvider = usedProvider;
        return true;
      }
      _lastError = resp['error'] as String? ?? 'Failed to warm Kokoro model';
      return false;
    } catch (e) {
      _lastError = 'Kokoro warmup failed: $e';
      _pendingRequests.remove(reqId);
      return false;
    }
  }

  @override
  Future<SynthesizedAudioResult?> synthesize({
    required VoiceProfile profile,
    required String modelDir,
    required String text,
    required double speed,
    int trailingSilenceMs = 350,
    bool useExperimentalNnapi = false,
    TtsJobPriority priority = TtsJobPriority.instant,
    CancellationToken? cancelToken,
  }) async {
    if (text.trim().isEmpty) return null;
    if (cancelToken?.isCancelled == true) return null;
    final slot0 = await _ensureSlotStarted(0);
    if (slot0 == null || cancelToken?.isCancelled == true) {
      if (cancelToken?.isCancelled != true) {
        _lastError ??= 'Failed to start TTS worker isolate';
      }
      return null;
    }

    final reqId = _nextRequestId++;
    final epoch = _activeEpoch;
    final completer = Completer<Map<String, dynamic>>();
    _pendingRequests[reqId] = completer;

    cancelToken?.addListener(() {
      if (priority == TtsJobPriority.instant &&
          _pendingRequests.containsKey(reqId)) {
        _activeEpoch++;
        for (final s in _slots) {
          s.sendPort?.send({'cmd': 'cancel', 'epoch': _activeEpoch});
        }
      }
      final pending = _pendingRequests.remove(reqId);
      if (pending != null && !pending.isCompleted) {
        pending.complete({'ok': false, 'cancelled': true});
      }
    });

    final tuning = OrtXnnpackTuningConfig.forHardware(
      isAndroid: Platform.isAndroid,
      isWindows: Platform.isWindows,
      availableProcessors: Platform.numberOfProcessors,
      useExperimentalNnapi: useExperimentalNnapi,
      configuredWorkers: _configuredWorkers,
    );
    final desiredProvider = tuning.executionProvider;

    final payload = {
      'cmd': 'synthesize',
      'requestId': reqId,
      'epoch': epoch,
      'engineType': profile.engineType.name,
      'modelDir': modelDir,
      'modelFileName': profile.modelFileName ?? 'model.onnx',
      'voicesFileName': profile.voicesFileName ?? 'voices.bin',
      'tokensFileName': profile.tokensFileName ?? 'tokens.txt',
      'lexiconFileName': profile.lexiconFileName ?? '',
      'useExperimentalNnapi': useExperimentalNnapi,
      'threads': tuning.xnnpackIntraOpNumThreads,
      'ortOptions': tuning.toOrtSessionOptions(),
      'text': text,
      'speakerId': profile.speakerId,
      'speed': speed.clamp(0.5, 2.5),
      'trailingSilenceMs': trailingSilenceMs,
    };

    final job = _QueuedTtsJob(
      requestId: reqId,
      epoch: epoch,
      priority: priority,
      payload: payload,
      completer: completer,
      cancelToken: cancelToken,
    );
    if (priority == TtsJobPriority.instant) {
      _highPriorityQueue.addLast(job);
    } else {
      _backgroundQueue.addLast(job);
    }
    _pumpQueue();

    try {
      final resp = await completer.future.timeout(const Duration(seconds: 60));
      if (cancelToken?.isCancelled == true || resp['cancelled'] == true) {
        return null;
      }
      if (resp['nativeUnsupported'] == true) {
        _nativeSupported = false;
        _lastError =
            resp['error'] as String? ??
            'Sherpa-ONNX native library unavailable';
        return null;
      }
      if (resp['ok'] != true) {
        _lastError =
            resp['error'] as String? ??
            'Kokoro worker returned failure without details';
        return null;
      }

      _lastError = null;
      if (resp['reloaded'] == true) _modelLoadCount++;
      _isWarmedUp = true;
      _loadedModelKey = '${profile.engineType.name}:$modelDir:$desiredProvider';
      final usedProvider = resp['provider'] as String?;
      if (usedProvider != null) _activeExecutionProvider = usedProvider;

      final transferable = resp['wavTransferable'] as TransferableTypedData?;
      if (transferable == null) {
        _lastError = 'Kokoro worker returned empty WAV payload';
        return null;
      }
      final wavBytes = transferable.materialize().asUint8List();
      return SynthesizedAudioResult(
        wavBytes: wavBytes,
        sampleRate: resp['sampleRate'] as int? ?? 24000,
        durationMs: resp['durationMs'] as int? ?? 0,
      );
    } catch (e) {
      _lastError = 'Kokoro synthesis error: $e';
      _pendingRequests.remove(reqId);
      return null;
    }
  }

  @override
  Future<void> dispose() async {
    cancelPending();
    for (final slot in _slots) {
      slot.sendPort?.send({'cmd': 'dispose'});
    }
    await Future<void>.delayed(const Duration(milliseconds: 50));
    for (final slot in _slots) {
      slot.receivePort?.close();
      slot.isolate?.kill(priority: Isolate.immediate);
    }
    _slots.clear();
    _loadedModelKey = null;
    _isWarmedUp = false;
  }

  // ---------------------------------------------------------------------------
  // BACKGROUND WORKER ISOLATE ENTRY POINT
  // ---------------------------------------------------------------------------

  static void _workerEntryPoint(SendPort mainSendPort) {
    final workerReceivePort = ReceivePort();
    mainSendPort.send(workerReceivePort.sendPort);

    bool bindingsInitialized = false;
    bool nativeSupported = true;
    sherpa.OfflineTts? cachedTts;
    String? cachedModelKey;
    String activeProvider = Platform.isAndroid ? 'xnnpack' : 'cpu';
    int latestEpoch = 0;

    bool ensureBindings() {
      if (bindingsInitialized) return nativeSupported;
      bindingsInitialized = true;
      try {
        sherpa.initBindings();
        nativeSupported = true;
        return true;
      } catch (_) {
        nativeSupported = false;
        return false;
      }
    }

    sherpa.OfflineTtsModelConfig buildModelConfig({
      required String engineType,
      required String resolvedModelPath,
      required String resolvedVoicesPath,
      required String resolvedTokensPath,
      required String resolvedLexiconPath,
      required String espeakDir,
      required bool hasEspeak,
      required int threads,
      required String provider,
    }) {
      if (engineType == VoiceEngineType.sherpaKokoro.name) {
        return sherpa.OfflineTtsModelConfig(
          kokoro: sherpa.OfflineTtsKokoroModelConfig(
            model: resolvedModelPath,
            voices: resolvedVoicesPath,
            tokens: resolvedTokensPath,
            dataDir: hasEspeak ? espeakDir : '',
            lexicon: resolvedLexiconPath,
          ),
          numThreads: threads,
          debug: false,
          provider: provider,
        );
      }
      return sherpa.OfflineTtsModelConfig(
        vits: sherpa.OfflineTtsVitsModelConfig(
          model: resolvedModelPath,
          tokens: resolvedTokensPath,
          dataDir: hasEspeak ? espeakDir : '',
        ),
        numThreads: threads,
        debug: false,
        provider: provider,
      );
    }

    ({bool ok, bool reloaded, String provider, String? error})
    ensureModelLoaded(Map<String, dynamic> msg) {
      if (!ensureBindings()) {
        return (
          ok: false,
          reloaded: false,
          provider: activeProvider,
          error: 'nativeUnsupported',
        );
      }
      final engineType = msg['engineType'] as String? ?? 'sherpaKokoro';
      final modelDir = msg['modelDir'] as String? ?? '';
      final useExperimentalNnapi = msg['useExperimentalNnapi'] == true;
      final desiredProvider = resolveExecutionProvider(
        isAndroid: Platform.isAndroid,
        isWindows: Platform.isWindows,
        useExperimentalNnapi: useExperimentalNnapi,
      );
      final key = '$engineType:$modelDir:$desiredProvider';
      if (cachedTts != null && cachedModelKey == key) {
        return (
          ok: true,
          reloaded: false,
          provider: activeProvider,
          error: null,
        );
      }

      cachedTts?.free();
      cachedTts = null;
      cachedModelKey = null;

      try {
        final espeakDir = p.join(modelDir, 'espeak-ng-data');
        final hasEspeak = Directory(espeakDir).existsSync();
        final requestedThreads = msg['threads'] as int?;
        // Per-worker thread budget avoids oversubscription when parallel workers run
        final threads =
            requestedThreads ??
            resolveIntraOpThreads(
              isAndroid: Platform.isAndroid,
              availableProcessors: Platform.numberOfProcessors,
            );

        final modelFileName = msg['modelFileName'] as String? ?? 'model.onnx';
        final resolvedModelPath = _resolveExistingFile(modelDir, [
          modelFileName,
          'model.int8.onnx',
          'kokoro-v1.0.onnx',
          'model.onnx',
        ]);
        final resolvedVoicesPath = _resolveExistingFile(modelDir, [
          msg['voicesFileName'] as String? ?? 'voices.bin',
          'voices-v1.0.bin',
          'voices.bin',
        ]);
        final resolvedTokensPath = _resolveExistingFile(modelDir, [
          msg['tokensFileName'] as String? ?? 'tokens.txt',
          'tokens.txt',
        ]);
        final lexiconName = msg['lexiconFileName'] as String? ?? '';
        final resolvedLexiconPath = lexiconName.isNotEmpty
            ? _resolveExistingFile(modelDir, [lexiconName, 'lexicon-us-en.txt'])
            : '';

        if (!File(resolvedModelPath).existsSync() ||
            File(resolvedModelPath).lengthSync() == 0) {
          return (
            ok: false,
            reloaded: false,
            provider: activeProvider,
            error: 'Missing or empty ONNX model file: $resolvedModelPath',
          );
        }
        if (!File(resolvedTokensPath).existsSync() ||
            File(resolvedTokensPath).lengthSync() == 0) {
          return (
            ok: false,
            reloaded: false,
            provider: activeProvider,
            error: 'Missing or empty tokens file: $resolvedTokensPath',
          );
        }
        if (engineType == VoiceEngineType.sherpaKokoro.name &&
            (!File(resolvedVoicesPath).existsSync() ||
                File(resolvedVoicesPath).lengthSync() == 0)) {
          return (
            ok: false,
            reloaded: false,
            provider: activeProvider,
            error: 'Missing or empty Kokoro voices file: $resolvedVoicesPath',
          );
        }

        final providersToTry = <String>[
          desiredProvider,
          if (Platform.isWindows && desiredProvider == 'directml') 'cuda',
          if (desiredProvider != 'cpu') 'cpu',
        ];
        Object? lastErr;
        for (final candidateProvider in providersToTry) {
          try {
            // When XNNPACK owns threads on Android, avoid ORT spinning / contention
            final effectiveThreads = candidateProvider == 'xnnpack'
                ? threads.clamp(2, 4)
                : threads;
            final modelConfig = buildModelConfig(
              engineType: engineType,
              resolvedModelPath: resolvedModelPath,
              resolvedVoicesPath: resolvedVoicesPath,
              resolvedTokensPath: resolvedTokensPath,
              resolvedLexiconPath: resolvedLexiconPath,
              espeakDir: espeakDir,
              hasEspeak: hasEspeak,
              threads: effectiveThreads,
              provider: candidateProvider,
            );
            cachedTts = sherpa.OfflineTts(
              sherpa.OfflineTtsConfig(model: modelConfig, maxNumSenetences: 1),
            );
            cachedModelKey = key;
            activeProvider = candidateProvider;
            return (
              ok: true,
              reloaded: true,
              provider: candidateProvider,
              error: null,
            );
          } catch (e) {
            lastErr = e;
            cachedTts?.free();
            cachedTts = null;
          }
        }
        return (
          ok: false,
          reloaded: false,
          provider: activeProvider,
          error: lastErr?.toString() ?? 'Failed to initialize OfflineTts',
        );
      } catch (e) {
        cachedTts = null;
        cachedModelKey = null;
        return (
          ok: false,
          reloaded: false,
          provider: activeProvider,
          error: e.toString(),
        );
      }
    }

    workerReceivePort.listen((dynamic rawMsg) {
      if (rawMsg is! Map<String, dynamic>) return;
      final cmd = rawMsg['cmd'] as String?;
      final reqId = rawMsg['requestId'] as int?;
      final epoch = rawMsg['epoch'] as int? ?? 0;

      if (cmd == 'cancel') {
        if (epoch > latestEpoch) latestEpoch = epoch;
        return;
      }

      if (cmd == 'dispose') {
        cachedTts?.free();
        cachedTts = null;
        cachedModelKey = null;
        workerReceivePort.close();
        return;
      }

      if (epoch < latestEpoch) {
        if (reqId != null) {
          mainSendPort.send({
            'requestId': reqId,
            'ok': false,
            'cancelled': true,
          });
        }
        return;
      }

      if (cmd == 'load') {
        final loaded = ensureModelLoaded(rawMsg);
        var warmedUp = false;
        if (loaded.ok &&
            cachedTts != null &&
            rawMsg['runSilentWarmup'] == true) {
          try {
            // Silent 1-word warmup compiles ORT / XNNPACK kernels before any PDF import
            final sid = rawMsg['speakerId'] as int? ?? 3;
            cachedTts!.generate(text: 'Ready.', sid: sid, speed: 1.0);
            warmedUp = true;
          } catch (_) {
            warmedUp = true;
          }
        }
        mainSendPort.send({
          'requestId': reqId,
          'ok': loaded.ok,
          'reloaded': loaded.reloaded,
          'warmedUp': warmedUp,
          'provider': loaded.provider,
          'nativeUnsupported': loaded.error == 'nativeUnsupported',
          'error': loaded.error,
        });
        return;
      }

      if (cmd == 'synthesize') {
        final loaded = ensureModelLoaded(rawMsg);
        if (!loaded.ok || cachedTts == null) {
          mainSendPort.send({
            'requestId': reqId,
            'ok': false,
            'provider': loaded.provider,
            'nativeUnsupported': loaded.error == 'nativeUnsupported',
            'error': loaded.error,
          });
          return;
        }
        try {
          final text = rawMsg['text'] as String? ?? '';
          final sid = rawMsg['speakerId'] as int? ?? 0;
          final speed = (rawMsg['speed'] as num? ?? 1.0).toDouble();
          final silenceMs = rawMsg['trailingSilenceMs'] as int? ?? 350;

          final generated = cachedTts!.generate(
            text: text,
            sid: sid,
            speed: speed.clamp(0.5, 2.5),
          );
          if (generated.samples.isEmpty || generated.sampleRate <= 0) {
            mainSendPort.send({
              'requestId': reqId,
              'ok': false,
              'error': 'Empty audio samples',
            });
            return;
          }
          final durationMs =
              ((generated.samples.length / generated.sampleRate) * 1000)
                  .round() +
              silenceMs;
          final wav = WavEncoder.encodePcm16(
            samples: generated.samples,
            sampleRate: generated.sampleRate,
            trailingSilenceMs: silenceMs,
          );
          mainSendPort.send({
            'requestId': reqId,
            'ok': true,
            'reloaded': loaded.reloaded,
            'provider': loaded.provider,
            'sampleRate': generated.sampleRate,
            'durationMs': durationMs,
            'wavTransferable': TransferableTypedData.fromList([wav]),
          });
        } catch (e) {
          mainSendPort.send({
            'requestId': reqId,
            'ok': false,
            'error': e.toString(),
          });
        }
      }
    });
  }

  static String _resolveExistingFile(String dir, List<String> candidates) {
    for (final name in candidates) {
      if (name.isEmpty) continue;
      final candidate = p.join(dir, name);
      if (File(candidate).existsSync()) return candidate;
    }
    return candidates.isNotEmpty ? p.join(dir, candidates.first) : '';
  }
}
