"""Linux real-inference benchmark. Pass the path to a production dist directory."""

from reportlab.pdfgen.canvas import Canvas
from io import BytesIO
import shutil
import sys, threading, time, json, resource

from functools import partial
from http.server import ThreadingHTTPServer, SimpleHTTPRequestHandler
from playwright.sync_api import sync_playwright

t0 = time.monotonic()
buf = BytesIO()
pdf = Canvas(buf, pagesize=(600, 800))
for y, size, line in [
    (735, 23, "Clinical Observations"),
    (700, 14, "Alice Smith & Bob Green"),
    (680, 10, "Department of Testing, University of Oslo"),
    (660, 14, "Abstract"),
    (630, 11, "The measured increase was 7–10%."),
    (580, 13, "1. Introduction"),
    (555, 11, "We gathered data from 2020–2024."),
    (530, 11, "Our results confirm the findings."),
    (505, 11, "Our study was limited in scope."),
    (480, 11, "Further work will be needed."),
    (52, 7, "A footnote to omit."),
]:
    pdf.setFont("Helvetica", size)
    pdf.drawString(55, y, line)
pdf.save()
with ThreadingHTTPServer(
    ("127.0.0.1", 0), partial(SimpleHTTPRequestHandler, directory=sys.argv[1])
) as server, sync_playwright() as pw:
    threading.Thread(target=server.serve_forever, daemon=True).start()
    b = pw.chromium.launch(
        executable_path=shutil.which("chromium"), args=["--disable-gpu"]
    )
    page = b.new_page()
    page.on("console", lambda m: print(m.text[:155], flush=True))
    page.on("pageerror", lambda e: print(e))
    page.goto(f"http://127.0.0.1:{server.server_port}/?readerMetrics")
    page.wait_for_function("readerMetrics.engineReadyFromNavigationMs", timeout=120000)
    page.evaluate("document.querySelector('#ephemeral-checkbox').click()")
    for i, speed in enumerate([1, 1, 1.5, 1.5]):
        if i == 3:
            page.context.set_offline(True)
            page.reload()
            page.wait_for_timeout(1200)
        page.evaluate(
            "(s)=>{let el=document.querySelector('#speed-select');el.value=[...el.options].find(o=>Number(o.value)===Number(s)).value;el.dispatchEvent(new Event('change'))}",
            speed,
        )
        page.locator("#pdf-input").set_input_files(
            dict(name="probe.pdf", mimeType="application/pdf", buffer=buf.getvalue())
        )
        page.wait_for_function("document.querySelector('.highlight-box')")
        page.wait_for_timeout(1000)
        count = page.evaluate("readerMetrics.playToPlayingMs?.count||0")
        page.click("#play-btn")
        page.wait_for_function(
            "(n)=>(readerMetrics.playToPlayingMs?.count||0)>n", arg=count, timeout=95000
        )
        page.wait_for_timeout(200)
        assert page.evaluate("readerMetrics.playToPlayingMs.count>0 && readerMetrics.cacheHit.count>0")
        print(
            "METRICS",
            i,
            speed,
            json.dumps(page.evaluate("window.readerMetrics")),
            page.evaluate("navigator.storage.estimate().then(e=>e.usage)"),
            flush=True,
        )
        page.click("#stop-btn")
        page.locator("#pdf-input").set_input_files([])
        page.wait_for_timeout(300)
    b.close()
usage = resource.getrusage(resource.RUSAGE_CHILDREN)
print(
    "CPU seconds",
    usage.ru_utime + usage.ru_stime,
    "Wall",
    time.monotonic() - t0,
    "maxrss KiB",
    usage.ru_maxrss,
)
