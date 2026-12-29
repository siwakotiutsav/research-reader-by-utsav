import 'dart:async';
import 'dart:io';
import 'dart:isolate';

import 'package:path/path.dart' as p;
import 'package:sherpa_onnx/sherpa_onnx.dart' as sherpa;

import '../core/models/app_settings.dart';
import '../core/utils/cancellation_token.dart';
import '../core/utils/hash_utils.dart';
import 'sherpa_onnx_engine.dart';

/// Abstract backend interface for off-main-thread neural TTS synthesis.
/// Allows singleton Isolate execution in production and deterministic mocks in tests.
abstract class NeuralTtsBackend {
  bool get isNativeSupported;
  String? get loadedModelKey;
  int get modelLoadCount;
  String get activeExecutionProvider;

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
    CancellationToken? cancelToken,
  });

  /// Immediately invalidates any queued or in-flight synthesis work.
  void cancelPending();

  Future<void> dispose();
}

/// Persistent singleton background Isolate that owns Sherpa-ONNX FFI bindings
/// and caches loaded ONNX models in memory so:
/// 1. Heavy ONNX model loading & inference NEVER touch the Flutter UI thread.
/// 2. Switching between Kokoro voices (e.g. af_heart <-> am_michael) reuses the
///    cached singleton model with 0 ms reload time.
/// 3. Cancellation immediately drops stale/superseded jobs so Stop/Skip/Voice
///    Switch stays snappy and never freezes the app.
class TtsWorkerIsolate implements NeuralTtsBackend {
  TtsWorkerIsolate._();

  static final TtsWorkerIsolate instance = TtsWorkerIsolate._();

  Isolate? _isolate;
  SendPort? _workerSendPort;
  ReceivePort? _mainReceivePort;
  Completer<void>? _startingCompleter;

  bool _nativeSupported = true;
  String? _loadedModelKey;
  int _modelLoadCount = 0;
  String _activeExecutionProvider = Platform.isAndroid ? 'xnnpack' : 'cpu';
  int _nextRequestId = 1;
  int _activeEpoch = 0;

  final Map<int, Completer<Map<String, dynamic>>> _pendingRequests = {};

  @override
  bool get isNativeSupported => _nativeSupported;

  @override
  String? get loadedModelKey => _loadedModelKey;

  @override
  int get modelLoadCount => _modelLoadCount;

  @override
  String get activeExecutionProvider => _activeExecutionProvider;

  /// Resolves the preferred ONNX execution provider for the current platform.
  /// Android uses INT8 Kokoro + XNNPACK by default (opt-in NNAPI only when
  /// explicitly enabled by the user in Settings); Desktop uses CPU.
  static String resolveExecutionProvider({
    required bool isAndroid,
    required bool useExperimentalNnapi,
  }) {
    if (!isAndroid) return 'cpu';
    return useExperimentalNnapi ? 'nnapi' : 'xnnpack';
  }

  /// Tunes thread count to Android performance cores without oversubscribing
  /// efficiency cores (which avoids spin-wait power/latency spikes).
  static int resolveIntraOpThreads({
    required bool isAndroid,
    required int availableProcessors,
  }) {
    if (isAndroid) {
      return (availableProcessors ~/ 2).clamp(2, 4);
    }
    return availableProcessors.clamp(1, 4);
  }

  Future<bool> _ensureWorkerStarted() async {
    if (_workerSendPort != null) return _nativeSupported;
    if (_startingCompleter != null) {
      await _startingCompleter!.future;
      return _nativeSupported && _workerSendPort != null;
    }

    _startingCompleter = Completer<void>();
    try {
      _mainReceivePort = ReceivePort();
      final handshakeCompleter = Completer<SendPort>();

      _mainReceivePort!.listen((dynamic message) {
        if (message is SendPort) {
          if (!handshakeCompleter.isCompleted) {
            handshakeCompleter.complete(message);
          }
          return;
        }
        if (message is Map<String, dynamic>) {
          final reqId = message['requestId'] as int?;
          if (reqId != null) {
            final completer = _pendingRequests.remove(reqId);
            if (completer != null && !completer.isCompleted) {
              completer.complete(message);
            }
          }
        }
      });

      _isolate = await Isolate.spawn<SendPort>(
        _workerEntryPoint,
        _mainReceivePort!.sendPort,
        debugName: 'ResearchReaderTtsWorker',
      );
      _workerSendPort = await handshakeCompleter.future.timeout(
        const Duration(seconds: 10),
      );
      _startingCompleter!.complete();
      return true;
    } catch (_) {
      _nativeSupported = false;
      if (!_startingCompleter!.isCompleted) {
        _startingCompleter!.complete();
      }
      return false;
    } finally {
      _startingCompleter = null;
    }
  }

  @override
  void cancelPending() {
    _activeEpoch++;
    _workerSendPort?.send({'cmd': 'cancel', 'epoch': _activeEpoch});
    final pending = Map<int, Completer<Map<String, dynamic>>>.from(
      _pendingRequests,
    );
    _pendingRequests.clear();
    for (final c in pending.values) {
      if (!c.isCompleted) {
        c.complete({'ok': false, 'cancelled': true});
      }
    }
  }

  @override
  Future<bool> prewarmModel({
    required VoiceProfile profile,
    required String modelDir,
    bool useExperimentalNnapi = false,
  }) async {
    if (profile.engineType == VoiceEngineType.systemNative) return false;
    if (!await _ensureWorkerStarted()) return false;

    final desiredProvider = resolveExecutionProvider(
      isAndroid: Platform.isAndroid,
      useExperimentalNnapi: useExperimentalNnapi,
    );
    final modelKey = '${profile.engineType.name}:$modelDir:$desiredProvider';
    if (_loadedModelKey == modelKey) return true;

    final reqId = _nextRequestId++;
    final completer = Completer<Map<String, dynamic>>();
    _pendingRequests[reqId] = completer;

    _workerSendPort!.send({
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
    });

    try {
      final resp = await completer.future.timeout(const Duration(seconds: 45));
      if (resp['nativeUnsupported'] == true) {
        _nativeSupported = false;
        return false;
      }
      if (resp['ok'] == true) {
        if (resp['reloaded'] == true) _modelLoadCount++;
        _loadedModelKey = modelKey;
        final usedProvider = resp['provider'] as String?;
        if (usedProvider != null) _activeExecutionProvider = usedProvider;
        return true;
      }
      return false;
    } catch (_) {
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
    CancellationToken? cancelToken,
  }) async {
    if (text.trim().isEmpty) return null;
    if (cancelToken?.isCancelled == true) return null;
    if (!await _ensureWorkerStarted()) return null;
    if (cancelToken?.isCancelled == true) return null;

    final reqId = _nextRequestId++;
    final epoch = _activeEpoch;
    final completer = Completer<Map<String, dynamic>>();
    _pendingRequests[reqId] = completer;

    cancelToken?.addListener(() {
      _workerSendPort?.send({'cmd': 'cancel', 'epoch': ++_activeEpoch});
      final pending = _pendingRequests.remove(reqId);
      if (pending != null && !pending.isCompleted) {
        pending.complete({'ok': false, 'cancelled': true});
      }
    });

    final desiredProvider = resolveExecutionProvider(
      isAndroid: Platform.isAndroid,
      useExperimentalNnapi: useExperimentalNnapi,
    );

    _workerSendPort!.send({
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
      'text': text,
      'speakerId': profile.speakerId,
      'speed': speed.clamp(0.5, 2.5),
      'trailingSilenceMs': trailingSilenceMs,
    });

    try {
      final resp = await completer.future.timeout(const Duration(seconds: 60));
      if (cancelToken?.isCancelled == true || resp['cancelled'] == true) {
        return null;
      }
      if (resp['nativeUnsupported'] == true) {
        _nativeSupported = false;
        return null;
      }
      if (resp['ok'] != true) return null;

      if (resp['reloaded'] == true) _modelLoadCount++;
      _loadedModelKey = '${profile.engineType.name}:$modelDir:$desiredProvider';
      final usedProvider = resp['provider'] as String?;
      if (usedProvider != null) _activeExecutionProvider = usedProvider;

      final transferable = resp['wavTransferable'] as TransferableTypedData?;
      if (transferable == null) return null;
      final wavBytes = transferable.materialize().asUint8List();
      return SynthesizedAudioResult(
        wavBytes: wavBytes,
        sampleRate: resp['sampleRate'] as int? ?? 24000,
        durationMs: resp['durationMs'] as int? ?? 0,
      );
    } catch (_) {
      _pendingRequests.remove(reqId);
      return null;
    }
  }

  @override
  Future<void> dispose() async {
    cancelPending();
    _workerSendPort?.send({'cmd': 'dispose'});
    await Future<void>.delayed(const Duration(milliseconds: 50));
    _mainReceivePort?.close();
    _isolate?.kill(priority: Isolate.immediate);
    _isolate = null;
    _workerSendPort = null;
    _mainReceivePort = null;
    _loadedModelKey = null;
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
        final threads = resolveIntraOpThreads(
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

        // Try desired provider (Android: XNNPACK by default or opt-in NNAPI),
        // then cleanly fall back to CPU if the runtime lacks that provider.
        final providersToTry = <String>[
          desiredProvider,
          if (desiredProvider != 'cpu') 'cpu',
        ];
        Object? lastErr;
        for (final candidateProvider in providersToTry) {
          try {
            final modelConfig = buildModelConfig(
              engineType: engineType,
              resolvedModelPath: resolvedModelPath,
              resolvedVoicesPath: resolvedVoicesPath,
              resolvedTokensPath: resolvedTokensPath,
              resolvedLexiconPath: resolvedLexiconPath,
              espeakDir: espeakDir,
              hasEspeak: hasEspeak,
              threads: threads,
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

      // Discard stale jobs superseded by a newer cancel/voice-switch epoch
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
        mainSendPort.send({
          'requestId': reqId,
          'ok': loaded.ok,
          'reloaded': loaded.reloaded,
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
