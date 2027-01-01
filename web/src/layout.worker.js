// Deterministic geometry with explicit DocLayout-YOLO fallback diagnostics.
const CPU_THREAD_CAP = 1;
const DOCLAYOUT_INPUT_SIZE = 1024;
const DOCLAYOUT_MIN_CONF = 0.25;
const activeBackend = 'geometry';
async function probeWebGpu() {
  if (typeof navigator !== 'undefined' && 'gpu' in navigator) {
    try {
      const adapter = await navigator.gpu.requestAdapter({ powerPreference: 'high-performance' });
      if (adapter) {

        return 'webgpu';
      }
    } catch {
      // fall through to CPU-capped mode
    }
  }

  return 'cpu';
}

self.onmessage = async (event) => {
  const msg = event.data || {};
  if (msg.type === 'init') {
    if (msg.probe) await probeWebGpu();
    self.postMessage({
      type: 'ready',
      threads: CPU_THREAD_CAP,
      backend: activeBackend,
      model: null,
      inputSize: DOCLAYOUT_INPUT_SIZE,
      minConf: DOCLAYOUT_MIN_CONF,
      mode: 'hybrid-xy-cut',
    });
    return;
  }

  if(msg.type==='vision'){
    try{
      const {detect}=await import('./vision.js');
      const boxes=await detect(msg.bitmap);
      self.postMessage({type:'vision',requestId:msg.requestId,boxes});
    }catch(error){
      self.postMessage({type:'vision',requestId:msg.requestId,error:String(error)});
    }finally{msg.bitmap.close();}
    return;
  }
  if (msg.type === 'detect') {
    const { requestId, pageNumber, lines = [] } = msg;
    const boxes = classifyLinesAsLayoutBoxes(pageNumber, lines);
    self.postMessage({
      type: 'diagnostic',
      pageNumber,
      message: `Page ${pageNumber} fell back from DocLayout-YOLO ONNX (geometry mode) to 2-Pass XY-Cut geometry (input=${DOCLAYOUT_INPUT_SIZE}, minConf=${DOCLAYOUT_MIN_CONF}).`,
    });
    self.postMessage({
      type: 'result',
      requestId, documentId: msg.documentId,
      pageNumber,
      threads: CPU_THREAD_CAP,
      backend: activeBackend,
      fallback: 'xy-cut',
      boxes,
    });
  }
};

function classifyLinesAsLayoutBoxes(pageNumber, lines) {
  if (!Array.isArray(lines) || lines.length === 0) return [];
  const sizes = lines.map((l) => l.fontSize || 10).sort((a, b) => a - b);
  const medianFont = sizes[Math.floor(sizes.length / 2)] || 10;
  const maxFont = Math.max(...sizes, 10);

  return lines.map((l) => {
    const t = String(l.text || '').trim();
    const font = l.fontSize || 10;
    let layoutClass = 'text';

    if (pageNumber === 1 && l.top < 0.35 && font >= maxFont * 0.88) {
      layoutClass = 'title';
    } else if (l.top < 0.065 && /^\d+$|^[A-Za-z].{0,80}$/.test(t) && font <= medianFont) {
      layoutClass = 'page_header';
    } else if (l.bottom > 0.935) {
      layoutClass = 'page_footer';
    } else if (l.bottom > 0.83 && font < medianFont * 0.88) {
      layoutClass = 'footnote';
    } else if (/^(?:fig(?:ure)?\.?\s*\d|table\s*\d|tab\.?\s*\d)/i.test(t)) {
      layoutClass = 'caption';
    } else if (/^[=≈∑∫]|\\(?:frac|sum|int)\b/.test(t) || (/[=∑∫]/.test(t) && /\(\s*\d+(?:\.\d+)?[a-z]?\s*\)$/.test(t))) {
      layoutClass = 'formula';
    } else if (/\|.*\|/.test(t)) {
      layoutClass = 'table';
    } else if (/^(?:\d+(?:\.\d+)*|[IVXLCDM]+)\.?\s+[A-Z]/.test(t) && t.length < 90) {
      layoutClass = 'section_header';
    } else if (/^[-•*]\s+/.test(t)) {
      layoutClass = 'list_item';
    }

    return {
      pageNumber,
      layoutClass,
      left: l.left,
      top: l.top,
      right: l.right,
      bottom: l.bottom,
      col: l.col || 0,
      confidence: null,
    };
  });
}
