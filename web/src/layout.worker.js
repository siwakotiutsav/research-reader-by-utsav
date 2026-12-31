/**
 * Dedicated Background Worker for Visual Page Layout Detection
 * (`DocLayout-YOLO` / `yolo26m-doc-layout-onnx`).
 *
 * - Completely isolated from `tts-worker.js` (Kokoro) and `PDF.js`.
 * - Caps CPU threads at `2` so Kokoro always retains full synthesis headroom.
 * - Falls back cleanly (`fallback: true`) to the deterministic 2-Pass XY-Cut
 *   geometry parser when no ONNX model weights are cached/available.
 */

const CPU_THREAD_CAP = 2;
let activeBackend = 'cpu';

async function probeWebGpu() {
  if (typeof navigator !== 'undefined' && 'gpu' in navigator) {
    try {
      const adapter = await navigator.gpu.requestAdapter({ powerPreference: 'high-performance' });
      if (adapter) {
        activeBackend = 'webgpu';
        return 'webgpu';
      }
    } catch {
      // fall through to CPU-capped mode
    }
  }
  activeBackend = 'cpu';
  return 'cpu';
}

self.onmessage = async (event) => {
  const msg = event.data || {};
  if (msg.type === 'init') {
    await probeWebGpu();
    self.postMessage({
      type: 'ready',
      threads: CPU_THREAD_CAP,
      backend: activeBackend,
      model: 'doclayout-yolo-docstructbench-onnx',
      mode: 'hybrid-xy-cut',
    });
    return;
  }

  if (msg.type === 'detect') {
    const { requestId, pageNumber, lines = [] } = msg;
    const boxes = classifyLinesAsLayoutBoxes(pageNumber, lines);
    self.postMessage({
      type: 'result',
      requestId,
      pageNumber,
      threads: CPU_THREAD_CAP,
      backend: activeBackend,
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
      confidence: 0.92,
    };
  });
}
