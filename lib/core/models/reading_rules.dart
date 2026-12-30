enum ListeningMode { full, summary, podcast }

enum SectionRule { readVerbatim, summarize, skip }

enum FigureRule { captionOnly, aiSummary, skip }

enum TableRule { rangeSummary, captionOnly, skip }

enum PodcastHostMode { singleHost, twoHost }

enum PodcastTone { concise, conversational, deepDive }

enum ReadingRulesPreset { fullPaper, quickBrief, podcast }

extension ListeningModeLabel on ListeningMode {
  String get label => switch (this) {
    ListeningMode.full => 'Full',
    ListeningMode.summary => 'Summary',
    ListeningMode.podcast => 'Podcast',
  };
}

extension SectionRuleLabel on SectionRule {
  String get label => switch (this) {
    SectionRule.readVerbatim => 'Read Verbatim',
    SectionRule.summarize => 'Summarize',
    SectionRule.skip => 'Skip',
  };
}

extension FigureRuleLabel on FigureRule {
  String get label => switch (this) {
    FigureRule.captionOnly => 'Caption Only',
    FigureRule.aiSummary => 'AI Summary',
    FigureRule.skip => 'Skip',
  };
}

extension TableRuleLabel on TableRule {
  String get label => switch (this) {
    TableRule.rangeSummary => 'Range Summary',
    TableRule.captionOnly => 'Caption Only',
    TableRule.skip => 'Skip',
  };
}

extension PodcastHostModeLabel on PodcastHostMode {
  String get label => switch (this) {
    PodcastHostMode.singleHost => 'Single Host',
    PodcastHostMode.twoHost => 'Two-Host',
  };
}

extension PodcastToneLabel on PodcastTone {
  String get label => switch (this) {
    PodcastTone.concise => 'Concise',
    PodcastTone.conversational => 'Conversational',
    PodcastTone.deepDive => 'Deep Dive',
  };
}

/// Canonical section keys managed by the granular Reading Rules screen.
const List<String> kReadingRuleSectionKeys = [
  'abstract',
  'introduction',
  'methods',
  'results',
  'discussion',
  'conclusion',
  'appendix',
  'acknowledgments',
  'references',
];

const Map<String, String> kReadingRuleSectionLabels = {
  'abstract': 'Abstract',
  'introduction': 'Introduction',
  'methods': 'Methods',
  'results': 'Results',
  'discussion': 'Discussion',
  'conclusion': 'Conclusion',
  'appendix': 'Appendix',
  'acknowledgments': 'Acknowledgments',
  'references': 'References',
};

/// Structured, persisted Reading Rules controlling what is read verbatim,
/// summarized, or skipped across Full, Summary, and Podcast listening modes.
class ReadingRules {
  const ReadingRules({
    this.readTitle = true,
    this.readFirstAuthorEtAl = true,
    this.readFullAuthorList = false,
    this.readAffiliationsEmailsDois = false,
    this.sectionRules = defaultFullPaperSections,
    this.figureRule = FigureRule.captionOnly,
    this.tableRule = TableRule.rangeSummary,
    this.explainEquations = true,
    this.readFootnotes = false,
    this.readInlineAndSuperscriptCitations = false,
    this.strictFactCheckNumbers = true,
    this.podcastHostMode = PodcastHostMode.singleHost,
    this.podcastTone = PodcastTone.conversational,
  });

  static const Map<String, SectionRule> defaultFullPaperSections = {
    'abstract': SectionRule.readVerbatim,
    'introduction': SectionRule.readVerbatim,
    'methods': SectionRule.readVerbatim,
    'results': SectionRule.readVerbatim,
    'discussion': SectionRule.readVerbatim,
    'conclusion': SectionRule.readVerbatim,
    'appendix': SectionRule.skip,
    'acknowledgments': SectionRule.skip,
    'references': SectionRule.skip,
  };

  static const Map<String, SectionRule> quickBriefSections = {
    'abstract': SectionRule.readVerbatim,
    'introduction': SectionRule.summarize,
    'methods': SectionRule.skip,
    'results': SectionRule.summarize,
    'discussion': SectionRule.summarize,
    'conclusion': SectionRule.summarize,
    'appendix': SectionRule.skip,
    'acknowledgments': SectionRule.skip,
    'references': SectionRule.skip,
  };

  static const Map<String, SectionRule> podcastSections = {
    'abstract': SectionRule.summarize,
    'introduction': SectionRule.summarize,
    'methods': SectionRule.summarize,
    'results': SectionRule.summarize,
    'discussion': SectionRule.summarize,
    'conclusion': SectionRule.summarize,
    'appendix': SectionRule.skip,
    'acknowledgments': SectionRule.skip,
    'references': SectionRule.skip,
  };

  factory ReadingRules.fullPaper() => const ReadingRules(
    sectionRules: defaultFullPaperSections,
    figureRule: FigureRule.captionOnly,
    tableRule: TableRule.rangeSummary,
    explainEquations: true,
    readFootnotes: false,
    readInlineAndSuperscriptCitations: false,
    strictFactCheckNumbers: true,
  );

  factory ReadingRules.quickBrief() => const ReadingRules(
    sectionRules: quickBriefSections,
    figureRule: FigureRule.aiSummary,
    tableRule: TableRule.rangeSummary,
    explainEquations: false,
    readFootnotes: false,
    readInlineAndSuperscriptCitations: false,
    strictFactCheckNumbers: true,
  );

  factory ReadingRules.podcast() => const ReadingRules(
    sectionRules: podcastSections,
    figureRule: FigureRule.aiSummary,
    tableRule: TableRule.rangeSummary,
    explainEquations: true,
    readFootnotes: false,
    readInlineAndSuperscriptCitations: false,
    strictFactCheckNumbers: true,
    podcastHostMode: PodcastHostMode.singleHost,
    podcastTone: PodcastTone.conversational,
  );

  factory ReadingRules.fromPreset(ReadingRulesPreset preset) =>
      switch (preset) {
        ReadingRulesPreset.fullPaper => ReadingRules.fullPaper(),
        ReadingRulesPreset.quickBrief => ReadingRules.quickBrief(),
        ReadingRulesPreset.podcast => ReadingRules.podcast(),
      };

  // Front matter
  final bool readTitle;
  final bool readFirstAuthorEtAl;
  final bool readFullAuthorList;
  final bool readAffiliationsEmailsDois;

  // Per-section rule map
  final Map<String, SectionRule> sectionRules;

  // Elements
  final FigureRule figureRule;
  final TableRule tableRule;
  final bool explainEquations;
  final bool readFootnotes;
  final bool readInlineAndSuperscriptCitations;

  // AI Safety & Podcast
  final bool strictFactCheckNumbers;
  final PodcastHostMode podcastHostMode;
  final PodcastTone podcastTone;

  SectionRule ruleForKey(String key) {
    return sectionRules[key] ?? SectionRule.readVerbatim;
  }

  SectionRule ruleForHeading(String? heading) {
    final key = classifySectionKey(heading);
    if (key == null) return SectionRule.readVerbatim;
    return ruleForKey(key);
  }

  /// Maps an arbitrary paper heading (e.g. "2. Materials and Methods",
  /// "IV. Experimental Results") into one of the canonical Reading Rules keys.
  static String? classifySectionKey(String? heading) {
    if (heading == null || heading.trim().isEmpty) return null;
    final clean = heading.trim().toLowerCase().replaceFirst(
      RegExp(r'^(?:\d+(?:\.\d+)*|[ivxlcdm]+|[a-z])\.?\s+'),
      '',
    );

    if (RegExp(r'^(?:abstract|summary)\b').hasMatch(clean)) return 'abstract';
    if (RegExp(r'^(?:introduction|background|overview|related\s+work)\b')
        .hasMatch(clean)) {
      return 'introduction';
    }
    if (RegExp(
      r'^(?:methods?|methodology|materials?\s+and\s+methods?|experimental\s+(?:setup|design|methods?)|approach|study\s+design|participants?|dataset)\b',
    ).hasMatch(clean)) {
      return 'methods';
    }
    if (RegExp(r'^(?:results?|findings?|experiments?|evaluation|outcomes?)\b')
        .hasMatch(clean)) {
      return 'results';
    }
    if (RegExp(r'^(?:discussion|limitations?|implications?|analysis)\b')
        .hasMatch(clean)) {
      return 'discussion';
    }
    if (RegExp(
      r'^(?:conclusion(?:s)?|concluding\s+remarks|future\s+work|summary\s+and\s+conclusions?)\b',
    ).hasMatch(clean)) {
      return 'conclusion';
    }
    if (RegExp(r'^(?:appendix|appendices|supplementary)\b').hasMatch(clean)) {
      return 'appendix';
    }
    if (RegExp(
      r'^(?:acknowledg(?:e)?ments?|funding|financial\s+support|conflict(?:s)?\s+of\s+interest|competing\s+interests?|declarations?|disclosure(?:s)?)\b',
    ).hasMatch(clean)) {
      return 'acknowledgments';
    }
    if (RegExp(
      r'^(?:references|bibliography|works\s+cited|literature\s+cited)\b',
    ).hasMatch(clean)) {
      return 'references';
    }
    return null;
  }

  ReadingRules withSectionRule(String key, SectionRule rule) {
    final next = Map<String, SectionRule>.from(sectionRules)..[key] = rule;
    return copyWith(sectionRules: next);
  }

  ReadingRules copyWith({
    bool? readTitle,
    bool? readFirstAuthorEtAl,
    bool? readFullAuthorList,
    bool? readAffiliationsEmailsDois,
    Map<String, SectionRule>? sectionRules,
    FigureRule? figureRule,
    TableRule? tableRule,
    bool? explainEquations,
    bool? readFootnotes,
    bool? readInlineAndSuperscriptCitations,
    bool? strictFactCheckNumbers,
    PodcastHostMode? podcastHostMode,
    PodcastTone? podcastTone,
  }) {
    return ReadingRules(
      readTitle: readTitle ?? this.readTitle,
      readFirstAuthorEtAl: readFirstAuthorEtAl ?? this.readFirstAuthorEtAl,
      readFullAuthorList: readFullAuthorList ?? this.readFullAuthorList,
      readAffiliationsEmailsDois:
          readAffiliationsEmailsDois ?? this.readAffiliationsEmailsDois,
      sectionRules: sectionRules ?? this.sectionRules,
      figureRule: figureRule ?? this.figureRule,
      tableRule: tableRule ?? this.tableRule,
      explainEquations: explainEquations ?? this.explainEquations,
      readFootnotes: readFootnotes ?? this.readFootnotes,
      readInlineAndSuperscriptCitations:
          readInlineAndSuperscriptCitations ??
          this.readInlineAndSuperscriptCitations,
      strictFactCheckNumbers:
          strictFactCheckNumbers ?? this.strictFactCheckNumbers,
      podcastHostMode: podcastHostMode ?? this.podcastHostMode,
      podcastTone: podcastTone ?? this.podcastTone,
    );
  }

  Map<String, dynamic> toJson() => {
    'readTitle': readTitle,
    'readFirstAuthorEtAl': readFirstAuthorEtAl,
    'readFullAuthorList': readFullAuthorList,
    'readAffiliationsEmailsDois': readAffiliationsEmailsDois,
    'sectionRules': sectionRules.map((k, v) => MapEntry(k, v.name)),
    'figureRule': figureRule.name,
    'tableRule': tableRule.name,
    'explainEquations': explainEquations,
    'readFootnotes': readFootnotes,
    'readInlineAndSuperscriptCitations': readInlineAndSuperscriptCitations,
    'strictFactCheckNumbers': strictFactCheckNumbers,
    'podcastHostMode': podcastHostMode.name,
    'podcastTone': podcastTone.name,
  };

  factory ReadingRules.fromJson(Map<String, dynamic> json) {
    final parsedSections = Map<String, SectionRule>.from(
      defaultFullPaperSections,
    );
    final rawSections = json['sectionRules'];
    if (rawSections is Map) {
      rawSections.forEach((k, v) {
        final key = k.toString();
        final rule = SectionRule.values.firstWhere(
          (r) => r.name == v.toString(),
          orElse: () =>
              defaultFullPaperSections[key] ?? SectionRule.readVerbatim,
        );
        parsedSections[key] = rule;
      });
    }
    return ReadingRules(
      readTitle: json['readTitle'] as bool? ?? true,
      readFirstAuthorEtAl: json['readFirstAuthorEtAl'] as bool? ?? true,
      readFullAuthorList: json['readFullAuthorList'] as bool? ?? false,
      readAffiliationsEmailsDois:
          json['readAffiliationsEmailsDois'] as bool? ?? false,
      sectionRules: parsedSections,
      figureRule: FigureRule.values.firstWhere(
        (r) => r.name == (json['figureRule'] as String? ?? 'captionOnly'),
        orElse: () => FigureRule.captionOnly,
      ),
      tableRule: TableRule.values.firstWhere(
        (r) => r.name == (json['tableRule'] as String? ?? 'rangeSummary'),
        orElse: () => TableRule.rangeSummary,
      ),
      explainEquations: json['explainEquations'] as bool? ?? true,
      readFootnotes: json['readFootnotes'] as bool? ?? false,
      readInlineAndSuperscriptCitations:
          json['readInlineAndSuperscriptCitations'] as bool? ?? false,
      strictFactCheckNumbers: json['strictFactCheckNumbers'] as bool? ?? true,
      podcastHostMode: PodcastHostMode.values.firstWhere(
        (m) => m.name == (json['podcastHostMode'] as String? ?? 'singleHost'),
        orElse: () => PodcastHostMode.singleHost,
      ),
      podcastTone: PodcastTone.values.firstWhere(
        (t) => t.name == (json['podcastTone'] as String? ?? 'conversational'),
        orElse: () => PodcastTone.conversational,
      ),
    );
  }
}
