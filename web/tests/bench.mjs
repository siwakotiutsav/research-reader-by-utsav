import {buildSanitizedChunksFromPages as parse} from '../src/sanitizer.js';
import {performance} from 'node:perf_hooks';
const row=(text,left,top,width,fontSize=10)=>({text,left,right:left+width,top,bottom:top+.015,fontSize});
for(const kind of ['single','double','physics','tables','long','scan','notes']){
 const pages=Array.from({length:kind==='long'?100:4},(_,p)=>({pageNumber:p+1,lines:kind==='scan'?[]:[
 ...(p?[]:[row('Study of matter',.12,.08,.7,22),row('Abstract',.1,.14,.4)]),
 ...Array.from({length:kind==='double'?48:24},(_,i)=>row('We measured the sample under controlled conditions.',i>=24?.54:.06,.18+i%24*.027,kind==='double'?.4:.8)),
 row(({physics:'E = mc²',tables:'Table 1. Observations',notes:'References'})[kind]||'Results are consistent.',.1,.86,.7),
 row('Journal of Testing',.2,.96,.5)]}));
 const times=[];
 let count;
 for(let i=0;i<13;i++){
 const start=performance.now();
 count=parse(pages).chunks.length;
 if(i>=3)times.push(performance.now()-start);
 }
 times.sort((a,b)=>a-b);
 console.log(kind,count,((times[4]+times[5])/2).toFixed(3));
}