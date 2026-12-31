// One worker owns the model. Promote queued work, never interrupt a running kernel.
export class PriorityQueue {
  jobs = new Map();
  running = false;
  run(key, priority, action) {
    let job = this.jobs.get(key);
    if (job) {
      job.priority = Math.min(priority,job.priority);
      return job.result;
    }
    let resolve;
    const result = new Promise(done => {resolve=done;});
    this.jobs.set(key,{key,priority,action,result,resolve});
    void this.pump();
    return result;
  }
  async pump(){
    if(this.running)return;
    this.running=true;
    while(this.jobs.size){
      const next=[...this.jobs.values()].sort((a,b)=>a.priority-b.priority)[0];
      this.active=next;
      try { next.resolve(await next.action()); }
      catch { next.resolve(null); }
      this.active=null;
      if(this.jobs.get(next.key)===next)this.jobs.delete(next.key);
    }
    this.running=false;
  }
  dropPending(){
    for(const [key,job] of this.jobs){
      if(job===this.active || job.priority===3)continue;
      job.resolve(null);
      this.jobs.delete(key);
    }
  }
  cancel(){
    for(const job of this.jobs.values()) job.resolve(null);
    this.jobs.clear();
  }
}

export async function identity(text,voice,speed=1) {
  const spec=JSON.stringify(['kokoro-82m-v1.0/pcm-wav/v1',voice,speed,text]);
  const digest=await crypto.subtle.digest('SHA-256',new TextEncoder().encode(spec));
  return 'audio/'+Array.from(new Uint8Array(digest),x=>x.toString(16).padStart(2,'0')).join('');
}

// Schedule up to three decoded clips on one audio clock. No crossfade or trimming.
export class AudioClock {
  constructor(context,advance){
    this.ctx=context;
    this.advance=advance;
    this.nodes=[];
  }
  get duration(){return this.nodes[0]?.buffer.duration||0;}
  get currentTime(){return Math.max(0,Math.min(this.duration,this.ctx.currentTime-(this.nodes[0]?.startTime??0)));}
  get ended(){return !this.nodes.length;}
  pause(){return this.ctx.suspend();}
  play(){return this.ctx.resume();}
  stop(){
    for(const node of this.nodes){node.onended=null; node.stop();node.disconnect();}
    this.nodes=[];
  }
  append(buffer,index){
    const node=this.ctx.createBufferSource();
    node.buffer=buffer;
    node.index=index;
    node.connect(this.ctx.destination);
    const prev=this.nodes.at(-1);
    node.startTime=Math.max(this.ctx.currentTime,prev?prev.startTime+prev.buffer.duration:0);
    node.onended=()=>{
      if(this.nodes[0]!==node)return;
      this.nodes.shift();
      node.disconnect();
      this.advance(this.nodes[0]?.index);
    };
    this.nodes.push(node);
    node.start(node.startTime);
  }
}
