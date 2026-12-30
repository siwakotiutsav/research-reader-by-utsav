// Kokoro PCM WAV duration. Walk RIFF chunks to tolerate optional metadata.
export function durationMs(wav) {
  if (!(wav instanceof ArrayBuffer) || wav.byteLength < 44) return 0;
  const view = new DataView(wav);
  if (view.getUint32(0) !== 0x52494646 || view.getUint32(8) !== 0x57415645) return 0;
  let rate = 0;
  for (let i = 12; i+8 <= wav.byteLength;) {
    const length = view.getUint32(i+4,true);
    if (i+8+length > wav.byteLength) return 0;
    const name = view.getUint32(i);
    if (name === 0x666d7420 && length >= 16) rate = view.getUint32(i+16,true);
    if (name === 0x64617461 && rate) return Math.round(1000*length/rate);
    i += 8+length+(length%2);
  }
  return 0;
}

export function readyMs(buffer, first) {
  let ms = 0;
  for (let i = first; i < first+32 && buffer.has(i); i++) ms += durationMs(buffer.get(i));
  return ms;
}

export function targetMs(ratio, missed) {
  if (missed || ratio >= .85) return 60000;
  return ratio >= .45 ? 40000 : 25000;
}

export function dockProgress(index,count,fraction,started,buffer,offline) {
  const first=index+Number(started);
  let end=first, ms=0;
  while(end<count && buffer.has(end)){
    const duration=durationMs(buffer.get(end));
    if(!duration)break;
    ms+=duration;
    end++;
  }
  const played=count?Math.min(1,(index+fraction)/count):0;
  return {played,ready:offline?1:end>first?end/count:played,
    label:offline?'Offline Ready':Math.floor(ms/1000)+'s ready',low:!offline&&ms<10000};
}
