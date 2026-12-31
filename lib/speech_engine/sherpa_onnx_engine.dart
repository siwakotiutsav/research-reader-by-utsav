import 'dart:io';
import 'dart:typed_data';

import 'package:path/path.dart' as p;
import 'package:sherpa_onnx/sherpa_onnx.dart' as sherpa;

import '../core/models/app_settings.dart';
import '../core/utils/hash_utils.dart';

class SynthesizedAudioResult {
  const SynthesizedAudioResult({
    required this.wavBytes,
    required this.sampleRate,
    required this.durationMs,
  });

  final Uint8List wavBytes;
  final int sampleRate;
  final int durationMs;
}

/// Offline neural speech synthesis engine backed by Sherpa-ONNX (Kokoro-82M
/// and Piper VITS). Safely handles native library loading failures (for example
/// on architectures where a prebuilt ONNX DLL is absent) without crashing.
class SherpaOnnxTtsEngine {
  sherpa.OfflineTts? _tts;
  String? _loadedFolderKey;
  bool _bindingsInitialized = false;
  bool _nativeSupported = true;
  String? _lastInitError;

  bool get isNativeSupported => _nativeSupported;
  String? get lastInitError => _lastInitError;

  bool ensureBindings() {
    if (_bindingsInitialized) return _nativeSupported;
    _bindingsInitialized = true;
    try {
      sherpa.initBindings();
      _nativeSupported = true;
      return true;
    } catch (e) {
      _nativeSupported = false;
      _lastInitError = e.toString();
      return false;
    }
  }

  Future<bool> loadModel({
    required VoiceProfile profile,
    required String modelDir,
  }) async {
    if (!ensureBindings()) return false;
    final key = '${profile.engineType.name}:$modelDir';
    if (_tts != null && _loadedFolderKey == key) {
      return true;
    }

    dispose();

    final espeakDir = p.join(modelDir, 'espeak-ng-data');
    final hasEspeak = await Directory(espeakDir).exists();
    final threads = Platform.numberOfProcessors.clamp(1, 4);

    String resolveCandidate(List<String> names) {
      for (final name in names) {
        if (name.isEmpty) continue;
        final full = p.join(modelDir, name);
        final f = File(full);
        if (f.existsSync() && f.lengthSync() > 0) return full;
      }
      return '';
    }

    final resolvedModel = resolveCandidate([
      if (profile.modelFileName != null) profile.modelFileName!,
      'model.int8.onnx',
      'kokoro-v1.0.onnx',
      'model.onnx',
    ]);
    final resolvedTokens = resolveCandidate([
      if (profile.tokensFileName != null) profile.tokensFileName!,
      'tokens.txt',
    ]);
    if (resolvedModel.isEmpty || resolvedTokens.isEmpty) {
      _lastInitError =
          'Missing or empty ONNX model/tokens in $modelDir (model=${resolvedModel.isNotEmpty}, tokens=${resolvedTokens.isNotEmpty})';
      return false;
    }

    sherpa.OfflineTtsModelConfig modelConfig;
    if (profile.engineType == VoiceEngineType.sherpaKokoro) {
      final resolvedVoices = resolveCandidate([
        if (profile.voicesFileName != null) profile.voicesFileName!,
        'voices-v1.0.bin',
        'voices.bin',
      ]);
      if (resolvedVoices.isEmpty) {
        _lastInitError = 'Missing or empty Kokoro voices.bin in $modelDir';
        return false;
      }
      final lexiconPath = profile.lexiconFileName != null
          ? p.join(modelDir, profile.lexiconFileName!)
          : '';
      modelConfig = sherpa.OfflineTtsModelConfig(
        kokoro: sherpa.OfflineTtsKokoroModelConfig(
          model: resolvedModel,
          voices: resolvedVoices,
          tokens: resolvedTokens,
          dataDir: hasEspeak ? espeakDir : '',
          lexicon: lexiconPath.isNotEmpty && File(lexiconPath).existsSync()
              ? lexiconPath
              : '',
        ),
        numThreads: threads,
        debug: false,
        provider: 'cpu',
      );
    } else {
      modelConfig = sherpa.OfflineTtsModelConfig(
        vits: sherpa.OfflineTtsVitsModelConfig(
          model: resolvedModel,
          tokens: resolvedTokens,
          dataDir: hasEspeak ? espeakDir : '',
        ),
        numThreads: threads,
        debug: false,
        provider: 'cpu',
      );
    }

    try {
      _tts = sherpa.OfflineTts(
        sherpa.OfflineTtsConfig(model: modelConfig, maxNumSenetences: 1),
      );
      _loadedFolderKey = key;
      _lastInitError = null;
      return true;
    } catch (e) {
      _lastInitError = e.toString();
      _tts = null;
      _loadedFolderKey = null;
      return false;
    }
  }

  SynthesizedAudioResult? synthesize({
    required String text,
    required int speakerId,
    required double speed,
    int trailingSilenceMs = 450,
  }) {
    final tts = _tts;
    if (tts == null || text.trim().isEmpty) return null;

    final generated = tts.generate(
      text: text,
      sid: speakerId,
      speed: speed.clamp(0.5, 2.5),
    );
    if (generated.samples.isEmpty || generated.sampleRate <= 0) {
      return null;
    }

    final durationMs =
        ((generated.samples.length / generated.sampleRate) * 1000).round() +
        trailingSilenceMs;
    final wav = WavEncoder.encodePcm16(
      samples: generated.samples,
      sampleRate: generated.sampleRate,
      trailingSilenceMs: trailingSilenceMs,
    );

    return SynthesizedAudioResult(
      wavBytes: wav,
      sampleRate: generated.sampleRate,
      durationMs: durationMs,
    );
  }

  void dispose() {
    _tts?.free();
    _tts = null;
    _loadedFolderKey = null;
  }
}
