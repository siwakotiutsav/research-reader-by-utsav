import test from 'node:test';
import assert from 'node:assert/strict';
import { buildSanitizedChunksFromPages } from '../src/sanitizer.js';
import { watermarks } from '../src/reserve.js';

const line=(text,top,fontSize=10)=>({text,top,bottom:top+.018,left:.1,right:.8,fontSize});
const page=stamp=>({pageNumber:1,lines:[
  line(stamp,.02,8),line('Stellar Dynamics in Clusters',.09,19),
  line('Anna Blake¹, Sara Smith²',.14,12),
  line('Department of Physics, University of Sydney',.18),
  line('Corresponding author: anna@example.org',.21),
  line('Received 3 June 2020; accepted 12 July 2020',.24),
  line('Abstract',.3,14),line('Our sample contains seven bright stars.',.35),
]});
for(const stamp of ['arXiv:2401.12345v2','A&A 607, A44 (2017)','IEEE TRANSACTIONS ON SIGNAL PROCESSING','Nature | Vol 604 | 2022']){
  test('Front matter with '+stamp,()=>{
    const {chunks}=buildSanitizedChunksFromPages([page(stamp)]);
    assert.deepEqual(chunks.map(c=>c.displayText),[
      'Stellar Dynamics in Clusters. By Anna Blake et al.','Abstract','Our sample contains seven bright stars.'
    ]);
  });
}

test('Page masks reach the actual narration queue and respect reading rules',()=>{
  const lines=[line('Noisy legend',.12),line('Figure 2: Stellar masses.',.2),
    line('Raw cell contents',.31),line('unreadable glyph',.4),line('(12)',.43),
    line('Footnote clutter',.52),line('We confirmed the result.',.61)];
  const boxes=['picture','caption','table','formula','formula_number','footnote']
    .map((layoutClass,i)=>({...lines[i],layoutClass}));
  boxes[3].bottom=.46;
  boxes[4].left=.81;boxes[4].right=.88;
  lines[4].left=.81;lines[4].right=.88;
  const parse=options=>buildSanitizedChunksFromPages([page('arXiv:2401.12345'),{pageNumber:2,lines,boxes}],options)
    .chunks.filter(c=>c.pageNumber===2).map(c=>c.displayText).join(' ');
  assert.equal(parse(),'Figure summary: Figure 2: Stellar masses. See equation 12 in the paper. We confirmed the result.');
  assert.equal(parse({figures:false,equations:false}),'We confirmed the result.');
});

test('Default reserve refills as soon as playback consumes audio',()=>{
  const {low,high}=watermarks(60,.5,false,8);
  assert.equal(high,60000);
  assert.equal(low,59999);
});
