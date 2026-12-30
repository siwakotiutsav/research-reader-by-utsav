/**
 * Summary Mode (5-Part Spoken Briefing) & Podcast Mode (Paragraph-by-Paragraph
 * Streaming) builders shared between `/web` and `/extension`.
 */

import { classifySectionKey, DEFAULT_READING_RULES } from './reading-rules.js';
import { prepareSpokenText } from './sanitizer.js';

function pickKeySentences(chunks, maxCount, preferNumbers = false) {
  if (chunks.length <= maxCount) return chunks.map((c) => c.displayText).join(' ');
  if (!preferNumbers) {
    return [...chunks.slice(0, maxCount - 1), chunks[chunks.length - 1]]
      .map((c) => c.displayText)
      .join(' ');
  }
  const scored = chunks.map((c, idx) => {
    const nums = (c.displayText.match(/\d+(?:\.\d+)?%?/g) || []).length;
    const kw = /\b(?:significant|outperform|improv|achiev|result|found|increas|decreas|reduc)\w*\b/i.test(
      c.displayText
    )
      ? 2
      : 0;
    return { idx, text: c.displayText, score: nums * 2 + kw };
  });
  scored.sort((a, b) => b.score - a.score);
  return scored
    .slice(0, maxCount)
    .sort((a, b) => a.idx - b.idx)
    .map((x) => x.text)
    .join(' ');
}

export function buildSummaryModeChunks(chunks = []) {
  if (!chunks.length) return [];
  const out = [];
  const titleChunk = chunks.find((c) => c.kind === 'title');
  if (titleChunk) {
    out.push({ ...titleChunk, id: out.length, modeRole: 'summary_title' });
  }

  const buckets = {
    abstract: [],
    introduction: [],
    results: [],
    discussion: [],
    conclusion: [],
  };
  let activeKey = null;
  for (const c of chunks) {
    if (c.kind === 'title') continue;
    if (c.kind === 'heading') {
      const k = classifySectionKey(c.displayText);
      if (k) activeKey = k;
      continue;
    }
    if (c.kind === 'sentence' && activeKey && buckets[activeKey]) {
      buckets[activeKey].push(c);
    }
  }

  // Part 2: Abstract (immediate)
  if (buckets.abstract.length > 0) {
    out.push({
      id: out.length,
      kind: 'heading',
      pageNumber: buckets.abstract[0].pageNumber,
      displayText: 'Abstract',
      spokenText: 'Abstract',
      rects: buckets.abstract[0].rects,
      modeRole: 'summary_heading',
    });
    for (const c of buckets.abstract) {
      out.push({ ...c, id: out.length, sectionTitle: 'Abstract', modeRole: 'summary_abstract' });
    }
  }

  const specs = [
    {
      role: 'summary_intro',
      heading: 'Introduction Summary',
      list: buckets.introduction,
      maxCount: 3,
      budget: '2-3',
      focus: 'problem and goal',
      preferNumbers: false,
    },
    {
      role: 'summary_results',
      heading: 'Results Summary',
      list: buckets.results,
      maxCount: 4,
      budget: '3-4',
      focus: 'key findings and exact numbers',
      preferNumbers: true,
    },
    {
      role: 'summary_discussion',
      heading: 'Discussion and Conclusion Summary',
      list: [...buckets.discussion, ...buckets.conclusion],
      maxCount: 3,
      budget: '2-3',
      focus: 'main takeaway and limitations',
      preferNumbers: false,
    },
  ];

  for (const spec of specs) {
    if (spec.list.length === 0) continue;
    const sourceText = spec.list.map((c) => c.displayText).join(' ');
    const lead = pickKeySentences(spec.list, spec.maxCount, spec.preferNumbers);
    out.push({
      id: out.length,
      kind: 'heading',
      pageNumber: spec.list[0].pageNumber,
      displayText: spec.heading,
      spokenText: spec.heading,
      rects: spec.list[0].rects,
      modeRole: 'summary_heading',
    });
    out.push({
      id: out.length,
      kind: 'sentence',
      pageNumber: spec.list[0].pageNumber,
      displayText: lead,
      spokenText: prepareSpokenText(lead),
      rects: spec.list[0].rects,
      sectionTitle: spec.heading,
      modeRole: spec.role,
      sourceTextForFactCheck: sourceText.slice(0, 2600),
      summaryBudgetHint: `${spec.budget}|${spec.focus}`,
    });
  }

  return out;
}

export function buildPodcastModeChunks(chunks = [], rules = DEFAULT_READING_RULES) {
  if (!chunks.length) return [];
  const twoHost = rules.podcastHostMode === 'twoHost';
  const out = [];
  let turn = 0;

  const titleChunk = chunks.find((c) => c.kind === 'title');
  if (titleChunk) {
    const intro = `Welcome to your research podcast. Today we explore ${titleChunk.displayText}`;
    out.push({
      ...titleChunk,
      id: out.length,
      displayText: intro,
      spokenText: prepareSpokenText(intro),
      sectionTitle: 'Podcast Intro',
      modeRole: 'podcast_intro',
      voiceIdOverride: 'af_heart',
    });
    turn = 1;
  }

  // Group contiguous body sentences into logical paragraphs (2–3 sentences each)
  let group = [];
  let activeSection = '';

  const flush = () => {
    if (group.length === 0) return;
    const text = group.map((c) => c.displayText).join(' ');
    const rects = group.flatMap((c) => c.rects || []);
    const voice = twoHost ? (turn % 2 === 0 ? 'af_heart' : 'am_michael') : 'af_heart';
    turn++;
    out.push({
      id: out.length,
      kind: 'sentence',
      pageNumber: group[0].pageNumber,
      displayText: text,
      spokenText: prepareSpokenText(text),
      rects,
      sectionTitle: activeSection,
      modeRole: 'podcast_paragraph',
      sourceTextForFactCheck: text,
      voiceIdOverride: voice,
    });
    group = [];
  };

  for (const c of chunks) {
    if (c.kind === 'title') continue;
    if (c.kind === 'heading') {
      flush();
      const key = classifySectionKey(c.displayText);
      if (key && rules.sectionRules?.[key] === 'skip') {
        activeSection = '';
        continue;
      }
      activeSection = c.displayText;
      const voice = twoHost ? (turn % 2 === 0 ? 'af_heart' : 'am_michael') : 'af_heart';
      turn++;
      const spoken = twoHost
        ? `Next up, ${c.spokenText}.`
        : `Let us look at ${c.spokenText}.`;
      out.push({
        ...c,
        id: out.length,
        spokenText: prepareSpokenText(spoken),
        sectionTitle: activeSection,
        modeRole: 'podcast_heading',
        voiceIdOverride: voice,
      });
      continue;
    }
    if (c.kind !== 'sentence') continue;
    group.push(c);
    if (group.length >= 3 || (group.length >= 2 && group[0].pageNumber !== c.pageNumber)) {
      flush();
    }
  }
  flush();

  return out;
}
