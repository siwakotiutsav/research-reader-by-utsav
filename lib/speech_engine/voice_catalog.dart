import '../core/models/app_settings.dart';

/// Curated catalog of verified open-license offline speech models compatible
/// with Sherpa-ONNX (Kokoro & Piper VITS) plus the zero-download OS native voice.
class VoiceCatalog {
  VoiceCatalog._();

  static const String systemDefaultId = 'system-default';

  static const List<VoiceProfile> profiles = [
    VoiceProfile(
      id: systemDefaultId,
      displayName: 'System Offline Voice',
      subtitle: 'Built-in OS speech synthesizer (instant, zero download)',
      engineType: VoiceEngineType.systemNative,
      language: 'English',
      license: 'Operating System Built-in',
      downloadSizeMb: 0,
      isInstalled: true,
    ),
    // Piper VITS — Fast, lightweight, natural CPU voices (MIT / CC0)
    VoiceProfile(
      id: 'piper-en-us-lessac-medium',
      displayName: 'Lessac (Piper Neural · US)',
      subtitle: 'Crisp, balanced American academic narrator · Fast on CPU',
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
      displayName: 'Ryan (Piper Neural · US Male)',
      subtitle: 'Warm, authoritative baritone for long technical papers',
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
    VoiceProfile(
      id: 'piper-en-gb-alba-medium',
      displayName: 'Alba (Piper Neural · UK)',
      subtitle: 'Clear British English voice · Low memory footprint',
      engineType: VoiceEngineType.sherpaPiper,
      language: 'en-GB',
      license: 'MIT (Piper / Rhasspy)',
      downloadSizeMb: 64.0,
      speakerId: 0,
      downloadUrl: 'https://github.com/k2-fsa/sherpa-onnx/releases/download/tts-models/vits-piper-en_GB-alba-medium.tar.bz2',
      archiveFolderName: 'vits-piper-en_GB-alba-medium',
      modelFileName: 'en_GB-alba-medium.onnx',
      tokensFileName: 'tokens.txt',
    ),
    // Kokoro-82M — Expressive studio-grade audiobook neural TTS (Apache 2.0)
    VoiceProfile(
      id: 'kokoro-en-heart',
      displayName: 'Heart (Kokoro-82M · US Female)',
      subtitle: 'Studio-quality audiobook narration · Natural prosody',
      engineType: VoiceEngineType.sherpaKokoro,
      language: 'en-US',
      license: 'Apache 2.0 (Kokoro-82M)',
      downloadSizeMb: 120.0,
      speakerId: 0,
      downloadUrl: 'https://github.com/k2-fsa/sherpa-onnx/releases/download/tts-models/kokoro-en-v0_19.tar.bz2',
      archiveFolderName: 'kokoro-en-v0_19',
      modelFileName: 'model.onnx',
      voicesFileName: 'voices.bin',
      tokensFileName: 'tokens.txt',
    ),
    VoiceProfile(
      id: 'kokoro-en-michael',
      displayName: 'Michael (Kokoro-82M · US Male)',
      subtitle:
          'Rich, natural male academic audiobook voice (shared Kokoro pack)',
      engineType: VoiceEngineType.sherpaKokoro,
      language: 'en-US',
      license: 'Apache 2.0 (Kokoro-82M)',
      downloadSizeMb: 120.0,
      speakerId: 6,
      downloadUrl: 'https://github.com/k2-fsa/sherpa-onnx/releases/download/tts-models/kokoro-en-v0_19.tar.bz2',
      archiveFolderName: 'kokoro-en-v0_19',
      modelFileName: 'model.onnx',
      voicesFileName: 'voices.bin',
      tokensFileName: 'tokens.txt',
    ),
    VoiceProfile(
      id: 'kokoro-en-emma',
      displayName: 'Emma (Kokoro-82M · UK Female)',
      subtitle: 'Expressive British studio narrator (shared Kokoro pack)',
      engineType: VoiceEngineType.sherpaKokoro,
      language: 'en-GB',
      license: 'Apache 2.0 (Kokoro-82M)',
      downloadSizeMb: 120.0,
      speakerId: 8,
      downloadUrl: 'https://github.com/k2-fsa/sherpa-onnx/releases/download/tts-models/kokoro-en-v0_19.tar.bz2',
      archiveFolderName: 'kokoro-en-v0_19',
      modelFileName: 'model.onnx',
      voicesFileName: 'voices.bin',
      tokensFileName: 'tokens.txt',
    ),
  ];

  static VoiceProfile findById(String id) {
    return profiles.firstWhere((p) => p.id == id, orElse: () => profiles.first);
  }
}
