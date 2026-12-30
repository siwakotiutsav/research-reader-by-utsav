import {buildSanitizedChunksFromPages as parse} from '../src/sanitizer.js';
import {pathToFileURL} from 'node:url';
const {buildSanitizedChunksFromPages: baseline} = await import(pathToFileURL(process.argv[2]));
import {performance} from 'node:perf_hooks';
const row=(text,left,top,width,fontSize=10)=>({text,left,right:left+width,top,bottom:top+.015,fontSize});
for(const kind of ['single','double','physics','tables','long','scan','notes']){
 const pages=Array.from({length:kind==='long'?100:4},(_,p)=>({pageNumber:p+1,lines:kind==='scan'?[]:[
 ...(p?[]:[row('Study of matter',.12,.08,.7,22),row('Abstract',.1,.14,.4)]),
 ...Array.from({length:kind==='double'?48:24},(_,i)=>row('We measured the sample under controlled conditions.',i>=24?.54:.06,.18+i%24*.027,kind==='double'?.4:.8)),
 row(({physics:'E = mc²',tables:'Table 1. Observations',notes:'References'})[kind]||'Results are consistent.',.1,.86,.7),
 row('Journal of Testing',.2,.96,.5)]}));
 const times=[[],[]];
 let count;
 for(let i=0;i<26;i++){ for(const fn of (i%2?[parse,baseline]:[baseline,parse])){
 const start=performance.now();
 count=fn(pages).chunks.length;
 if(i>=6)times[Number(fn===parse)].push(performance.now()-start);}
 }
 for(const t of times)t.sort((a,b)=>a-b);
 console.log(kind,times.map(t=>((t[9]+t[10])/2).toFixed(3)));
}