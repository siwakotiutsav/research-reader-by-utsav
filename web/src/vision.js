// The model runs in a separate layout worker. No PDF data leaves this device.
import { InferenceSession, Tensor, env } from 'onnxruntime-web/wasm';
const url='https://huggingface.co/wybxc/DocLayout-YOLO-DocStructBench-onnx/resolve/ee7c3d744e5c47c58e267044ac825f95abe69653/doclayout_yolo_docstructbench_imgsz1024.onnx';
const digest='fece9af02f618b603ff7921ccec6861d13e7e1f9830e091dfb7e8ad9311e5b21';
const labels=['title','text','margin','picture','caption','table','caption','footnote','formula','formula_number'];
let session;
async function load(){
  env.wasm.numThreads=1;
  env.wasm.wasmPaths={
    mjs:new URL('../node_modules/onnxruntime-web/dist/ort-wasm-simd-threaded.mjs',import.meta.url).href,
    wasm:new URL('../node_modules/onnxruntime-web/dist/ort-wasm-simd-threaded.wasm',import.meta.url).href,
  };
  const cache=await caches.open('rr-layout-v45');
  const saved=await cache.match(url);
  const response=saved||await fetch(url,{signal:AbortSignal.timeout(60000),credentials:'omit'});
  if(!response.ok)throw Error('Model unavailable');
  const data=await response.arrayBuffer();
  const actual=Array.from(new Uint8Array(await crypto.subtle.digest('SHA-256',data)),v=>v.toString(16).padStart(2,'0')).join('');
  if(actual!==digest){await cache.delete(url);throw Error('Layout checksum mismatch');}
  const model=await InferenceSession.create(data,{executionProviders:['wasm']});
  if(!saved)await cache.put(url,new Response(data)).catch(()=>{});
  return model;
}
export async function detect(bitmap){
  session??=load();
  const model=await session;
  const {width:w,height:h}=bitmap;
  const width=Math.ceil(w/32)*32,height=Math.ceil(h/32)*32;
  const x=Math.floor((width-w)/2),y=Math.floor((height-h)/2);
  const ctx=new OffscreenCanvas(width,height).getContext('2d');
  ctx.fillStyle='#727272';ctx.fillRect(0,0,width,height);
  ctx.drawImage(bitmap,x,y);
  const data=ctx.getImageData(0,0,width,height).data;
  const size=width*height,input=new Float32Array(3*size);
  for(let i=0;i<size;i++)for(let c=0;c<3;c++)input[c*size+i]=data[i*4+c]/255;
  const output=await model.run({images:new Tensor('float32',input,[1,3,height,width])});
  const result=output[model.outputNames[0]];
  if(result.dims.at(-1)!==6)throw Error('Unexpected layout tensor');
  const boxes=[],clamp=n=>Math.min(1,Math.max(0,n));
  for(let i=0;i<result.data.length;i+=6){
    const [l,t,r,b,confidence,cls]=result.data.subarray(i,i+6);
    if(!(confidence>=.25)||!labels[cls])continue;
    boxes.push({layoutClass:labels[cls],confidence,left:clamp((l-x)/w),right:clamp((r-x)/w),top:clamp((t-y)/h),bottom:clamp((b-y)/h)});
  }
  if(!boxes.length)throw Error('No confident layout boxes');
  return boxes;
}
