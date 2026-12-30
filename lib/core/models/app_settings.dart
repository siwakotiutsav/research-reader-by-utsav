import 'package:material_ui/material_ui.dart';

import '../../design_system/color_palettes.dart';
import '../constants/app_constants.dart';
import 'reading_rules.dart';

enum EquationReadingMode { skip, announce, readSimple, explain }

enum ReadingMode {
  fullPaper,
  abstractOnly,
  selectedSections,
  readFromHere,
  continueReading,
}

class NarrationSettings {
  const NarrationSettings({
    this.researchPaperMode = true,
    this.skipCitations = true,
    this.skipReferencesSection = true,
    this.skipTrailingBoilerplateSections = true,
    this.skipFigureCaptions = false,
    this.skipTables = false,
    this.skipFootnotes = true,
    this.skipHeadersFooters = true,
    this.summarizeFiguresAndTables = true,
    this.enableAiSmartReading = false,
    this.ollamaBaseUrl = AppConstants.defaultOllamaBaseUrl,
    this.ollamaModel = AppConstants.recommendedQwenModel,
    this.androidLanOllamaUrl = '',
    this.androidExperimentalNnapi = false,
    this.smartPreparation = true,
    this.downloadFullAudioForOffline = false,
    this.parallelSynthesisWorkers = 0,
    this.useAdvancedDesktopLayout = false,
    this.equationMode = EquationReadingMode.explain,
    this.sentencePauseMs = 240,
    this.paragraphPauseMs = 560,
    this.sectionPauseMs = 880,
    this.selectedVoiceId = 'kokoro-af-heart',
    this.playbackSpeed = 1.0,
    this.volume = 1.0,
    this.customPronunciations = const {},
    this.listeningMode = ListeningMode.full,
    this.readingRules = const ReadingRules(),
  });

  /// Dedicated Research Paper Mode: Chunk 0 is strictly
  /// "`<Title>`. By `<First Author>` et al." (omitting "et al." if single author),
  /// then jumps directly to Abstract / Introduction, hard-dropping all front-matter clutter.
  final bool researchPaperMode;
  final bool skipCitations;
  final bool skipReferencesSection;

  /// Skips Acknowledgments, Funding, Conflict of Interest, and Appendix by default.
  final bool skipTrailingBoilerplateSections;
  final bool skipFigureCaptions;
  final bool skipTables;
  final bool skipFootnotes;
  final bool skipHeadersFooters;

  /// Detects figures/tables, highlights their bounding boxes, skips raw table
  /// cells, and speaks a concise AI or caption summary.
  final bool summarizeFiguresAndTables;

  /// Enables platform-aware Smart Narration AI (Desktop: Ollama Qwen3;
  /// Android: ML Kit GenAI AICore / Gemini Nano -> Optional LAN Ollama).
  final bool enableAiSmartReading;
  final String ollamaBaseUrl;
  final String ollamaModel;

  /// Optional LAN Ollama URL (e.g. `http://192.168.1.50:11434`) for Android
  /// devices to connect to a desktop running Ollama over Wi-Fi.
  final String androidLanOllamaUrl;

  /// Opt-in experimental NNAPI/GPU execution provider on Android (default OFF;
  /// Android defaults to INT8 Kokoro + XNNPACK tuned to performance cores).
  final bool androidExperimentalNnapi;

  /// Build a bounded opening reserve while the user reads.
  final bool smartPreparation;
  final bool downloadFullAudioForOffline;

  /// Tunable parallel chunk synthesis workers (0 = auto: 2-4 Desktop, 1-2 Mobile).
  final int parallelSynthesisWorkers;

  /// Optional Desktop-only Advanced Layout Engine toggle (PyMuPDF 2.0 GNN /
  /// Marker / MinerU when installed locally for heavy scanned PDFs / complex tables).
  final bool useAdvancedDesktopLayout;

  final EquationReadingMode equationMode;
  final int sentencePauseMs;
  final int paragraphPauseMs;
  final int sectionPauseMs;
  final String selectedVoiceId;
  final double playbackSpeed;
  final double volume;
  final Map<String, String> customPronunciations;
  final ListeningMode listeningMode;
  final ReadingRules readingRules;

  NarrationSettings copyWith({
    bool? researchPaperMode,
    bool? skipCitations,
    bool? skipReferencesSection,
    bool? skipTrailingBoilerplateSections,
    bool? skipFigureCaptions,
    bool? skipTables,
    bool? skipFootnotes,
    bool? skipHeadersFooters,
    bool? summarizeFiguresAndTables,
    bool? enableAiSmartReading,
    String? ollamaBaseUrl,
    String? ollamaModel,
    String? androidLanOllamaUrl,
    bool? androidExperimentalNnapi,
    bool? smartPreparation,
    bool? downloadFullAudioForOffline,
    int? parallelSynthesisWorkers,
    bool? useAdvancedDesktopLayout,
    EquationReadingMode? equationMode,
    int? sentencePauseMs,
    int? paragraphPauseMs,
    int? sectionPauseMs,
    String? selectedVoiceId,
    double? playbackSpeed,
    double? volume,
    Map<String, String>? customPronunciations,
    ListeningMode? listeningMode,
    ReadingRules? readingRules,
  }) {
    return NarrationSettings(
      researchPaperMode: researchPaperMode ?? this.researchPaperMode,
      skipCitations: skipCitations ?? this.skipCitations,
      skipReferencesSection:
          skipReferencesSection ?? this.skipReferencesSection,
      skipTrailingBoilerplateSections:
          skipTrailingBoilerplateSections ??
          this.skipTrailingBoilerplateSections,
      skipFigureCaptions: skipFigureCaptions ?? this.skipFigureCaptions,
      skipTables: skipTables ?? this.skipTables,
      skipFootnotes: skipFootnotes ?? this.skipFootnotes,
      skipHeadersFooters: skipHeadersFooters ?? this.skipHeadersFooters,
      summarizeFiguresAndTables:
          summarizeFiguresAndTables ?? this.summarizeFiguresAndTables,
      enableAiSmartReading: enableAiSmartReading ?? this.enableAiSmartReading,
      ollamaBaseUrl: ollamaBaseUrl ?? this.ollamaBaseUrl,
      ollamaModel: ollamaModel ?? this.ollamaModel,
      androidLanOllamaUrl: androidLanOllamaUrl ?? this.androidLanOllamaUrl,
      androidExperimentalNnapi:
          androidExperimentalNnapi ?? this.androidExperimentalNnapi,
      smartPreparation: smartPreparation ?? this.smartPreparation,
      downloadFullAudioForOffline:
          downloadFullAudioForOffline ?? this.downloadFullAudioForOffline,
      parallelSynthesisWorkers:
          parallelSynthesisWorkers ?? this.parallelSynthesisWorkers,
      useAdvancedDesktopLayout:
          useAdvancedDesktopLayout ?? this.useAdvancedDesktopLayout,
      equationMode: equationMode ?? this.equationMode,
      sentencePauseMs: sentencePauseMs ?? this.sentencePauseMs,
      paragraphPauseMs: paragraphPauseMs ?? this.paragraphPauseMs,
      sectionPauseMs: sectionPauseMs ?? this.sectionPauseMs,
      selectedVoiceId: selectedVoiceId ?? this.selectedVoiceId,
      playbackSpeed: playbackSpeed ?? this.playbackSpeed,
      volume: volume ?? this.volume,
      customPronunciations: customPronunciations ?? this.customPronunciations,
      listeningMode: listeningMode ?? this.listeningMode,
      readingRules: readingRules ?? this.readingRules,
    );
  }

  Map<String, dynamic> toJson() => {
    'researchPaperMode': researchPaperMode,
    'skipCitations': skipCitations,
    'skipReferencesSection': skipReferencesSection,
    'skipTrailingBoilerplateSections': skipTrailingBoilerplateSections,
    'paperAware': true,
    'skipFigureCaptions': skipFigureCaptions,
    'skipTables': skipTables,
    'skipFootnotes': skipFootnotes,
    'skipHeadersFooters': skipHeadersFooters,
    'summarizeFiguresAndTables': summarizeFiguresAndTables,
    'enableAiSmartReading': enableAiSmartReading,
    'ollamaBaseUrl': ollamaBaseUrl,
    'ollamaModel': ollamaModel,
    'androidLanOllamaUrl': androidLanOllamaUrl,
    'androidExperimentalNnapi': androidExperimentalNnapi,
    'smartPreparation': smartPreparation,
    'downloadFullAudioForOffline': downloadFullAudioForOffline,
    'parallelSynthesisWorkers': parallelSynthesisWorkers,
    'useAdvancedDesktopLayout': useAdvancedDesktopLayout,
    'equationMode': equationMode.name,
    'sentencePauseMs': sentencePauseMs,
    'paragraphPauseMs': paragraphPauseMs,
    'sectionPauseMs': sectionPauseMs,
    'selectedVoiceId': selectedVoiceId,
    'playbackSpeed': playbackSpeed,
    'volume': volume,
    'customPronunciations': customPronunciations,
    'listeningMode': listeningMode.name,
    'readingRules': readingRules.toJson(),
  };

  factory NarrationSettings.fromJson(Map<String, dynamic> json) {
    final pronRaw = json['customPronunciations'];
    final Map<String, String> prons = {};
    if (pronRaw is Map) {
      pronRaw.forEach((k, v) {
        prons[k.toString()] = v.toString();
      });
    }
    var voiceId = json['selectedVoiceId'] as String? ?? 'kokoro-af-heart';
    if (voiceId == 'kokoro-en-heart') voiceId = 'kokoro-af-heart';
    if (voiceId == 'kokoro-en-michael') voiceId = 'kokoro-am-michael';
    if (voiceId == 'kokoro-en-emma') voiceId = 'kokoro-bf-emma';

    return NarrationSettings(
      researchPaperMode: json['researchPaperMode'] as bool? ?? true,
      skipCitations: json['skipCitations'] as bool? ?? true,
      skipReferencesSection: json['skipReferencesSection'] as bool? ?? true,
      skipTrailingBoilerplateSections:
          json['skipTrailingBoilerplateSections'] as bool? ?? true,
      skipFigureCaptions: json['paperAware'] == true
          ? json['skipFigureCaptions'] == true
          : json['summarizeFiguresAndTables'] == false &&
                json['skipFigureCaptions'] != false,
      skipTables: json['paperAware'] == true
          ? json['skipTables'] == true
          : json['summarizeFiguresAndTables'] == false &&
                json['skipTables'] != false,
      skipFootnotes: json['skipFootnotes'] as bool? ?? true,
      skipHeadersFooters: json['skipHeadersFooters'] as bool? ?? true,
      summarizeFiguresAndTables:
          json['summarizeFiguresAndTables'] as bool? ?? true,
      enableAiSmartReading: json['enableAiSmartReading'] as bool? ?? false,
      ollamaBaseUrl:
          json['ollamaBaseUrl'] as String? ?? AppConstants.defaultOllamaBaseUrl,
      ollamaModel:
          json['ollamaModel'] as String? ?? AppConstants.recommendedQwenModel,
      androidLanOllamaUrl: json['androidLanOllamaUrl'] as String? ?? '',
      androidExperimentalNnapi:
          json['androidExperimentalNnapi'] as bool? ?? false,
      smartPreparation: json['smartPreparation'] as bool? ?? true,
      downloadFullAudioForOffline:
          json['downloadFullAudioForOffline'] as bool? ?? false,
      parallelSynthesisWorkers: json['parallelSynthesisWorkers'] as int? ?? 0,
      useAdvancedDesktopLayout:
          json['useAdvancedDesktopLayout'] as bool? ?? false,
      equationMode: EquationReadingMode.values.firstWhere(
        (m) => m.name == (json['equationMode'] as String? ?? 'explain'),
        orElse: () => EquationReadingMode.skip,
      ),
      sentencePauseMs: json['sentencePauseMs'] as int? ?? 240,
      paragraphPauseMs: json['paragraphPauseMs'] as int? ?? 560,
      sectionPauseMs: json['sectionPauseMs'] as int? ?? 880,
      selectedVoiceId: voiceId,
      playbackSpeed: (json['playbackSpeed'] as num? ?? 1.0).toDouble(),
      volume: (json['volume'] as num? ?? 1.0).toDouble(),
      customPronunciations: prons,
      listeningMode: ListeningMode.values.firstWhere(
        (m) => m.name == (json['listeningMode'] as String? ?? 'full'),
        orElse: () => ListeningMode.full,
      ),
      readingRules: json['readingRules'] is Map<String, dynamic>
          ? ReadingRules.fromJson(json['readingRules'] as Map<String, dynamic>)
          : const ReadingRules(),
    );
  }
}

class AppSettings {
  const AppSettings({
    this.invertDark = true,
    this.invertLight = false,
    this.themeMode = ThemeMode.light,
    this.colorPaletteId = SiteColorPalettes.defaultPaletteId,
    this.highContrast = false,
    this.reduceMotion = false,
    this.fontScale = 1.0,
    this.cleanViewFontSize = 17.0,
    this.autoCheckUpdates = true,
    this.kokoroSetupDismissed = false,
    this.narration = const NarrationSettings(),
    this.lastOpenedPaperId,
  });

  final bool invertDark, invertLight;
  bool invertPdf(bool dark) => dark ? invertDark : invertLight;
  AppSettings withInversion(bool dark, bool enabled) =>
      dark ? copyWith(invertDark: enabled) : copyWith(invertLight: enabled);
  final ThemeMode themeMode;
  final String colorPaletteId;
  final bool highContrast;
  final bool reduceMotion;
  final double fontScale;
  final double cleanViewFontSize;
  final bool autoCheckUpdates;
  final bool kokoroSetupDismissed;
  final NarrationSettings narration;
  final String? lastOpenedPaperId;

  AppSettings copyWith({
    bool? invertDark,
    bool? invertLight,
    ThemeMode? themeMode,
    String? colorPaletteId,
    bool? highContrast,
    bool? reduceMotion,
    double? fontScale,
    double? cleanViewFontSize,
    bool? autoCheckUpdates,
    bool? kokoroSetupDismissed,
    NarrationSettings? narration,
    String? lastOpenedPaperId,
  }) {
    return AppSettings(
      invertDark: invertDark ?? this.invertDark,
      invertLight: invertLight ?? this.invertLight,
      themeMode: themeMode ?? this.themeMode,
      colorPaletteId: colorPaletteId ?? this.colorPaletteId,
      highContrast: highContrast ?? this.highContrast,
      reduceMotion: reduceMotion ?? this.reduceMotion,
      fontScale: fontScale ?? this.fontScale,
      cleanViewFontSize: cleanViewFontSize ?? this.cleanViewFontSize,
      autoCheckUpdates: autoCheckUpdates ?? this.autoCheckUpdates,
      kokoroSetupDismissed: kokoroSetupDismissed ?? this.kokoroSetupDismissed,
      narration: narration ?? this.narration,
      lastOpenedPaperId: lastOpenedPaperId ?? this.lastOpenedPaperId,
    );
  }

  Map<String, dynamic> toJson() => {
    'invertDark': invertDark,
    'invertLight': invertLight,
    'themeMode': themeMode.name,
    'colorPaletteId': colorPaletteId,
    'highContrast': highContrast,
    'reduceMotion': reduceMotion,
    'fontScale': fontScale,
    'cleanViewFontSize': cleanViewFontSize,
    'autoCheckUpdates': autoCheckUpdates,
    'kokoroSetupDismissed': kokoroSetupDismissed,
    'narration': narration.toJson(),
    'lastOpenedPaperId': lastOpenedPaperId,
  };

  factory AppSettings.fromJson(Map<String, dynamic> json) {
    return AppSettings(
      invertDark: json["invertDark"] != false,
      invertLight: json["invertLight"] == true,
      themeMode: ThemeMode.values.firstWhere(
        (m) => m.name == (json['themeMode'] as String? ?? 'light'),
        orElse: () => ThemeMode.light,
      ),
      colorPaletteId:
          json['colorPaletteId'] as String? ??
          SiteColorPalettes.defaultPaletteId,
      highContrast: json['highContrast'] as bool? ?? false,
      reduceMotion: json['reduceMotion'] as bool? ?? false,
      fontScale: (json['fontScale'] as num? ?? 1.0).toDouble(),
      cleanViewFontSize: (json['cleanViewFontSize'] as num? ?? 17.0).toDouble(),
      autoCheckUpdates: json['autoCheckUpdates'] as bool? ?? true,
      kokoroSetupDismissed: json['kokoroSetupDismissed'] as bool? ?? false,
      narration: json['narration'] is Map<String, dynamic>
          ? NarrationSettings.fromJson(
              json['narration'] as Map<String, dynamic>,
            )
          : const NarrationSettings(),
      lastOpenedPaperId: json['lastOpenedPaperId'] as String?,
    );
  }
}

enum VoiceEngineType { systemNative, sherpaKokoro, sherpaPiper }

class VoiceProfile {
  const VoiceProfile({
    required this.id,
    required this.displayName,
    required this.subtitle,
    required this.engineType,
    required this.language,
    required this.license,
    required this.downloadSizeMb,
    this.voiceCode = '',
    this.speakerId = 0,
    this.downloadUrl,
    this.archiveFolderName,
    this.modelFileName,
    this.voicesFileName,
    this.tokensFileName,
    this.lexiconFileName,
    this.isInstalled = false,
  });

  final String id;
  final String displayName;
  final String subtitle;
  final VoiceEngineType engineType;
  final String language;
  final String license;
  final double downloadSizeMb;
  final String voiceCode;
  final int speakerId;
  final String? downloadUrl;
  final String? archiveFolderName;
  final String? modelFileName;
  final String? voicesFileName;
  final String? tokensFileName;
  final String? lexiconFileName;
  final bool isInstalled;

  VoiceProfile copyWith({bool? isInstalled}) {
    return VoiceProfile(
      id: id,
      displayName: displayName,
      subtitle: subtitle,
      engineType: engineType,
      language: language,
      license: license,
      downloadSizeMb: downloadSizeMb,
      voiceCode: voiceCode,
      speakerId: speakerId,
      downloadUrl: downloadUrl,
      archiveFolderName: archiveFolderName,
      modelFileName: modelFileName,
      voicesFileName: voicesFileName,
      tokensFileName: tokensFileName,
      lexiconFileName: lexiconFileName,
      isInstalled: isInstalled ?? this.isInstalled,
    );
  }
}
