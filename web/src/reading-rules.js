/**
 * Granular Reading Rules & Presets shared between `/web` and `/extension`.
 */

export const SECTION_KEYS = [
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

export const SECTION_LABELS = {
  abstract: 'Abstract',
  introduction: 'Introduction',
  methods: 'Methods',
  results: 'Results',
  discussion: 'Discussion',
  conclusion: 'Conclusion',
  appendix: 'Appendix',
  acknowledgments: 'Acknowledgments',
  references: 'References',
};

export function createReadingRulesPreset(preset = 'fullPaper') {
  const base = {
    readTitle: true,
    readFirstAuthorEtAl: true,
    readFullAuthorList: false,
    readAffiliationsEmailsDois: false,
    sectionRules: {
      abstract: 'readVerbatim',
      introduction: 'readVerbatim',
      methods: 'readVerbatim',
      results: 'readVerbatim',
      discussion: 'readVerbatim',
      conclusion: 'readVerbatim',
      appendix: 'skip',
      acknowledgments: 'skip',
      references: 'skip',
    },
    figureRule: 'captionOnly', // captionOnly | aiSummary | skip
    tableRule: 'rangeSummary', // rangeSummary | captionOnly | skip
    explainEquations: true,
    readFootnotes: false,
    readInlineAndSuperscriptCitations: false,
    strictFactCheckNumbers: true,
    podcastHostMode: 'singleHost', // singleHost | twoHost
    podcastTone: 'conversational', // concise | conversational | deepDive
  };

  if (preset === 'quickBrief') {
    return {
      ...base,
      sectionRules: {
        ...base.sectionRules,
        introduction: 'summarize',
        methods: 'skip',
        results: 'summarize',
        discussion: 'summarize',
        conclusion: 'summarize',
      },
      figureRule: 'aiSummary',
      explainEquations: false,
    };
  }
  if (preset === 'podcast') {
    return {
      ...base,
      sectionRules: {
        ...base.sectionRules,
        abstract: 'summarize',
        introduction: 'summarize',
        methods: 'summarize',
        results: 'summarize',
        discussion: 'summarize',
        conclusion: 'summarize',
      },
      figureRule: 'aiSummary',
      podcastTone: 'conversational',
    };
  }
  return base;
}

export const DEFAULT_READING_RULES = createReadingRulesPreset('fullPaper');

export function classifySectionKey(heading) {
  if (!heading) return null;
  const clean = String(heading)
    .trim()
    .toLowerCase()
    .replace(/^(?:\d+(?:\.\d+)*|[ivxlcdm]+|[a-z])\.?\s+/, '');
  if (/^(?:abstract|summary)\b/.test(clean)) return 'abstract';
  if (/^(?:introduction|background|overview|related\s+work)\b/.test(clean)) return 'introduction';
  if (/^(?:methods?|methodology|materials?\s+and\s+methods?|experimental\s+(?:setup|design|methods?)|approach|study\s+design)\b/.test(clean)) return 'methods';
  if (/^(?:results?|findings?|experiments?|evaluation|outcomes?)\b/.test(clean)) return 'results';
  if (/^(?:discussion|limitations?|implications?|analysis)\b/.test(clean)) return 'discussion';
  if (/^(?:conclusion(?:s)?|concluding\s+remarks|future\s+work)\b/.test(clean)) return 'conclusion';
  if (/^(?:appendix|appendices|supplementary)\b/.test(clean)) return 'appendix';
  if (/^(?:acknowledg(?:e)?ments?|funding|financial\s+support|conflict(?:s)?\s+of\s+interest|competing\s+interests?|declarations?)\b/.test(clean)) return 'acknowledgments';
  if (/^(?:references|bibliography|works\s+cited|literature\s+cited)\b/.test(clean)) return 'references';
  return null;
}

export function rulesToParserOptions(rules = DEFAULT_READING_RULES) {
  return {
    figures: rules.figureRule !== 'skip',
    tables: rules.tableRule !== 'skip',
    equations: !!rules.explainEquations,
    footnotes: !!rules.readFootnotes,
    appendices: rules.sectionRules?.appendix !== 'skip',
    skipReferences: rules.sectionRules?.references === 'skip',
    skipTrailing:
      rules.sectionRules?.acknowledgments === 'skip' &&
      rules.sectionRules?.appendix === 'skip',
  };
}
