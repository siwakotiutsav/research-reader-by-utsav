import test from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { resolve } from 'node:path';

import { buildSanitizedChunksFromPages } from '../src/sanitizer.js';

test('v4.2.1 multi-page PDF queues ALL pages (1..3), flows continuously, and stops at References', () => {
  const pages = [
    {
      pageNumber: 1,
      lines: [
        { text: 'Multi-Page Sleep Decoding', left: 0.1, top: 0.06, right: 0.9, bottom: 0.10, fontSize: 18 },
        { text: 'Utsav Siwakoti, Jane Doe, Alex Chen', left: 0.1, top: 0.12, right: 0.9, bottom: 0.14, fontSize: 11 },
        { text: 'Corresponding author: utsav@example.edu · College of Engineering', left: 0.1, top: 0.15, right: 0.9, bottom: 0.17, fontSize: 9 },
        { text: 'Preprint submitted to Journal · DOI: 10.1234/abc · CC-BY 4.0', left: 0.1, top: 0.18, right: 0.9, bottom: 0.20, fontSize: 8 },
        { text: 'Abstract', left: 0.1, top: 0.24, right: 0.45, bottom: 0.26, fontSize: 12 },
        { text: 'Page one abstract summary with 7–10% gains.', left: 0.1, top: 0.28, right: 0.9, bottom: 0.31, fontSize: 10 },
      ],
    },
    {
      pageNumber: 2,
      lines: [
        { text: 'Journal Header', left: 0.1, top: 0.02, right: 0.9, bottom: 0.04, fontSize: 9 },
        { text: '1. Methods', left: 0.1, top: 0.10, right: 0.5, bottom: 0.13, fontSize: 12 },
        { text: 'Page two methods describe the cohort clearly.', left: 0.1, top: 0.15, right: 0.9, bottom: 0.18, fontSize: 10 },
        { text: 'E = mc^2 (2)', left: 0.1, top: 0.25, right: 0.5, bottom: 0.28, fontSize: 10 },
      ],
    },
    {
      pageNumber: 3,
      lines: [
        { text: 'Journal Header', left: 0.1, top: 0.02, right: 0.9, bottom: 0.04, fontSize: 9 },
        { text: '2. Conclusion', left: 0.1, top: 0.10, right: 0.5, bottom: 0.13, fontSize: 12 },
        { text: 'Page three concludes with strong clinical evidence.', left: 0.1, top: 0.15, right: 0.9, bottom: 0.18, fontSize: 10 },
        { text: 'References', left: 0.1, top: 0.40, right: 0.4, bottom: 0.43, fontSize: 12 },
        { text: '[1] Smith et al., Nature 2024.', left: 0.1, top: 0.45, right: 0.8, bottom: 0.48, fontSize: 9 },
      ],
    },
  ];

  const parsed = buildSanitizedChunksFromPages(pages, {
    skipReferences: true,
    skipHeadersFooters: true,
    equationMode: 'pointer',
  });

  // Strict Page-1 rule
  assert.equal(parsed.chunks[0].displayText, 'Multi-Page Sleep Decoding. By Utsav Siwakoti et al.');
  assert.equal(parsed.chunks[1].displayText, 'Abstract');

  // All 3 pages present in queue!
  const pageNumbers = new Set(parsed.chunks.map((c) => c.pageNumber));
  assert.ok(pageNumbers.has(1));
  assert.ok(pageNumbers.has(2));
  assert.ok(pageNumbers.has(3));

  const joined = parsed.chunks.map((c) => c.displayText).join('\n');
  assert.ok(!joined.includes('Jane Doe'));
  assert.ok(!joined.includes('Corresponding author'));
  assert.ok(!joined.includes('College of Engineering'));
  assert.ok(!joined.includes('Preprint submitted'));
  assert.ok(!joined.includes('CC-BY'));
  assert.ok(!joined.includes('Journal Header'));
  assert.ok(!joined.includes('Smith et al., Nature 2024'));
  assert.ok(joined.includes('Page two methods'));
  assert.ok(joined.includes('Page three concludes'));
  assert.ok(joined.includes('See equation 2 in the paper.'));
  assert.ok(parsed.chunks.some((c) => c.spokenText.includes('7 to 10 percent')));
});

test('v4.2.1 WebGPU requests high-performance adapter & Settings tab exposes all required controls', () => {
  const ttsWorker = readFileSync(resolve('src/tts-worker.js'), 'utf8');
  const layoutWorker = readFileSync(resolve('src/layout.worker.js'), 'utf8');
  const extWorker = readFileSync(resolve('../extension/src/tts-worker.js'), 'utf8');
  const html = readFileSync(resolve('index.html'), 'utf8');
  const mainJs = readFileSync(resolve('src/main.js'), 'utf8');
  const pkg = JSON.parse(readFileSync(resolve('package.json'), 'utf8'));

  assert.equal(pkg.version, '4.3.1');
  assert.ok(ttsWorker.includes("powerPreference: 'high-performance'"));
  assert.ok(layoutWorker.includes("powerPreference: 'high-performance'"));
  assert.ok(extWorker.includes("powerPreference: 'high-performance'"));
  assert.ok(!ttsWorker.includes('speech' + 'Synthesis'));
  assert.ok(!mainJs.includes('speech' + 'Synthesis'));

  // Dedicated Settings tab & all 4 sections present
  for (const id of [
    'open-settings-btn',
    'settings-dialog',
    'settings-theme-select',
    'settings-invert-pdf',
    'settings-palette-select',
    'settings-skip-footnotes',
    'settings-skip-references',
    'settings-skip-headers',
    'settings-captions-only',
    'settings-equation-mode',
    'settings-voice-select',
    'settings-speed-slider',
    'settings-buffer-slider',
    'settings-vision-mode',
    'settings-backend-badge',
    'settings-cache-status',
    'settings-clear-cache-btn',
  ]) {
    assert.ok(html.includes(`id="${id}"`), `Missing Settings element #${id}`);
  }

  // Layout worker protocol matches main.js
  assert.ok(mainJs.includes("type: 'detect'"));
  assert.ok(!mainJs.includes("type: 'detect-pages'"));
});
