const {chromium}=require('playwright-core'),{PDFDocument}=require('pdf-lib'),assert=require('node:assert/strict');
(async()=>{
const pdf=await PDFDocument.create();
for(let i=0;i<12;i++){
 const p=pdf.addPage([600,800]);
 if(!i){p.drawText('Science Paper',{x:50,y:720,size:24});p.drawText('Abstract',{x:50,y:670,size:16});}
 for(let j=0;j<16;j++)p.drawText('We measured the sample for trial '+(16*i+j+1)+'.',{x:50,y:620-j*31,size:12});
}
const buffer=Buffer.from(await pdf.save());
const browser=await chromium.launch({...(process.env.CHROMIUM?{executablePath:process.env.CHROMIUM}:{channel:process.env.BROWSER_CHANNEL || 'msedge'}),headless:true});
try{
const page=await browser.newPage();
page.setDefaultTimeout(8000);
page.on('pageerror',e=>console.log('error',e.message));
await page.route('**/*',route=>{
const path=new URL(route.request().url()).pathname;
if(!path.startsWith('/assets/')&&path!=='/')return route.abort();
if(path.includes('tts-worker'))return route.fulfill({contentType:'text/javascript',body:
"onmessage=e=>{if(e.data.type==='synthesize'){let a=new ArrayBuffer(32044),v=new DataView(a);for(const [i,n] of [[0,0x52494646],[8,0x57415645],[12,0x666d7420],[36,0x64617461]])v.setUint32(i,n);for(const [i,n] of [[4,32036],[16,16],[24,8000],[28,16000],[40,32000]])v.setUint32(i,n,true);for(const [i,n] of [[20,1],[22,1],[32,2],[34,16]])v.setUint16(i,n,true);for(let i=44;i<a.byteLength;i+=2)v.setInt16(i,3500*Math.sin(i*.1),true);postMessage({type:'result',ok:true,requestId:e.data.requestId,wavBuffer:a});}} "});
return route.fulfill({path:'web/dist'+(path==='/'?'/index.html':path)});
});
await page.goto('https://reader.test/?readerMetrics');
await page.setInputFiles('#pdf-input',{name:'fixture.pdf',mimeType:'application/pdf',buffer});
await page.waitForFunction(()=>document.querySelectorAll('canvas').length===12);
await page.waitForFunction(()=>document.querySelector('#prebake-badge').textContent.includes('60 s ready'));
assert.equal(await page.textContent('#play-btn'),'Listen');
assert.equal(await page.evaluate(()=>window.readerMetrics.synthesisMs.count),30);
console.log(await page.evaluate(()=>[window.readerMetrics,document.querySelector('#position').max,[...document.querySelectorAll('canvas')].filter(c=>c.width>300).length]));
for(const width of [1366,768,390,320]){
 await page.setViewportSize({width,height:800});
 for(let i=0;i<2;i++){
 await page.click('#expand');
 const state=await page.evaluate(()=>{const bar=document.querySelector('footer'),main=document.querySelector('main');return [bar.scrollWidth-bar.clientWidth,main.getBoundingClientRect().bottom-bar.getBoundingClientRect().top,main.scrollWidth-main.clientWidth]});
 console.log(width,state);assert(state.every(n=>n<=1));
 }}
await page.evaluate(()=>document.querySelector('main').scrollTop=1900);
await page.click('#play-btn');
await page.waitForTimeout(450);
await page.click('#play-btn');
assert.equal(await page.textContent('#play-btn'),'Resume');
await page.click('#play-btn');
await page.click('#next-btn');
await page.waitForTimeout(350);
assert.equal(await page.evaluate(()=>document.querySelector('main').scrollTop),1900);
await page.check('#follow');
await page.waitForTimeout(850);
assert(await page.evaluate(()=>document.querySelector('main').scrollTop)<800);
await page.click('#stop-btn');
console.log('transport, stable, follow passed');
}finally{await browser.close()}
})().catch(e=>{console.error(e);process.exitCode=1})