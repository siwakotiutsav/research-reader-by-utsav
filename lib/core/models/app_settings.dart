import 'package:material_ui/material_ui.dart';

enum EquationReadingMode { skip, announce, readSimple }

enum ReadingMode {
  fullPaper,
  abstractOnly,
  selectedSections,
  readFromHere,
  continueReading,
}

class NarrationSettings {
  const NarrationSettings({
    this.skipCitations = true,
    this.skipReferencesSection = true,
    this.skipFigureCaptions = true,
    this.skipTables = true,
    this.skipFootnotes = true,
    this.skipHeadersFooters = true,
    this.equationMode = EquationReadingMode.skip,
    this.sentencePauseMs = 280,
    this.paragraphPauseMs = 620,
    this.sectionPauseMs = 950,
    this.selectedVoiceId = 'system-default',
    this.playbackSpeed = 1.0,
    this.volume = 1.0,
    this.customPronunciations = const {},
  });

  final bool skipCitations;
  final bool skipReferencesSection;
  final bool skipFigureCaptions;
  final bool skipTables;
  final bool skipFootnotes;
  final bool skipHeadersFooters;
  final EquationReadingMode equationMode;
  final int sentencePauseMs;
  final int paragraphPauseMs;
  final int sectionPauseMs;
  final String selectedVoiceId;
  final double playbackSpeed;
  final double volume;
  final Map<String, String> customPronunciations;

  NarrationSettings copyWith({
    bool? skipCitations,
    bool? skipReferencesSection,
    bool? skipFigureCaptions,
    bool? skipTables,
    bool? skipFootnotes,
    bool? skipHeadersFooters,
    EquationReadingMode? equationMode,
    int? sentencePauseMs,
    int? paragraphPauseMs,
    int? sectionPauseMs,
    String? selectedVoiceId,
    double? playbackSpeed,
    double? volume,
    Map<String, String>? customPronunciations,
  }) {
    return NarrationSettings(
      skipCitations: skipCitations ?? this.skipCitations,
      skipReferencesSection:
          skipReferencesSection ?? this.skipReferencesSection,
      skipFigureCaptions: skipFigureCaptions ?? this.skipFigureCaptions,
      skipTables: skipTables ?? this.skipTables,
      skipFootnotes: skipFootnotes ?? this.skipFootnotes,
      skipHeadersFooters: skipHeadersFooters ?? this.skipHeadersFooters,
      equationMode: equationMode ?? this.equationMode,
      sentencePauseMs: sentencePauseMs ?? this.sentencePauseMs,
      paragraphPauseMs: paragraphPauseMs ?? this.paragraphPauseMs,
      sectionPauseMs: sectionPauseMs ?? this.sectionPauseMs,
      selectedVoiceId: selectedVoiceId ?? this.selectedVoiceId,
      playbackSpeed: playbackSpeed ?? this.playbackSpeed,
      volume: volume ?? this.volume,
      customPronunciations: customPronunciations ?? this.customPronunciations,
    );
  }

  Map<String, dynamic> toJson() => {
    'skipCitations': skipCitations,
    'skipReferencesSection': skipReferencesSection,
    'skipFigureCaptions': skipFigureCaptions,
    'skipTables': skipTables,
    'skipFootnotes': skipFootnotes,
    'skipHeadersFooters': skipHeadersFooters,
    'equationMode': equationMode.name,
    'sentencePauseMs': sentencePauseMs,
    'paragraphPauseMs': paragraphPauseMs,
    'sectionPauseMs': sectionPauseMs,
    'selectedVoiceId': selectedVoiceId,
    'playbackSpeed': playbackSpeed,
    'volume': volume,
    'customPronunciations': customPronunciations,
  };

  factory NarrationSettings.fromJson(Map<String, dynamic> json) {
    final pronRaw = json['customPronunciations'];
    final Map<String, String> prons = {};
    if (pronRaw is Map) {
      pronRaw.forEach((k, v) {
        prons[k.toString()] = v.toString();
      });
    }
    return NarrationSettings(
      skipCitations: json['skipCitations'] as bool? ?? true,
      skipReferencesSection: json['skipReferencesSection'] as bool? ?? true,
      skipFigureCaptions: json['skipFigureCaptions'] as bool? ?? true,
      skipTables: json['skipTables'] as bool? ?? true,
      skipFootnotes: json['skipFootnotes'] as bool? ?? true,
      skipHeadersFooters: json['skipHeadersFooters'] as bool? ?? true,
      equationMode: EquationReadingMode.values.firstWhere(
        (m) => m.name == (json['equationMode'] as String? ?? 'skip'),
        orElse: () => EquationReadingMode.skip,
      ),
      sentencePauseMs: json['sentencePauseMs'] as int? ?? 280,
      paragraphPauseMs: json['paragraphPauseMs'] as int? ?? 620,
      sectionPauseMs: json['sectionPauseMs'] as int? ?? 950,
      selectedVoiceId: json['selectedVoiceId'] as String? ?? 'system-default',
      playbackSpeed: (json['playbackSpeed'] as num? ?? 1.0).toDouble(),
      volume: (json['volume'] as num? ?? 1.0).toDouble(),
      customPronunciations: prons,
    );
  }
}

class AppSettings {
  const AppSettings({
    this.themeMode = ThemeMode.system,
    this.highContrast = false,
    this.reduceMotion = false,
    this.fontScale = 1.0,
    this.cleanViewFontSize = 17.0,
    this.narration = const NarrationSettings(),
    this.lastOpenedPaperId,
  });

  final ThemeMode themeMode;
  final bool highContrast;
  final bool reduceMotion;
  final double fontScale;
  final double cleanViewFontSize;
  final NarrationSettings narration;
  final String? lastOpenedPaperId;

  AppSettings copyWith({
    ThemeMode? themeMode,
    bool? highContrast,
    bool? reduceMotion,
    double? fontScale,
    double? cleanViewFontSize,
    NarrationSettings? narration,
    String? lastOpenedPaperId,
  }) {
    return AppSettings(
      themeMode: themeMode ?? this.themeMode,
      highContrast: highContrast ?? this.highContrast,
      reduceMotion: reduceMotion ?? this.reduceMotion,
      fontScale: fontScale ?? this.fontScale,
      cleanViewFontSize: cleanViewFontSize ?? this.cleanViewFontSize,
      narration: narration ?? this.narration,
      lastOpenedPaperId: lastOpenedPaperId ?? this.lastOpenedPaperId,
    );
  }

  Map<String, dynamic> toJson() => {
    'themeMode': themeMode.name,
    'highContrast': highContrast,
    'reduceMotion': reduceMotion,
    'fontScale': fontScale,
    'cleanViewFontSize': cleanViewFontSize,
    'narration': narration.toJson(),
    'lastOpenedPaperId': lastOpenedPaperId,
  };

  factory AppSettings.fromJson(Map<String, dynamic> json) {
    return AppSettings(
      themeMode: ThemeMode.values.firstWhere(
        (m) => m.name == (json['themeMode'] as String? ?? 'system'),
        orElse: () => ThemeMode.system,
      ),
      highContrast: json['highContrast'] as bool? ?? false,
      reduceMotion: json['reduceMotion'] as bool? ?? false,
      fontScale: (json['fontScale'] as num? ?? 1.0).toDouble(),
      cleanViewFontSize: (json['cleanViewFontSize'] as num? ?? 17.0).toDouble(),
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
