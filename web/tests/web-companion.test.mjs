import test from 'node:test';
import assert from 'node:assert/strict';

import { WebAudioCache } from '../src/cache.js';
import {
  DEFAULT_PALETTE_ID,
  DEFAULT_THEME_MODE,
  getPaletteById,
  SITE_PALETTES,
} from '../src/palettes.js';
import {
  buildSanitizedChunksFromPages,
  cleanAcademicText,
  formatMandatoryChunkZero,
  prepareSpokenText,
} from '../src/sanitizer.js';

test('Web Companion shares Pure White #FFFFFF default, True AMOLED #000000 dark mode, and all 10 siwakotiutsav.com.np palettes', () => {
  assert.equal(DEFAULT_PALETTE_ID, 'prism');
  assert.equal(DEFAULT_THEME_MODE, 'light');
  assert.equal(SITE_PALETTES.length, 10);

  for (const palette of SITE_PALETTES) {
    assert.equal(palette.light.bg, '#FFFFFF');
    assert.equal(palette.dark.bg, '#000000');
    assert.ok(palette.light.highlightFill.startsWith('rgba('));
    assert.ok(palette.dark.highlightFill.startsWith('rgba('));
  }

  const prism = getPaletteById('prism');
  assert.equal(prism.label, 'Prism');
  assert.deepEqual(prism.stripe, ['#1A73E8', '#1E8E3E', '#F9AB00', '#D93025']);
});

test('Web Academic Sanitizer enforces Chunk 0 rule, strips citations/hyphens/tables/references, preserves two-column order and exact bounding boxes', () => {
  assert.equal(
    formatMandatoryChunkZero('Deep Sleep Models', ['Utsav Siwakoti¹*', 'Jane Doe²']),
    'Deep Sleep Models. By Utsav Siwakoti et al.'
  );
  assert.equal(
    formatMandatoryChunkZero('Single Author Note', ['Marie Curie¹']),
    'Single Author Note. By Marie Curie.'
  );

  assert.equal(
    cleanAcademicText('The trans-\nformer achieved 94.5% [12, 14] in trials¹² (Smith et al., 2020).'),
    'The transformer achieved 94.5% in trials.'
  );
  assert.equal(
    prepareSpokenText('See Fig. 2, Eq. 3, and Sec. 4 vs. baseline.'),
    'See Figure 2, Equation 3, and Section 4 versus baseline.'
  );

  const mockPages = [
    {
      pageNumber: 1,
      lines: [
        { text: 'Multi-Column Sleep Foundation Models', left: 0.1, top: 0.06, right: 0.9, bottom: 0.1, fontSize: 18 },
        { text: 'Utsav Siwakoti, Jane Doe, Alex Chen', left: 0.15, top: 0.12, right: 0.85, bottom: 0.14, fontSize: 11 },
        { text: 'University of Kansas · utsav@example.edu · ORCID 0000-0001-2345-6789', left: 0.15, top: 0.15, right: 0.85, bottom: 0.17, fontSize: 9 },
        // Left column (col 1)
        { text: 'Abstract', left: 0.08, top: 0.22, right: 0.46, bottom: 0.24, fontSize: 12 },
        { text: 'Left column sentence one [12].', left: 0.08, top: 0.26, right: 0.46, bottom: 0.28, fontSize: 10 },
        { text: 'Left column sentence two.', left: 0.08, top: 0.30, right: 0.46, bottom: 0.32, fontSize: 10 },
        { text: '1. Introduction', left: 0.08, top: 0.36, right: 0.46, bottom: 0.38, fontSize: 12 },
        // Right column (col 2)
        { text: 'Right column body prose (Jones & Lee, 2019).', left: 0.54, top: 0.22, right: 0.92, bottom: 0.24, fontSize: 10 },
        { text: 'Table 1: Benchmark F1 scores across cohorts.', left: 0.54, top: 0.30, right: 0.92, bottom: 0.32, fontSize: 10 },
        { text: '92.4 94.1 95.8 0.91 0.89', left: 0.54, top: 0.34, right: 0.92, bottom: 0.36, fontSize: 9 },
        { text: 'References', left: 0.54, top: 0.50, right: 0.92, bottom: 0.52, fontSize: 12 },
        { text: '[12] Doe et al., Sleep Journal 2024.', left: 0.54, top: 0.54, right: 0.92, bottom: 0.56, fontSize: 9 },
      ],
    },
  ];

  const parsed = buildSanitizedChunksFromPages(mockPages);
  assert.equal(parsed.chunks[0].displayText, 'Multi-Column Sleep Foundation Models. By Utsav Siwakoti et al.');

  const allText = parsed.chunks.map((c) => c.displayText).join('\n');
  assert.ok(!allText.includes('Jane Doe'));
  assert.ok(!allText.includes('utsav@example.edu'));
  assert.ok(!allText.includes('ORCID'));
  assert.ok(!allText.includes('92.4 94.1'));
  assert.ok(!allText.includes('Sleep Journal'));

  // Left column precedes Right column
  const leftIdx = parsed.chunks.findIndex((c) => c.displayText.includes('Left column sentence one'));
  const rightIdx = parsed.chunks.findIndex((c) => c.displayText.includes('Right column body prose'));
  assert.ok(leftIdx > 0 && rightIdx > leftIdx);

  // Table summary highlights full table bounding box (including absorbed raw row bottom 0.36)
  const tblChunk = parsed.chunks.find((c) => c.kind === 'table');
  assert.ok(tblChunk);
  assert.equal(tblChunk.isFigureOrTable, true);
  assert.ok(Math.abs(tblChunk.rects[0].bottom - 0.36) < 0.001);
});

test('Web 2-Pass XY-Cut + Page-1 Tall-Box Gate preserves row-major 2x2 author grid and spanning bands', () => {
  const pageWithAuthorGrid = [
    {
      pageNumber: 1,
      lines: [
        { text: 'Multi-Modal EEG Foundation Models', left: 0.1, top: 0.05, right: 0.9, bottom: 0.09, fontSize: 18 },
        // 2x2 author grid (row 1: Utsav Siwakoti | Jane Doe; row 2: Alex Chen | Maria Garcia)
        { text: 'Utsav Siwakoti1*', left: 0.12, top: 0.11, right: 0.44, bottom: 0.13, fontSize: 11 },
        { text: 'Jane Doe2', left: 0.56, top: 0.11, right: 0.88, bottom: 0.13, fontSize: 11 },
        { text: 'Alex Chen1', left: 0.12, top: 0.14, right: 0.44, bottom: 0.16, fontSize: 11 },
        { text: 'Maria Garcia2', left: 0.56, top: 0.14, right: 0.88, bottom: 0.16, fontSize: 11 },
        // Two-column body above spanning figure
        { text: 'Abstract', left: 0.08, top: 0.20, right: 0.46, bottom: 0.22, fontSize: 12 },
        { text: 'Upper left sentence one.', left: 0.08, top: 0.24, right: 0.46, bottom: 0.26, fontSize: 10 },
        { text: 'Upper left sentence two.', left: 0.08, top: 0.28, right: 0.46, bottom: 0.30, fontSize: 10 },
        { text: 'Upper left sentence three.', left: 0.08, top: 0.32, right: 0.46, bottom: 0.34, fontSize: 10 },
        { text: '1. Introduction', left: 0.54, top: 0.20, right: 0.92, bottom: 0.22, fontSize: 12 },
        { text: 'Upper right sentence one.', left: 0.54, top: 0.24, right: 0.92, bottom: 0.26, fontSize: 10 },
        { text: 'Upper right sentence two.', left: 0.54, top: 0.28, right: 0.92, bottom: 0.30, fontSize: 10 },
        { text: 'Upper right sentence three.', left: 0.54, top: 0.32, right: 0.92, bottom: 0.34, fontSize: 10 },
        // Spanning figure banner
        { text: 'Figure 1: Cross-column attention architecture across cohorts.', left: 0.1, top: 0.46, right: 0.9, bottom: 0.49, fontSize: 10 },
        // Two-column body below spanning figure
        { text: 'Lower left methods sentence.', left: 0.08, top: 0.58, right: 0.46, bottom: 0.60, fontSize: 10 },
        { text: 'Lower right results sentence.', left: 0.54, top: 0.58, right: 0.92, bottom: 0.60, fontSize: 10 },
      ],
    },
  ];

  const parsed = buildSanitizedChunksFromPages(pageWithAuthorGrid);
  assert.equal(parsed.authors[0], 'Utsav Siwakoti');
  assert.equal(parsed.chunks[0].displayText, 'Multi-Modal EEG Foundation Models. By Utsav Siwakoti et al.');

  const ul = parsed.chunks.findIndex((c) => c.displayText.includes('Upper left sentence one'));
  const ur = parsed.chunks.findIndex((c) => c.displayText.includes('Upper right sentence one'));
  const fig = parsed.chunks.findIndex((c) => c.displayText.includes('Figure 1: Cross-column'));
  const ll = parsed.chunks.findIndex((c) => c.displayText.includes('Lower left methods'));
  const lr = parsed.chunks.findIndex((c) => c.displayText.includes('Lower right results'));

  assert.ok(ul > 0 && ur > ul && fig > ur && ll > fig && lr > ll);
});

test('WebAudioCache saves full-paper manifest + audio chunks, restores on reopen, and respects Clear-on-Close mode', async () => {
  const fakeStorage = new Map();
  const storageShim = {
    getItem: (k) => (fakeStorage.has(k) ? fakeStorage.get(k) : null),
    setItem: (k, v) => fakeStorage.set(k, String(v)),
  };
  const cache = new WebAudioCache({ storage: storageShim, useIndexedDb: false });

  assert.equal(cache.ephemeralMode, true);
  const wav = new Uint8Array([82, 73, 70, 70]).buffer;

  // Save full-paper manifest + baked audio chunks
  const manifest = await cache.saveBakedChunk({
    pdfSha256: 'abc123',
    voiceId: 'af_heart',
    speed: 1.0,
    totalChunks: 2,
    chunkId: 0,
    chunk: {
      spokenText: 'Deep Sleep Models. By Utsav Siwakoti et al.',
      displayText: 'Deep Sleep Models. By Utsav Siwakoti et al.',
      rects: [{ pageNumber: 1, left: 0.1, top: 0.06, right: 0.9, bottom: 0.1 }],
      isFigureOrTable: false,
    },
    wavBuffer: wav,
  });
  assert.equal(manifest.completed_chunks, 1);
  assert.equal(manifest.total_chunks, 2);
  assert.equal(manifest.chunks[0].page_index, 1);

  const loadedManifest = await cache.getManifest('abc123', 'af_heart', 1.0);
  assert.ok(loadedManifest);
  assert.equal(loadedManifest.chunks[0].phrased_text, 'Deep Sleep Models. By Utsav Siwakoti et al.');

  const key = cache.makeKey('abc123', 'af_heart', 1.0, 0);
  assert.ok(await cache.get(key));

  // Clear-on-close wipes both audio chunks and manifest
  await cache.clearPdfAndAudioOnly();
  assert.equal(await cache.get(key), null);
  assert.equal(await cache.getManifest('abc123', 'af_heart', 1.0), null);
});

import {sortLinesColumnAware} from '../src/sanitizer.js';

test('Three sustained tracks stay ordered around a spanning heading', () => {
  const lines = [];
  for (let i=0; i<6; i++) for (const left of [.06,.37,.69]) {
    lines.push({text:'Column '+left, left, right:left+.24, top:.1+i*.1, bottom:.12+i*.1});
  }
  lines.push({text:'Discussion',left:.05,right:.95,top:.35,bottom:.37});
  assert.deepEqual(sortLinesColumnAware(lines).map(l=>l.left),
    [.06,.06,.06,.37,.37,.37,.69,.69,.69,.05,.06,.06,.06,.37,.37,.37,.69,.69,.69]);
});

test('Scientific readings preserve display math and unknown notation', () => {
  assert.equal(prepareSpokenText(cleanAcademicText('E = mc²')), 'E equals m c squared');
  assert.equal(prepareSpokenText('3 × 10⁻⁴'), '3 times ten to the negative 4');
  assert.equal(prepareSpokenText('∫ f(x) dx'), '∫ f(x) dx');
});

test('Repeated margins are removed while page-spanning sentence retains both rectangles', () => {
  const line = (text,top,fontSize=11)=>({text,top,bottom:top+.02,left:.1,right:.85,fontSize});
  const pages = [
    {pageNumber:1,lines:[line('Running Journal',.01),line('Testing Light',.1,22),line('Abstract',.18),line('We report a new',.88)]},
    {pageNumber:2,lines:[line('Running Journal',.01),line('measurement of light.',.1),line('Figure 1. Test.',.3),
      line('1 Additional detail.',.87,8),line('References',.91),line('Some bibliography.',.94)]}
  ];
  const chunks=buildSanitizedChunksFromPages(pages,{figures:false}).chunks;
  assert.deepEqual(chunks.find(c=>c.displayText.includes('measurement')).rects.map(r=>r.pageNumber),[1,2]);
  assert.doesNotMatch(chunks.map(c=>c.displayText).join(' '),/Journal|Figure|Additional|bibliography/);
  const all=buildSanitizedChunksFromPages(pages,{footnotes:true,skipReferences:false}).chunks.map(c=>c.displayText).join(' ');
  for(const token of ['Figure','Additional','bibliography']) assert.ok(all.includes(token));
});

test('Repeated sentence highlights advance to the next line', () => {
  const lines = ['Study of light', 'Abstract', 'We measured light.', 'We measured light.']
    .map((text,i)=>({text,left:.1,right:.9,top:.1+i*.03,bottom:.12+i*.03,fontSize:i?11:20}));
  const {chunks} = buildSanitizedChunksFromPages([{pageNumber:1,lines}]);
  assert.deepEqual(chunks.slice(-2).map(c=>c.rects[0].top), lines.slice(-2).map(l=>l.top));
});

import {durationMs,readyMs,targetMs} from '../src/reserve.js';
test('Smart reserve uses measured WAV seconds and stops at a hole',()=>{
  const wav=new ArrayBuffer(32044);
  const view=new DataView(wav);
  for(const [i,n] of [[0,0x52494646],[8,0x57415645],[12,0x666d7420],[36,0x64617461]]) view.setUint32(i,n);
  for(const [i,n] of [[4,32036],[16,16],[28,16000],[40,32000]]) view.setUint32(i,n,true);
  assert.equal(durationMs(wav),2000);
  assert.equal(durationMs(wav.slice(0,200)),0);
  assert.equal(readyMs(new Map([[0,wav],[2,wav]]),0),2000);
  assert.deepEqual([targetMs(.2,false),targetMs(.6,false),targetMs(1,false),targetMs(.2,true)],[35000,45000,60000,60000]);
});

import {regions,gridRows,explainEquation,tableRange} from '../src/paper.js';
test('Unequal double columns, full width caption, then three tracks',()=>{
  const rows=[];
  for(const cols of [[[.06,.31],[.33,.96]],[[.05,.28],[.32,.58],[.62,.94]]]){
    const base=rows.length ? .51:.2;
    for(let i=0;i<4;i++)cols.forEach(([left,right],c)=>rows.push({left,right,top:base+i*.024,bottom:base+i*.024+.016,text:'Track '+c+' row '+i}));
    if(base===.2)rows.push({left:.1,right:.9,top:.4,bottom:.43,text:'Figure 1: Overview.'});
  }
  const result=regions(rows);
  assert.deepEqual(result.map(l=>l.col),[0,0,0,0,1,1,1,1,undefined,0,0,0,0,1,1,1,1,2,2,2,2]);
});
test('Read source ranges only when numeric columns align',()=>{
  const rows=[{text:'Table 1: Outcomes',left:.1,right:.8,top:.2,bottom:.22}];
  for(const [i,pair] of [['Group','Score'],['A','9.5%'],['B','11%']].entries()){
    pair.forEach((text,c)=>rows.push({text,left:.1+.2*c,right:.2+.2*c,top:.23+i*.03,bottom:.25+i*.03}));
  }
  const grid=gridRows(rows).slice(1).map(l=>l.text);
  assert.match(tableRange(grid),/9.5% to 11%/);
  assert.equal(tableRange([...grid,'C|2']),'');
  assert.equal(tableRange([...grid,'C|2|3']),'');
});
test('Equation and figure switches remove narration without swallowing results',()=>{
  const pages=[{pageNumber:1,lines:['Study title','Abstract','Results were significant (p = 0.02).','E = mc²','Figure 1: Change over time.','We found no other effects.'].map((text,i)=>({text,left:.1,right:.9,top:.1+i*.1,bottom:.13+i*.1,fontSize:i?12:24}))}];
  const read=opts=>buildSanitizedChunksFromPages(pages,opts).chunks.map(c=>c.displayText).join(' ');
  assert.match(read({}),/speed of light/);
  assert.match(read({}),/Change over time/);
  assert.doesNotMatch(read({figures:false,equations:false}),/speed of light|Change over time|mc/);
  assert.match(read({figures:false,equations:false}),/0.02/);
  assert.equal(explainEquation('p = 0.005'),null);
  assert.equal(explainEquation('S = ∑ x (2)'),'Equation 2 contains a sum.');
});

import {cleanRaisedSpans} from '../src/paper.js';
import {dockProgress} from '../src/reserve.js';
test('Read all dash variants and preserve scientific powers',()=>{
  for(const dash of ['-','–','—','−']){
    assert.equal(prepareSpokenText('7'+dash+'10%'),'7 to 10 percent');
    assert.equal(prepareSpokenText('2020'+dash+'2024'),'2020 to 2024');
    assert.equal(prepareSpokenText('3.5'+dash+'4.2'),'3.5 to 4.2');
  }
  assert.equal(prepareSpokenText(cleanAcademicText('m² cm⁻³ 10^5 x^2')),'m squared cm to the power of minus 3 10 to the power of 5 x squared');
});
test('Baseline geometry distinguishes references from powers and ordinary numbers',()=>{
  const run=(text,left,bottom,fontSize)=>({text,left,right:left+.1,bottom,top:bottom-fontSize/800,fontSize});
  for(const ref of ['1','2,3','4–7']){
    const lines=cleanRaisedSpans([run('Studies',.05,.2,12),run(ref,.151,.193,7),run('10',.3,.2,12),run('5',.401,.193,7),run('6',.6,.2,7)]);
    assert.deepEqual(lines.map(l=>l.text),['Studies','10^5','6']);
  }
});
test('Abstract takes priority over unrelated front matter and bottom notes are optional',()=>{
  const line=(text,top,fontSize=11)=>({text,top,bottom:top+.02,left:.1,right:.9,fontSize});
  const pages=[{pageNumber:1,lines:[line('New Clinical Study',.06,23),line('Alice Smith & Bob Green',.12,13),line('Methods',.2),line('Received 21 May 2024',.24),line('Abstract: Results were reliable.',.31),line('1. Introduction',.4),line('This is the main text.',.5),line('Small explanatory note.',.88,8)]}];
  const read=footnotes=>buildSanitizedChunksFromPages(pages,{footnotes}).chunks.map(c=>c.displayText);
  assert.deepEqual(read(false).slice(0,2),['New Clinical Study. By Alice Smith et al.','Abstract']);
  assert.doesNotMatch(read(false).join(' '),/Bob|Received|Small explanatory/);
  assert.match(read(true).join(' '),/Small explanatory/);
});
test('Dock reports only contiguous seconds and separate playback and ready positions',()=>{
  const wav=new ArrayBuffer(32044), view=new DataView(wav);
  for(const [i,n] of [[0,0x52494646],[8,0x57415645],[12,0x666d7420],[36,0x64617461]])view.setUint32(i,n);
  for(const [i,n] of [[4,32036],[16,16],[28,16000],[40,32000]])view.setUint32(i,n,true);
  const audio=new Map([[1,wav],[3,wav]]);
  assert.deepEqual(dockProgress(0,4,.5,true,audio,false),{played:.125,ready:.5,label:'2s ready',low:true,secondsAhead:2,readyChunks:1});
  assert.equal(dockProgress(0,4,.5,true,audio,true).label,'Offline Ready');
});
