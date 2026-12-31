import test from 'node:test';
import assert from 'node:assert/strict';
import {applyMicroChunkStart,dockProgress,readyMs} from '../src/reserve.js';
import {PriorityQueue,identity,AudioClock} from '../src/session.js';
import {dictionary} from '../src/science.js';
import {buildSanitizedChunksFromPages as plan,cleanAcademicText,prepareSpokenText} from '../src/sanitizer.js';
import {WebAudioCache} from '../src/cache.js';

test('Opening clauses preserve normalized speech and anchors despite length differences',()=>{
  const displayText='The EEG signal was sampled at 125 Hz during the first controlled study; results did not exceed 2.5 mGy in the clinical group.';
  const spokenText=prepareSpokenText(displayText);
  const chunks=applyMicroChunkStart([{displayText,spokenText,sourceId:'a',kind:'sentence',pageNumber:2}],{maxChars:70});
  assert.equal(chunks.length,2);
  assert.equal(chunks.map(c=>c.spokenText).join(' '),spokenText);
  assert.equal(chunks.map(c=>c.displayText).join(' '),displayText);
  assert.equal(new Set(chunks.map(c=>c.sourceId)).size,2);
  assert.match(spokenText,/E E G.*hertz.*2.5 milligray/);
  assert.equal(applyMicroChunkStart([{displayText,spokenText:'Validated speech.'}],{maxChars:60})[0].spokenText,'Validated speech.');
});

test('Clinical intervals, isotope labels, MRI units, indexing and scientific notation survive',()=>{
  const s=cleanAcademicText('CI [1, 8], [1.2, 2.8] and x[2] were reported [12–14] (Smith, 2020).');
  assert.equal(s,'CI [1, 8], [1.2, 2.8] and x[2] were reported.');
  for(const [raw,expected] of [
    ['¹⁴C','14 C'],['MRI at 3 T','M R I at 3 tesla'],['8 MeV','8 mega electron volts'],
    ['2.5 µs','2.5 microseconds'],['5 m/s²','5 meters per second squared'],
    ['p < 0.05','p less than 0.05'],['−2 ± 0.1','minus 2 plus or minus 0.1'],
    ['4.5e-6','4.5 times 10 to the power of minus 6'],['10 GHz','10 gigahertz'],
  ])assert.equal(prepareSpokenText(raw),expected);
  assert.equal(dictionary('Nyquist = Nye quist\nC++ = see plus plus')('Nyquist C++'),'Nye quist see plus plus');
});

const row=(text,top,fontSize=11)=>({text,top,bottom:top+.015,fontSize,left:.09,right:.91});
test('Annotated astronomy, clinical and learning sections preserve content after author metadata',()=>{
  const pages=[{pageNumber:1,lines:[row('Study of X-ray flux',.06,22),row('Alice Smith and Tim Ng',.11,14),
    row('Theory',.18),row('We measured 7–10% of the flux.',.22),
    row('Experimental setup',.32),row('The university hospital measured 3 mGy in 2024.',.38),
    row('Dataset',.5),row('The CNN used 12 trials.',.55),
    row('References',.66),row('Smith et al. (2024).',.7),row('Appendix A',.75),row('Other results.',.8)]}];
  const chunks=plan(pages).chunks;
  assert.deepEqual(chunks.map(c=>c.displayText),['Study of X-ray flux. By Alice Smith et al.','Theory','We measured 7–10% of the flux.','Experimental setup','The university hospital measured 3 mGy in 2024.','Dataset','The CNN used 12 trials.']);
  assert.equal(chunks[2].rects[0].top,.22);
  assert.equal(chunks[2].sectionId,chunks[1].sourceId);
  assert.equal(chunks[2].originalText,'We measured 7–10% of the flux.');
  assert.match(plan(pages,{appendices:true}).chunks.at(-1).displayText,/Other results/);
  assert.deepEqual(plan([{pageNumber:1,lines:[]}]).chunks,[]);
});

test('Foreground promotion, cancellation and stale completions',async()=>{
  const q=new PriorityQueue(),calls=[];
  let release;
  const head=q.run('head',2,()=>new Promise(resolve=>release=resolve));
  const action=label=>()=>{calls.push(label);return label;};
  const offline=q.run('paper',3,action('offline'));
  const immediate=q.run('next',1,action('next'));
  const urgent=q.run('jump',2,action('jump'));
  assert.equal(q.run('jump',0,action('duplicate')),urgent);
  release(1);
  await Promise.all([head,offline,immediate,urgent]);
  assert.deepEqual(calls,['jump','next','offline']);
  const old=q.run('key',1,()=>new Promise(resolve=>release=resolve));
  q.cancel();
  const fresh=q.run('key',0,action('fresh'));
  release('old');
  assert.equal(await old,null);
  assert.equal(await fresh,'fresh');
  assert.equal(q.jobs.size,0);
});
test('Audio identities exclude position but separate speech, model speed and voice',async()=>{
  const a=await identity('alpha','af_heart');
  assert.equal(a,await identity('alpha','af_heart',1));
  for(const key of [identity('beta','af_heart'),identity('alpha','bm_george'),identity('alpha','af_heart',1.5)])assert.notEqual(await key,a);
  const cache=new WebAudioCache({useIndexedDb:false});
  for(let i=0;i<100;i++)cache.remember(i,new ArrayBuffer(40));
  assert.equal(cache.memory.size,32);
  const generation=cache.generation;
  await cache.clearPdfAndAudioOnly();
  assert.equal(await cache.commit(a,new ArrayBuffer(8),'test',generation),false);
  assert.equal(cache.memory.size,0);
});
test('Queue stops on invalid bytes and scales active time exactly once',()=>{
  const data=new ArrayBuffer(16044),v=new DataView(data);
  for(const [i,n] of [[0,0x52494646],[8,0x57415645],[12,0x666d7420],[36,0x64617461]])v.setUint32(i,n);
  for(const [i,n] of [[4,16036],[16,16],[28,16000],[40,16000]])v.setUint32(i,n,true);
  const b=new Map([[1,data],[2,data.slice(0,44)],[3,data]]);
  assert.equal(readyMs(b,1,500),1500);
  assert.equal(dockProgress(0,4,.5,true,b,false,500,1.5).secondsAhead,1);
});
test('Audio clock schedules exact ends and clears pending callbacks on seek',()=>{
  const starts=[],next=[];
  const clock=new AudioClock({currentTime:1,createBufferSource:()=>({start:t=>starts.push(t),stop(){},connect(){},disconnect(){}})},n=>next.push(n));
  clock.append({duration:.5},4);
  clock.append({duration:.3},5);
  assert.deepEqual(starts,[1,1.5]);
  clock.nodes[0].onended();
  assert.deepEqual(next,[5]);
  const last=clock.nodes[0];
  clock.stop();
  assert.equal(last.onended,null);
});
