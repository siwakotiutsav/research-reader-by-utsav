const {chromium}=require('playwright-core'),{PDFDocument}=require('pdf-lib'),assert=require('node:assert/strict');
(async()=>{
const pdf=await PDFDocument.create();
for(let i=0;i<12;i++){
 const p=pdf.addPage([600,800]);
 if(!i){p.drawText('Science Paper',{x:50,y:720,size:24});p.drawText('Abstract',{x:50,y:670,size:16});}
 for(let j=0;j<16;j++)p.drawText('We measured the sample for trial '+(16*i+j+1)+'.',{x:50,y:620-j*31,size:12});
}
const buffer=Buffer.from(await pdf.save());
const browser=await chromium.launch({channel:process.env.BROWSER_CHANNEL || 'msedge',headless:true});
try{
for(const root of [process.env.BASELINE_DIST,'web/dist','web/dist',process.env.BASELINE_DIST,process.env.BASELINE_DIST,'web/dist']){
const page=await browser.newPage();
page.setDefaultTimeout(8000);
page.on('pageerror',e=>console.log('error',e.message));
await page.route('**/*',route=>{
const path=new URL(route.request().url()).pathname;
if(!path.startsWith('/assets/')&&path!=='/')return route.abort();
if(path.includes('tts-worker'))return route.fulfill({contentType:'text/javascript',body:
"onmessage=e=>{if(e.data.type==='synthesize'){let a=new ArrayBuffer(32044),v=new DataView(a);for(const [i,n] of [[0,0x52494646],[8,0x57415645],[12,0x666d7420],[36,0x64617461]])v.setUint32(i,n);for(const [i,n] of [[4,32036],[16,16],[24,8000],[28,16000],[40,32000]])v.setUint32(i,n,true);for(const [i,n] of [[20,1],[22,1],[32,2],[34,16]])v.setUint16(i,n,true);postMessage({type:'result',ok:true,requestId:e.data.requestId,wavBuffer:a});}} "});
return route.fulfill({path:root+(path==='/'?'/index.html':path)});
});
await page.goto('https://reader.test/?readerMetrics');
await page.evaluate(()=>{


  document.querySelector('#pdf-input').addEventListener('change',()=>window.start=performance.now(),true);
  const observer=new MutationObserver(()=>{
    if(document.querySelector('.highlight-box')&&!window.firstText)window.firstText=performance.now()-window.start;
    if(document.querySelectorAll('canvas').length===12&&!window.lastShell)window.lastShell=performance.now()-window.start;
  });
  observer.observe(document.body,{subtree:true,childList:true});
});
await page.setInputFiles('#pdf-input',{name:'fixture.pdf',mimeType:'application/pdf',buffer});
await page.waitForFunction(()=>window.lastShell);
await page.waitForTimeout(600);
console.log(root,await page.evaluate(()=>[firstText,lastShell,[...document.querySelectorAll('canvas')].reduce((n,c)=>n+c.width*c.height*4,0)]));
await page.close();
}
}finally{await browser.close()}
})().catch(e=>{console.error(e);process.exitCode=1})
