import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_tts/flutter_tts.dart';

/// Instant zero-download offline speech engine backed by native OS TTS
/// (Windows SAPI, macOS AVSpeechSynthesizer, Android TextToSpeech).
class NativeOfflineTtsEngine {
  NativeOfflineTtsEngine();

  FlutterTts? _flutterTts;
  bool _initialized = false;
  VoidCallback? _onComplete;
  VoidCallback? _onError;

  bool get isPlatformSupported =>
      !kIsWeb && (Platform.isWindows || Platform.isMacOS || Platform.isAndroid);

  Future<void> initialize({
    VoidCallback? onComplete,
    VoidCallback? onError,
  }) async {
    _onComplete = onComplete;
    _onError = onError;
    if (_initialized || !isPlatformSupported) return;

    try {
      final tts = FlutterTts();
      await tts.setLanguage('en-US');
      await tts.awaitSpeakCompletion(false);
      tts.setCompletionHandler(() {
        _onComplete?.call();
      });
      tts.setErrorHandler((_) {
        _onError?.call();
      });
      _flutterTts = tts;
      _initialized = true;
    } catch (_) {
      _flutterTts = null;
    }
  }

  Future<bool> speak({
    required String text,
    required double speed,
    required double volume,
  }) async {
    if (!isPlatformSupported) return false;
    await initialize(onComplete: _onComplete, onError: _onError);
    final tts = _flutterTts;
    if (tts == null) return false;

    try {
      // flutter_tts rate is ~0.5 on Android/iOS for 1.0x normal speech
      final mappedRate = Platform.isAndroid
          ? (speed * 0.52).clamp(0.2, 1.0)
          : speed.clamp(0.5, 2.0);
      await tts.setSpeechRate(mappedRate);
      await tts.setVolume(volume.clamp(0.0, 1.0));
      await tts.speak(text);
      return true;
    } catch (_) {
      return false;
    }
  }

  Future<void> stop() async {
    try {
      await _flutterTts?.stop();
    } catch (_) {}
  }

  Future<void> pause() async {
    try {
      await _flutterTts?.pause();
    } catch (_) {
      await stop();
    }
  }

  Future<void> dispose() async {
    await stop();
  }
}
