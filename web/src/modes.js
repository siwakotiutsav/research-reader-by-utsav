/**
 * Rebuilt 4-Part Summary Mode & 6-Segment Paper-Aware Podcast Mode
 * shared between `/web` and `/extension`.
 *
 * Uses `splitSanitizedSections` FIRST (before any AI call) so:
 * - Summary Mode NEVER stops after reading just the title.
 * - Podcast Mode produces a crisp, conversational 6-segment episode with zero
 *   raw table dumps, zero citation numbers, and zero verbatim full-paper reading.
 */

import { DEFAULT_READING_RULES } from './reading-rules.js';
import { prepareSpokenText, splitAcademicSentences } from './sanitizer.js';
import { scrubPodcastJunk, splitSanitizedSections } from './section-splitter.js';

function distillSentences(text, maxCount = 2, fallback = '') {
  const clean = scrubPodcastJunk(text);
  if (!clean) return fallback;
  const sents = splitAcademicSentences(clean).filter((s) => s.length >= 16);
  if (sents.length === 0) return fallback || clean;
  return sents.slice(0, maxCount).join(' ');
}

function pickKeyResults(text, maxCount = 4) {
  const clean = scrubPodcastJunk(text);
  if (!clean) return '';
  const sents = splitAcademicSentences(clean).filter((s) => s.length >= 16);
  if (sents.length <= maxCount) return sents.join(' ');
  const scored = sents.map((s, idx) => {
    const hasNum = /\d+(?:\.\d+)?%?/.test(s) ? 2 : 0;
    const kw = /\b(?:significant|outperform|improv|achiev|result|found|increas|decreas|reduc)\w*\b/i.test(s) ? 2 : 0;
    return { idx, s, score: hasNum + kw };
  });
  return scored
    .sort((a, b) => b.score - a.score)
    .slice(0, maxCount)
    .sort((a, b) => a.idx - b.idx)
    .map((x) => x.s)
    .join(' ');
}

/**
 * Strict 4-Part Summary Mode:
 * 1. Header (`<Title>. By <First Author> et al.`) — verbatim, instant
 * 2. Complete cleaned Abstract — verbatim, instant
 * 3. Results Summary — 3–4 plain-English spoken sentences
 * 4. Discussion & Conclusion Summary — 2–3 natural spoken sentences
 */
export function buildSummaryModeChunks(chunks = []) {
  if (!chunks.length) return [];
  const sec = splitSanitizedSections(chunks);
  const out = [];

  // Part 1: Header (Title + First Author et al., instant)
  out.push({
    id: out.length,
    kind: 'title',
    pageNumber: sec.titleChunk?.pageNumber || 1,
    displayText: sec.title,
    spokenText: prepareSpokenText(sec.title),
    rects: sec.titleChunk?.rects || [],
    sectionTitle: 'Title',
    modeRole: 'summary_title',
  });

  // Part 2: Complete cleaned Abstract (instant)
  if (sec.abstractText) {
    const absPage = sec.buckets.abstract[0]?.pageNumber || 1;
    out.push({
      id: out.length,
      kind: 'heading',
      pageNumber: absPage,
      displayText: 'Abstract',
      spokenText: 'Abstract',
      rects: sec.buckets.abstract[0]?.rects || [],
      modeRole: 'summary_heading',
    });
    for (const sent of splitAcademicSentences(sec.abstractText)) {
      const clean = scrubPodcastJunk(sent);
      if (!clean) continue;
      out.push({
        id: out.length,
        kind: 'sentence',
        pageNumber: absPage,
        displayText: clean,
        spokenText: prepareSpokenText(clean),
        rects: sec.buckets.abstract[0]?.rects || [],
        sectionTitle: 'Abstract',
        modeRole: 'summary_abstract',
      });
    }
  }

  // Part 3: Results Summary (AI / extractive fallback)
  const resultsSrc = sec.resultsText || sec.abstractText;
  if (resultsSrc) {
    const resPage = sec.buckets.results[0]?.pageNumber || sec.buckets.abstract[0]?.pageNumber || 1;
    const body = pickKeyResults(resultsSrc, 4);
    out.push({
      id: out.length,
      kind: 'heading',
      pageNumber: resPage,
      displayText: 'Results Summary',
      spokenText: 'Results Summary',
      rects: sec.buckets.results[0]?.rects || [],
      modeRole: 'summary_heading',
    });
    out.push({
      id: out.length,
      kind: 'sentence',
      pageNumber: resPage,
      displayText: body,
      spokenText: prepareSpokenText(body),
      rects: sec.buckets.results[0]?.rects || [],
      sectionTitle: 'Results Summary',
      modeRole: 'summary_results',
      sourceTextForFactCheck: resultsSrc.slice(0, 2600),
      summaryBudgetHint: '3-4|key results in plain English, at most 1-2 headline numbers spoken naturally',
    });
  }

  // Part 4: Discussion & Conclusion Summary (AI / extractive fallback)
  const discSrc = sec.discussionText || sec.introductionText || sec.abstractText;
  if (discSrc) {
    const discPage = sec.buckets.discussion[0]?.pageNumber || sec.buckets.introduction[0]?.pageNumber || 1;
    const body = distillSentences(discSrc, 3, discSrc);
    out.push({
      id: out.length,
      kind: 'heading',
      pageNumber: discPage,
      displayText: 'Discussion & Conclusion',
      spokenText: 'Discussion and Conclusion',
      rects: sec.buckets.discussion[0]?.rects || [],
      modeRole: 'summary_heading',
    });
    out.push({
      id: out.length,
      kind: 'sentence',
      pageNumber: discPage,
      displayText: body,
      spokenText: prepareSpokenText(body),
      rects: sec.buckets.discussion[0]?.rects || [],
      sectionTitle: 'Discussion & Conclusion',
      modeRole: 'summary_discussion',
      sourceTextForFactCheck: discSrc.slice(0, 2600),
      summaryBudgetHint: '2-3|what the findings mean and any stated limitations',
    });
  }

  return out;
}

/**
 * Concise, Paper-Aware 6-Segment Summarized Podcast Episode:
 * 1. Opening Hook
 * 2. The Context (from introduction)
 * 3. The Approach (from methods)
 * 4. Key Findings (from results)
 * 5. Big Picture & Caveats (from discussion)
 * 6. Quick Wrap-Up
 */
export function buildPodcastModeChunks(chunks = [], rules = DEFAULT_READING_RULES) {
  if (!chunks.length) return [];
  const sec = splitSanitizedSections(chunks);
  const twoHost = rules.podcastHostMode === 'twoHost';
  const voiceFor = (i) => (twoHost ? (i % 2 === 0 ? 'af_heart' : 'am_michael') : 'af_heart');

  const hookCore = distillSentences(
    sec.abstractText,
    1,
    'Today we unpack an exciting piece of new research.'
  );

  const specs = [
    {
      role: 'podcast_hook',
      title: '1. Opening Hook',
      page: sec.titleChunk?.pageNumber || 1,
      src: sec.abstractText,
      text: `Welcome to your research podcast. Today we explore ${sec.title} ${hookCore}`,
    },
    {
      role: 'podcast_context',
      title: '2. The Context',
      page: sec.buckets.introduction[0]?.pageNumber || 1,
      src: sec.introductionText || sec.abstractText,
      text: distillSentences(
        sec.introductionText || sec.abstractText,
        2,
        'Let us look at why this topic matters right now.'
      ),
    },
    {
      role: 'podcast_approach',
      title: '3. The Approach',
      page: sec.buckets.methods[0]?.pageNumber || 2,
      src: sec.methodsText || sec.abstractText,
      text: distillSentences(
        sec.methodsText || sec.abstractText,
        2,
        'The authors designed a clear study to test their core idea.'
      ),
    },
    {
      role: 'podcast_findings',
      title: '4. Key Findings',
      page: sec.buckets.results[0]?.pageNumber || 2,
      src: sec.resultsText || sec.abstractText,
      text: pickKeyResults(sec.resultsText || sec.abstractText, 3),
    },
    {
      role: 'podcast_takeaways',
      title: '5. Big Picture & Caveats',
      page: sec.buckets.discussion[0]?.pageNumber || 3,
      src: sec.discussionText || sec.abstractText,
      text: distillSentences(
        sec.discussionText || sec.abstractText,
        2,
        'These results point to practical takeaways while noting important caveats.'
      ),
    },
    {
      role: 'podcast_wrap',
      title: '6. Quick Wrap-Up',
      page: sec.buckets.discussion[0]?.pageNumber || 1,
      src: sec.discussionText || sec.abstractText,
      text: `To wrap up ${sec.title} ${distillSentences(sec.discussionText || sec.abstractText, 1, 'Thanks for listening.')}`,
    },
  ];

  return specs.map((spec, i) => {
    const clean = scrubPodcastJunk(spec.text);
    return {
      id: i,
      kind: 'sentence',
      pageNumber: spec.page,
      displayText: `${spec.title} — ${clean}`,
      spokenText: prepareSpokenText(clean),
      rects: [],
      sectionTitle: spec.title,
      modeRole: spec.role,
      sourceTextForFactCheck: scrubPodcastJunk(spec.src),
      voiceIdOverride: voiceFor(i),
    };
  });
}
