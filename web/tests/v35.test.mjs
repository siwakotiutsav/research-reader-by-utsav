import test from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { resolve } from 'node:path';

import { buildPodcastModeChunks, buildSummaryModeChunks } from '../src/modes.js';
import { scrubPodcastJunk, splitSanitizedSections } from '../src/section-splitter.js';

const MOCK_CHUNKS_NO_ABSTRACT_HEADING = [
  { id: 0, kind: 'title', pageNumber: 1, displayText: 'Solar Microgrid Study. By Utsav Siwakoti et al.', spokenText: 'Solar Microgrid Study' },
  { id: 1, kind: 'sentence', pageNumber: 1, displayText: 'Forecasting improved by 7–10% [12] (Smith, 2020) https://example.com Fig. 2.', spokenText: 'Forecasting' },
  { id: 2, kind: 'heading', pageNumber: 1, displayText: '1. Background', spokenText: 'Background' },
  { id: 3, kind: 'sentence', pageNumber: 1, displayText: 'Rural grids struggle with intermittent solar supply.', spokenText: 'Rural grids' },
  { id: 4, kind: 'heading', pageNumber: 2, displayText: '2. Data and Observations', spokenText: 'Data' },
  { id: 5, kind: 'sentence', pageNumber: 2, displayText: 'We collected hourly irradiance data across twelve stations.', spokenText: 'Data' },
  { id: 6, kind: 'heading', pageNumber: 3, displayText: '3. Findings', spokenText: 'Findings' },
  { id: 7, kind: 'sentence', pageNumber: 3, displayText: 'Daily balancing error dropped across all seasons (p < 0.01).', spokenText: 'Error' },
  { id: 8, kind: 'heading', pageNumber: 4, displayText: '4. Implications', spokenText: 'Implications' },
  { id: 9, kind: 'sentence', pageNumber: 4, displayText: 'Extreme storms remain an important limitation.', spokenText: 'Storms' },
];

test('Section splitter falls back for missing Abstract heading and scrubs junk', () => {
  const sec = splitSanitizedSections(MOCK_CHUNKS_NO_ABSTRACT_HEADING);
  assert.ok(sec.abstractText.includes('7 to 10 percent'));
  assert.ok(!sec.abstractText.includes('[12]'));
  assert.ok(!sec.abstractText.includes('Smith'));
  assert.ok(!sec.abstractText.includes('https://'));
  assert.ok(!sec.abstractText.includes('Fig.'));
  assert.ok(sec.methodsText.includes('irradiance'));
  assert.ok(sec.resultsText.includes('balancing error'));
  assert.ok(sec.discussionText.includes('limitation'));
});

test('4-part Summary Mode never stops at Title', () => {
  const out = buildSummaryModeChunks(MOCK_CHUNKS_NO_ABSTRACT_HEADING);
  const roles = new Set(out.map((c) => c.modeRole));
  assert.ok(roles.has('summary_title'));
  assert.ok(roles.has('summary_abstract'));
  assert.ok(roles.has('summary_results'));
  assert.ok(roles.has('summary_discussion'));
});

test('6-segment Podcast Mode scrubs citations, URLs, and stats', () => {
  const out = buildPodcastModeChunks(MOCK_CHUNKS_NO_ABSTRACT_HEADING);
  assert.equal(out.length, 6);
  const joined = out.map((c) => c.spokenText).join(' ');
  assert.ok(!joined.includes('[12]'));
  assert.ok(!joined.includes('https://'));
  assert.ok(!joined.includes('p < 0.01'));
  assert.ok(!scrubPodcastJunk('Value [3] (Doe, 2021) Fig. 4 https://x.test').includes('Doe'));
});

test('playCurrentChunk synthesizes Priority 0 BEFORE starting background lookahead and logs t0-t3 timing', () => {
  const mainSrc = readFileSync(resolve('src/main.js'), 'utf8');
  assert.ok(mainSrc.includes('[RR Timing]'));
  const synthIdx = mainSrc.indexOf('wavBuf = await synthesizeChunkCached(currentIndex)');
  const fillIdx = mainSrc.indexOf('void fillLookaheadBuffer(currentIndex)', synthIdx - 400);
  assert.ok(synthIdx > 0 && fillIdx > synthIdx, 'Priority 0 synthesis must run before lookahead fill!');
});
