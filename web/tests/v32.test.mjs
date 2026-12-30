import test from 'node:test';
import assert from 'node:assert/strict';

import {
  detectVisitorPlatform,
  fetchLatestReleaseAssets,
  matchReleaseAssets,
  RELEASES_PAGE_URL,
} from '../src/downloads.js';
import { askGroundedQuestion, LocalBm25Index } from '../src/bm25.js';
import { verifyNumericGrounding } from '../src/factcheck.js';
import { buildPodcastModeChunks, buildSummaryModeChunks } from '../src/modes.js';
import { createReadingRulesPreset } from '../src/reading-rules.js';

const MOCK_ASSETS = [
  { name: 'ResearchReader-9.9.9-Windows-x64-Setup.exe', browser_download_url: 'https://example.com/win.exe' },
  { name: 'ResearchReader-9.9.9-macOS-AppleSilicon.dmg', browser_download_url: 'https://example.com/mac.dmg' },
  { name: 'ResearchReader-9.9.9-Ubuntu-x64.deb', browser_download_url: 'https://example.com/linux-x64.deb' },
  { name: 'ResearchReader-9.9.9-Ubuntu-ARM64.deb', browser_download_url: 'https://example.com/linux-arm64.deb' },
  { name: 'ResearchReader-9.9.9-Android-arm64.apk', browser_download_url: 'https://example.com/app-arm64.apk' },
  { name: 'ResearchReader-9.9.9-Android-armeabi-v7a.apk', browser_download_url: 'https://example.com/app-v7.apk' },
  { name: 'ResearchReader-9.9.9-Browser-Extension.zip', browser_download_url: 'https://example.com/ext.zip' },
];

test('Hardware-aware platform detection matches Windows, macOS, Linux and Android', () => {
  assert.equal(detectVisitorPlatform({ userAgent: 'Mozilla/5.0 (Windows NT 10.0; Win64; x64)' }), 'windows');
  assert.equal(detectVisitorPlatform({ userAgent: 'Mozilla/5.0 (Macintosh; Intel Mac OS X 14_0)' }), 'macos');
  assert.equal(detectVisitorPlatform({ userAgent: 'Mozilla/5.0 (X11; Linux x86_64)' }), 'linux');
  assert.equal(detectVisitorPlatform({ userAgent: 'Mozilla/5.0 (Linux; Android 15; Pixel 10 Pro)' }), 'android');
});

test('Dynamic GitHub Releases matching picks OS assets and extension zip without hardcoded filenames', async () => {
  const winMatch = matchReleaseAssets(MOCK_ASSETS, { platform: 'windows', arch: 'x64' });
  assert.equal(winMatch.primaryAsset.name, 'ResearchReader-9.9.9-Windows-x64-Setup.exe');
  assert.equal(winMatch.extensionAsset.name, 'ResearchReader-9.9.9-Browser-Extension.zip');

  const linuxArm = matchReleaseAssets(MOCK_ASSETS, { platform: 'linux', arch: 'arm64' });
  assert.equal(linuxArm.primaryAsset.name, 'ResearchReader-9.9.9-Ubuntu-ARM64.deb');

  const androidArm = matchReleaseAssets(MOCK_ASSETS, { platform: 'android', arch: 'arm64' });
  assert.equal(androidArm.primaryAsset.name, 'ResearchReader-9.9.9-Android-arm64.apk');

  const failed = await fetchLatestReleaseAssets({
    fetchImpl: async () => ({ ok: false, status: 403 }),
  });
  assert.equal(failed.ok, false);
  assert.equal(failed.fallbackUrl, RELEASES_PAGE_URL);
});

test('Summary Mode, Podcast Mode, BM25 Grounded Q&A, Numeric Verifier & Reading Rules work end-to-end', async () => {
  const chunks = [
    { id: 0, kind: 'title', pageNumber: 1, displayText: 'Sleep Study. By Utsav Siwakoti et al.', spokenText: 'Sleep Study', rects: [] },
    { id: 1, kind: 'heading', pageNumber: 1, displayText: 'Abstract', spokenText: 'Abstract', rects: [] },
    { id: 2, kind: 'sentence', pageNumber: 1, displayText: 'Accuracy improved by 7–10% on 1,200 subjects.', spokenText: 'Accuracy improved', rects: [] },
    { id: 3, kind: 'heading', pageNumber: 1, displayText: '1. Introduction', spokenText: 'Introduction', rects: [] },
    { id: 4, kind: 'sentence', pageNumber: 1, displayText: 'Automated sleep scoring reduces clinician burden.', spokenText: 'Automated sleep scoring', rects: [] },
    { id: 5, kind: 'heading', pageNumber: 2, displayText: '2. Results', spokenText: 'Results', rects: [] },
    { id: 6, kind: 'sentence', pageNumber: 2, displayText: 'Our model achieved 94.5% F1 score overall.', spokenText: 'Our model achieved', rects: [] },
    { id: 7, kind: 'heading', pageNumber: 3, displayText: '3. Discussion', spokenText: 'Discussion', rects: [] },
    { id: 8, kind: 'sentence', pageNumber: 3, displayText: 'Main limitation is small pediatric sample size.', spokenText: 'Main limitation', rects: [] },
  ];

  const summary = buildSummaryModeChunks(chunks);
  assert.ok(summary.some((c) => c.modeRole === 'summary_title'));
  assert.ok(summary.some((c) => c.modeRole === 'summary_abstract'));
  assert.ok(summary.some((c) => c.modeRole === 'summary_intro'));
  assert.ok(summary.some((c) => c.modeRole === 'summary_results'));
  assert.ok(summary.some((c) => c.modeRole === 'summary_discussion'));

  const podcastRules = { ...createReadingRulesPreset('podcast'), podcastHostMode: 'twoHost' };
  const podcast = buildPodcastModeChunks(chunks, podcastRules);
  const voices = new Set(podcast.map((c) => c.voiceIdOverride));
  assert.ok(voices.has('af_heart') && voices.has('am_michael'));

  const check = verifyNumericGrounding({
    candidate: 'Accuracy improved by 7 to 10 percent. Latency dropped to 42 ms.',
    source: 'Accuracy improved by 7–10% on 1,200 subjects.',
    fallbackText: 'Fallback.',
  });
  assert.equal(check.isValid, false);
  assert.deepEqual(check.unverifiedNumbers, ['42']);
  assert.ok(check.verifiedText.includes('7 to 10 percent'));

  const bm25 = new LocalBm25Index();
  bm25.indexChunks(chunks);
  const qa = await askGroundedQuestion({
    question: 'What F1 score did the model achieve?',
    index: bm25,
    generate: async ({ temperature }) => {
      assert.equal(temperature, 0.0);
      return 'The model achieved 99.8% F1 score.';
    },
  });
  assert.equal(qa.isVerified, false);
  assert.ok(qa.answer.includes('94.5%'));
  assert.equal(qa.citations[0].pageIndex, 2);
});
