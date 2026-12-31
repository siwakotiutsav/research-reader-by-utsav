const {chromium}=require('playwright-core'),{PDFDocument}=require('pdf-lib'),assert=require('node:assert/strict');
(async()=>{
const latency = Number(process.env.SYNTH_MS || 1100);
const inspectionMs = latency > 1200 ? 21000 : 18000;
const pdf=await PDFDocument.create();
for(let i=0;i<12;i++){
 const p=pdf.addPage([600,800]);
 if(!i){p.drawText('Science Paper',{x:50,y:720,size:24});p.drawText('Abstract',{x:50,y:670,size:16});}
 for(let j=0;j<16;j++)p.drawText('We measured the sample for trial '+(16*i+j+1)+'.',{x:50,y:620-j*31,size:12});
}
const buffer=Buffer.from(await pdf.save());
const browser=await chromium.launch({...(process.env.CHROMIUM?{executablePath:process.env.CHROMIUM}:{channel:process.env.BROWSER_CHANNEL || 'msedge'}),headless:true});
try{
for (const root of [process.env.BASELINE_DIST, 'web/dist'].filter(Boolean)) {
const page=await browser.newPage();
const errors=[];
page.on('pageerror',e=>errors.push(e.message));
page.setDefaultTimeout(8000);
page.on('pageerror',e=>console.log('error',e.message));
await page.route('**/*',route=>{
const path=new URL(route.request().url()).pathname;
if(!path.startsWith('/assets/')&&path!=='/')return route.abort();
if(path.includes('tts-worker'))return route.fulfill({contentType:'text/javascript',body:
"onmessage=e=>{if(e.data.type==='synthesize'){let a=new ArrayBuffer(16044),v=new DataView(a);for(const [i,n] of [[0,0x52494646],[8,0x57415645],[12,0x666d7420],[36,0x64617461]])v.setUint32(i,n);for(const [i,n] of [[4,16036],[16,16],[24,8000],[28,16000],[40,16000]])v.setUint32(i,n,true);for(const [i,n] of [[20,1],[22,1],[32,2],[34,16]])v.setUint16(i,n,true);for(let i=44;i<a.byteLength;i+=2)v.setInt16(i,3500*Math.sin(i*.1),true);setTimeout(()=>postMessage({type:'result',ok:true,requestId:e.data.requestId,wavBuffer:a})," + latency + ");}} "});
return route.fulfill({path:root+(path==='/'?'/index.html':path)});
});
await page.goto('https://reader.test/?readerMetrics');
await page.setInputFiles('#pdf-input',{name:'fixture.pdf',mimeType:'application/pdf',buffer});
await page.waitForFunction(()=>document.querySelectorAll('canvas').length===12);
// Both builds receive identical worker latency and PDF inspection time.
await page.waitForTimeout(inspectionMs);
const before = await page.evaluate(()=>window.readerMetrics.synthesisMs?.count || 0);
await page.click('#play-btn');
await page.waitForFunction(()=>window.readerMetrics.transitionMs?.count >= 6, null, {timeout:35000});
const prior = await page.evaluate(() => readerMetrics.playToPlayingMs);
await page.click("#prev-btn");
await page.waitForFunction(n => readerMetrics.playToPlayingMs.count > n, prior.count);
console.log("back jump ms", await page.evaluate(n => readerMetrics.playToPlayingMs.total - n, prior.total));
await page.click('#stop-btn');
const summary=await page.evaluate(()=>window.readerMetrics);
console.log(JSON.stringify({root,latency,inspectionMs,before,misses:summary.bufferMiss?.count || 0,
  playToPlayingMs:prior.mean,transitionMs:summary.transitionMs.mean,
  transitions:summary.transitionMs.count}));
assert.deepEqual(errors,[]);
if (root==='web/dist') {
  if (latency===1100) assert(before>=13 && before<=16);
  else assert(before > 6 && before <= Math.ceil(20000/latency));
  assert.equal(summary.bufferMiss?.count || 0,0);
}
await page.close();
}
}finally{await browser.close()}
})().catch(e=>{console.error(e);process.exitCode=1})
