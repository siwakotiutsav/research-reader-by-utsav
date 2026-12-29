import '../core/models/app_settings.dart';

/// Curated catalog of verified open-license offline speech models compatible
/// with Sherpa-ONNX (Kokoro v1.0 & Piper VITS) plus OS native fallback.
///
/// Kokoro-ONNX (`af_heart`, speakerId 3 in `kokoro-int8-multi-lang-v1_0`) is
/// the default and preferred voice engine. All Kokoro v1.0 voices share a
/// single downloaded bundle and singleton in-memory ONNX session, making
/// voice switching instantaneous without reloading the model.
class VoiceCatalog {
  VoiceCatalog._();

  static const String defaultVoiceId = 'kokoro-af-heart';
  static const String systemDefaultId = 'system-default';

  static const String _kokoroV1Url =
      'https://github.com/k2-fsa/sherpa-onnx/releases/download/tts-models/kokoro-int8-multi-lang-v1_0.tar.bz2';
  static const String _kokoroV1Folder = 'kokoro-int8-multi-lang-v1_0';
  static const String _kokoroV1Model = 'model.int8.onnx';
  static const String _kokoroV1Voices = 'voices.bin';
  static const String _kokoroV1Tokens = 'tokens.txt';
  static const String _kokoroV1Lexicon = 'lexicon-us-en.txt';

  static const List<VoiceProfile> profiles = [
    // Default preferred voice: Kokoro-ONNX v1.0 af_heart (Apache 2.0)
    VoiceProfile(
      id: defaultVoiceId,
      voiceCode: 'af_heart',
      displayName: 'Heart · af_heart (Kokoro v1.0 · Default)',
      subtitle:
          'Preferred studio-grade academic narrator · Warm, fluent prosody',
      engineType: VoiceEngineType.sherpaKokoro,
      language: 'en-US',
      license: 'Apache 2.0 (Kokoro-82M v1.0)',
      downloadSizeMb: 114.0,
      speakerId: 3,
      downloadUrl: _kokoroV1Url,
      archiveFolderName: _kokoroV1Folder,
      modelFileName: _kokoroV1Model,
      voicesFileName: _kokoroV1Voices,
      tokensFileName: _kokoroV1Tokens,
      lexiconFileName: _kokoroV1Lexicon,
    ),
    VoiceProfile(
      id: 'kokoro-af-bella',
      voiceCode: 'af_bella',
      displayName: 'Bella · af_bella (Kokoro v1.0 · US Female)',
      subtitle: 'Crisp, articulate research narrator (shared Kokoro v1.0 pack)',
      engineType: VoiceEngineType.sherpaKokoro,
      language: 'en-US',
      license: 'Apache 2.0 (Kokoro-82M v1.0)',
      downloadSizeMb: 114.0,
      speakerId: 2,
      downloadUrl: _kokoroV1Url,
      archiveFolderName: _kokoroV1Folder,
      modelFileName: _kokoroV1Model,
      voicesFileName: _kokoroV1Voices,
      tokensFileName: _kokoroV1Tokens,
      lexiconFileName: _kokoroV1Lexicon,
    ),
    VoiceProfile(
      id: 'kokoro-am-michael',
      voiceCode: 'am_michael',
      displayName: 'Michael · am_michael (Kokoro v1.0 · US Male)',
      subtitle: 'Calm, authoritative male narrator (shared Kokoro v1.0 pack)',
      engineType: VoiceEngineType.sherpaKokoro,
      language: 'en-US',
      license: 'Apache 2.0 (Kokoro-82M v1.0)',
      downloadSizeMb: 114.0,
      speakerId: 16,
      downloadUrl: _kokoroV1Url,
      archiveFolderName: _kokoroV1Folder,
      modelFileName: _kokoroV1Model,
      voicesFileName: _kokoroV1Voices,
      tokensFileName: _kokoroV1Tokens,
      lexiconFileName: _kokoroV1Lexicon,
    ),
    VoiceProfile(
      id: 'kokoro-bf-emma',
      voiceCode: 'bf_emma',
      displayName: 'Emma · bf_emma (Kokoro v1.0 · UK Female)',
      subtitle: 'Expressive British academic voice (shared Kokoro v1.0 pack)',
      engineType: VoiceEngineType.sherpaKokoro,
      language: 'en-GB',
      license: 'Apache 2.0 (Kokoro-82M v1.0)',
      downloadSizeMb: 114.0,
      speakerId: 21,
      downloadUrl: _kokoroV1Url,
      archiveFolderName: _kokoroV1Folder,
      modelFileName: _kokoroV1Model,
      voicesFileName: _kokoroV1Voices,
      tokensFileName: _kokoroV1Tokens,
      lexiconFileName: _kokoroV1Lexicon,
    ),
    VoiceProfile(
      id: 'kokoro-bm-george',
      voiceCode: 'bm_george',
      displayName: 'George · bm_george (Kokoro v1.0 · UK Male)',
      subtitle: 'Classic scholarly British baritone (shared Kokoro v1.0 pack)',
      engineType: VoiceEngineType.sherpaKokoro,
      language: 'en-GB',
      license: 'Apache 2.0 (Kokoro-82M v1.0)',
      downloadSizeMb: 114.0,
      speakerId: 26,
      downloadUrl: _kokoroV1Url,
      archiveFolderName: _kokoroV1Folder,
      modelFileName: _kokoroV1Model,
      voicesFileName: _kokoroV1Voices,
      tokensFileName: _kokoroV1Tokens,
      lexiconFileName: _kokoroV1Lexicon,
    ),
    // Piper VITS — Lightweight CPU alternative (MIT)
    VoiceProfile(
      id: 'piper-en-us-lessac-medium',
      voiceCode: 'lessac',
      displayName: 'Lessac (Piper Neural · US)',
      subtitle: 'Lightweight, fast American CPU narrator',
      engineType: VoiceEngineType.sherpaPiper,
      language: 'en-US',
      license: 'MIT (Piper / Rhasspy)',
      downloadSizeMb: 64.0,
      speakerId: 0,
      downloadUrl: 'https://github.com/k2-fsa/sherpa-onnx/releases/download/tts-models/vits-piper-en_US-lessac-medium.tar.bz2',
      archiveFolderName: 'vits-piper-en_US-lessac-medium',
      modelFileName: 'en_US-lessac-medium.onnx',
      tokensFileName: 'tokens.txt',
    ),
    VoiceProfile(
      id: 'piper-en-us-ryan-medium',
      voiceCode: 'ryan',
      displayName: 'Ryan (Piper Neural · US Male)',
      subtitle: 'Warm baritone for low-RAM devices',
      engineType: VoiceEngineType.sherpaPiper,
      language: 'en-US',
      license: 'MIT (Piper / Rhasspy)',
      downloadSizeMb: 64.0,
      speakerId: 0,
      downloadUrl: 'https://github.com/k2-fsa/sherpa-onnx/releases/download/tts-models/vits-piper-en_US-ryan-medium.tar.bz2',
      archiveFolderName: 'vits-piper-en_US-ryan-medium',
      modelFileName: 'en_US-ryan-medium.onnx',
      tokensFileName: 'tokens.txt',
    ),
    // OS Native instant fallback
    VoiceProfile(
      id: systemDefaultId,
      voiceCode: 'system',
      displayName: 'System Offline Voice (Fallback)',
      subtitle: 'Built-in OS speech synthesizer (instant, zero download)',
      engineType: VoiceEngineType.systemNative,
      language: 'English',
      license: 'Operating System Built-in',
      downloadSizeMb: 0,
      isInstalled: true,
    ),
  ];

  static VoiceProfile get defaultKokoroProfile => profiles.first;

  static VoiceProfile findById(String id) {
    return profiles.firstWhere((p) => p.id == id, orElse: () => profiles.first);
  }
}
