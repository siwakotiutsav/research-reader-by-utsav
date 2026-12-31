/// Lean Reading Rules controlling Full Reading narration (zero LLM/AI bloat).
class ReadingRules {
  const ReadingRules({
    this.readTitle = true,
    this.readFirstAuthorEtAl = true,
    this.readFullAuthorList = false,
    this.readAffiliationsEmailsDois = false,
    this.readFootnotes = false,
    this.readInlineAndSuperscriptCitations = false,
    this.skipReferences = true,
    this.skipAppendices = true,
    this.skipAcknowledgments = true,
    this.readFigureCaptions = true,
    this.readTableCaptions = true,
    this.replaceFormulasWithPointer = true,
    this.enableVisionLayout = true,
  });

  final bool readTitle;
  final bool readFirstAuthorEtAl;
  final bool readFullAuthorList;
  final bool readAffiliationsEmailsDois;
  final bool readFootnotes;
  final bool readInlineAndSuperscriptCitations;
  final bool skipReferences;
  final bool skipAppendices;
  final bool skipAcknowledgments;
  final bool readFigureCaptions;
  final bool readTableCaptions;
  final bool replaceFormulasWithPointer;
  final bool enableVisionLayout;

  ReadingRules copyWith({
    bool? readTitle,
    bool? readFirstAuthorEtAl,
    bool? readFullAuthorList,
    bool? readAffiliationsEmailsDois,
    bool? readFootnotes,
    bool? readInlineAndSuperscriptCitations,
    bool? skipReferences,
    bool? skipAppendices,
    bool? skipAcknowledgments,
    bool? readFigureCaptions,
    bool? readTableCaptions,
    bool? replaceFormulasWithPointer,
    bool? enableVisionLayout,
  }) {
    return ReadingRules(
      readTitle: readTitle ?? this.readTitle,
      readFirstAuthorEtAl: readFirstAuthorEtAl ?? this.readFirstAuthorEtAl,
      readFullAuthorList: readFullAuthorList ?? this.readFullAuthorList,
      readAffiliationsEmailsDois:
          readAffiliationsEmailsDois ?? this.readAffiliationsEmailsDois,
      readFootnotes: readFootnotes ?? this.readFootnotes,
      readInlineAndSuperscriptCitations:
          readInlineAndSuperscriptCitations ??
          this.readInlineAndSuperscriptCitations,
      skipReferences: skipReferences ?? this.skipReferences,
      skipAppendices: skipAppendices ?? this.skipAppendices,
      skipAcknowledgments: skipAcknowledgments ?? this.skipAcknowledgments,
      readFigureCaptions: readFigureCaptions ?? this.readFigureCaptions,
      readTableCaptions: readTableCaptions ?? this.readTableCaptions,
      replaceFormulasWithPointer:
          replaceFormulasWithPointer ?? this.replaceFormulasWithPointer,
      enableVisionLayout: enableVisionLayout ?? this.enableVisionLayout,
    );
  }

  Map<String, dynamic> toJson() => {
    'readTitle': readTitle,
    'readFirstAuthorEtAl': readFirstAuthorEtAl,
    'readFullAuthorList': readFullAuthorList,
    'readAffiliationsEmailsDois': readAffiliationsEmailsDois,
    'readFootnotes': readFootnotes,
    'readInlineAndSuperscriptCitations': readInlineAndSuperscriptCitations,
    'skipReferences': skipReferences,
    'skipAppendices': skipAppendices,
    'skipAcknowledgments': skipAcknowledgments,
    'readFigureCaptions': readFigureCaptions,
    'readTableCaptions': readTableCaptions,
    'replaceFormulasWithPointer': replaceFormulasWithPointer,
    'enableVisionLayout': enableVisionLayout,
  };

  factory ReadingRules.fromJson(Map<String, dynamic> json) => ReadingRules(
    readTitle: json['readTitle'] as bool? ?? true,
    readFirstAuthorEtAl: json['readFirstAuthorEtAl'] as bool? ?? true,
    readFullAuthorList: json['readFullAuthorList'] as bool? ?? false,
    readAffiliationsEmailsDois:
        json['readAffiliationsEmailsDois'] as bool? ?? false,
    readFootnotes: json['readFootnotes'] as bool? ?? false,
    readInlineAndSuperscriptCitations:
        json['readInlineAndSuperscriptCitations'] as bool? ?? false,
    skipReferences: json['skipReferences'] as bool? ?? true,
    skipAppendices: json['skipAppendices'] as bool? ?? true,
    skipAcknowledgments: json['skipAcknowledgments'] as bool? ?? true,
    readFigureCaptions: json['readFigureCaptions'] as bool? ?? true,
    readTableCaptions: json['readTableCaptions'] as bool? ?? true,
    replaceFormulasWithPointer:
        json['replaceFormulasWithPointer'] as bool? ?? true,
    enableVisionLayout: json['enableVisionLayout'] as bool? ?? true,
  );
}
