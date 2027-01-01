"""Exercise real-time refill with unique text, a delayed worker and GPU failure.
Run after npm run build with Playwright, Pillow and ReportLab. Set BROWSER=firefox for Firefox with a real-time audio sink.
"""

from pathlib import Path
from functools import partial
from http.server import SimpleHTTPRequestHandler, ThreadingHTTPServer
import io, os, shutil, threading
from reportlab.pdfgen.canvas import Canvas
from playwright.sync_api import sync_playwright
from dock_smoke import FAKE_WORKER

pdf = io.BytesIO()
doc = Canvas(pdf, pagesize=(600, 800))
for page in range(14):
    if page == 0:
        doc.setFont("Helvetica", 20)
        doc.drawString(45, 735, "Clinical Observations")
        doc.setFont("Helvetica", 14)
        doc.drawString(45, 685, "Abstract")
    doc.setFont("Helvetica", 12)
    for i in range(16):
        doc.drawString(
            45, 630 - i * 30, f"Researchers measured the sample from group {page*16+i}."
        )
    doc.showPage()
doc.save()
paper = dict(name="reserve.pdf", mimeType="application/pdf", buffer=pdf.getvalue())

# A hung WebGPU worker must be replaced. Shorten only its watchdog.
script = """
localStorage.setItem('rr-buffer-target','90');
localStorage.setItem('rr-backend','webgpu');
const delay=window.setTimeout;
window.setTimeout=(fn,ms,...args)=>delay(fn,ms===90000?350:ms,...args);
window.requests=[];
""" + FAKE_WORKER.replace(
    "if (data.type !== 'synthesize') return;",
    """
if (data.preference==='webgpu')return;
if(data.type==='init')postMessage({type:'ready',backend:'CPU/WASM q8'});
if(data.type!=='synthesize')return;
""",
).replace(
    "postMessage({type:'result',ok:true,requestId:data.requestId,wavBuffer});",
    """setTimeout(()=>postMessage({type:'result',ok:true,requestId:data.requestId,wavBuffer}),60);""",
).replace(
    "super(url,opts);",
    """super(url,opts);
const send=this.postMessage.bind(this);
this.postMessage=(msg,...args)=>{
 if(msg.type==='synthesize')requests.push([msg.preference,msg.text]);
 send(msg,...args);
};""",
)

with ThreadingHTTPServer(
    ("127.0.0.1", 0),
    partial(
        SimpleHTTPRequestHandler, directory=Path(__file__).resolve().parents[1] / "dist"
    ),
) as server, sync_playwright() as pw:
    threading.Thread(target=server.serve_forever, daemon=True).start()
    if os.getenv("BROWSER") == "firefox":
        browser = pw.firefox.launch()
    else:
        browser = pw.chromium.launch(executable_path=shutil.which("chromium"))
    p = browser.new_page()
    errors = []
    p.on("pageerror", lambda e: errors.append(str(e)))
    p.add_init_script(script)
    p.goto(f"http://127.0.0.1:{server.server_port}/?readerMetrics")
    p.locator("#pdf-input").set_input_files(paper)
    p.wait_for_function("readerMetrics.audio?.ahead===90")
    assert p.evaluate(
        "requests[0][0]==='webgpu' && requests[1][0]==='wasm' && requests[0][1]===requests[1][1]"
    )
    assert p.evaluate("readerMetrics.synthesisMs.count===45")
    p.click("#play-btn")
    p.wait_for_function("readerMetrics.audio.ahead<75")
    assert p.evaluate("readerMetrics.synthesisMs.count===45")
    p.wait_for_function("readerMetrics.synthesisMs.count>45")
    p.wait_for_function("readerMetrics.audio.ahead>=89")
    print("Refill at 1x", p.evaluate("readerMetrics.audio"))
    p.evaluate(
        """()=>{const el=document.querySelector('#speed-select');el.value=[...el.options].find(o=>Number(o.value)===1.5).value;el.dispatchEvent(new Event('change'));}"""
    )
    p.wait_for_function("readerMetrics.audio.ahead<70")
    p.wait_for_function("readerMetrics.audio.ahead>=89")
    print("Refill at 1.5x", p.evaluate("readerMetrics.audio"))
    p.wait_for_function("readerMetrics.audio.index>16")
    p.click("#play-btn")
    p.wait_for_timeout(800)
    assert p.evaluate(
        "readerMetrics.audio.underruns===0 && readerMetrics.audio.index>16"
    )
    assert p.evaluate(
        "requests.slice(1).every(([device])=>device==='wasm') && new Set(requests.slice(1).map(([,text])=>text)).size===requests.length-1"
    )
    assert not errors, errors
    browser.close()
