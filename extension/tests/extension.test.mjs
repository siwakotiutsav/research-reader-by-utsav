import test from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { resolve } from 'node:path';

import {
  buildChunksFromTextSelection,
  extractArticleFromDocument,
  isPdfUrl,
} from '../src/extractor.js';
import { DEFAULT_THEME_MODE, SITE_PALETTES } from '../../web/src/palettes.js';

test('Manifest V3 is valid and versioned 4.0.0 with sidePanel and contextMenus (zero Ollama host permission)', () => {
  const manifest = JSON.parse(readFileSync(resolve('manifest.json'), 'utf8'));
  assert.equal(manifest.manifest_version, 3);
  assert.equal(manifest.version, '4.0.0');
  assert.ok(manifest.permissions.includes('sidePanel'));
  assert.ok(manifest.permissions.includes('contextMenus'));
  assert.equal(manifest.side_panel.default_path, 'sidepanel.html');
  assert.equal(manifest.background.service_worker, 'background.js');
  assert.equal(manifest.host_permissions, undefined);

  const fx = JSON.parse(readFileSync(resolve('manifest.firefox.json'), 'utf8'));
  assert.equal(fx.manifest_version, 3);
  assert.equal(fx.version, '4.0.0');
  assert.ok(fx.browser_specific_settings?.gecko?.id);
});

test('PDF URL routing detects direct .pdf links and arXiv PDF paths', () => {
  assert.equal(isPdfUrl('https://example.org/paper.pdf'), true);
  assert.equal(isPdfUrl('https://arxiv.org/pdf/2501.01234'), true);
  assert.equal(isPdfUrl('https://arxiv.org/abs/2501.01234'), false);
  assert.equal(isPdfUrl('https://siwakotiutsav.com.np/blog'), false);
});

test('HTML article extraction supports Readability class and strips noise in fallback', () => {
  const fakeDoc = {
    title: 'Sample Research Blog',
    cloneNode() { return this; },
    querySelector(sel) {
      if (sel === 'h1') return { textContent: 'Neural Sleep Decoding' };
      return {
        cloneNode() { return this; },
        querySelectorAll(s) {
          if (s.includes('nav')) return [{ remove() { this.removed = true; } }];
          return [
            { tagName: 'P', textContent: 'We improved sleep decoding accuracy by 7–10% across cohorts.' },
            { tagName: 'P', textContent: 'Results remained consistent across independent hospitals.' },
          ];
        },
      };
    },
  };

  const fallback = extractArticleFromDocument(fakeDoc);
  assert.equal(fallback.title, 'Neural Sleep Decoding');
  assert.ok(fallback.chunks.some((c) => c.spokenText.includes('7 to 10 percent')));

  class MockReadability {
    constructor() {}
    parse() {
      return {
        title: 'Readability Title',
        byline: 'Utsav Siwakoti',
        textContent: 'First cleaned paragraph about transformer sleep models with strong numbers.\n\nSecond cleaned paragraph summarizing the findings.',
      };
    }
  }
  const withReadability = extractArticleFromDocument(fakeDoc, { ReadabilityClass: MockReadability });
  assert.equal(withReadability.title, 'Readability Title');
  assert.equal(withReadability.chunks[0].displayText, 'Readability Title. By Utsav Siwakoti.');
});

test('Text selection builder and shared themes work cleanly', () => {
  const sel = buildChunksFromTextSelection('Accuracy rose from 7–10% in trials [3].', 'Snippet');
  assert.equal(sel.chunks[0].displayText, 'Snippet.');
  assert.ok(sel.chunks[1].spokenText.includes('7 to 10 percent'));
  assert.equal(DEFAULT_THEME_MODE, 'light');
  assert.equal(SITE_PALETTES.length, 10);
});
