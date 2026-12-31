"""Real Kokoro soak test on a 36-page repeated-text PDF in two tabs.
Run from web after npm run build. Requires Chromium, Playwright and ReportLab.
Allow initial network model loading plus at least ten minutes of playback.
"""

import shutil, threading, time, io
from functools import partial
from http.server import ThreadingHTTPServer, SimpleHTTPRequestHandler
from playwright.sync_api import sync_playwright
from reportlab.pdfgen.canvas import Canvas

data = io.BytesIO()
pdf = Canvas(data, pagesize=(600, 800))
for n in range(36):
    if not n:
        pdf.setFont("Helvetica", 22)
        pdf.drawString(45, 735, "Clinical Observations")
        pdf.setFont("Helvetica", 14)
        pdf.drawString(45, 685, "Abstract")
    pdf.setFont("Helvetica", 12)
    for i in range(16):
        pdf.drawString(
            45,
            630 - i * 30,
            [
                "The sample was measured at room temperature.",
                "We recorded the results in a second experiment.",
                "The findings were consistent across both groups.",
            ][(i + n) % 3],
        )
    pdf.showPage()
pdf.save()
paper = dict(name="test.pdf", mimeType="application/pdf", buffer=data.getvalue())
with ThreadingHTTPServer(
    ("127.0.0.1", 0), partial(SimpleHTTPRequestHandler, directory="dist")
) as server, sync_playwright() as pw:
    threading.Thread(target=server.serve_forever, daemon=True).start()
    b = pw.chromium.launch(
        executable_path=shutil.which("chromium"),
        args=[
            "--disable-gpu",
            "--disable-renderer-backgrounding",
            "--disable-background-timer-throttling",
            "--disable-backgrounding-occluded-windows",
        ],
    )
    c = b.new_context()
    pages = []
    errors = []
    for speed in [1, 1.5]:
        p = c.new_page()
        p.on("pageerror", lambda e: errors.append(str(e)))
        p.on(
            "console",
            lambda m: (
                print("WARN", m.text[:180]) if m.type in ("warning", "error") else None
            ),
        )
        p.goto(f"http://127.0.0.1:{server.server_port}/?readerMetrics")
        if speed == 1:
            p.locator("#ephemeral-checkbox").uncheck()
        p.evaluate(
            "(s)=>{let el=document.querySelector('#speed-select');el.value=[...el.options].find(o=>Number(o.value)===Number(s)).value;el.dispatchEvent(new Event('change'))}",
            speed,
        )
        p.locator("#pdf-input").set_input_files(paper)
        p.wait_for_function(
            "readerMetrics.audio?.ahead >= (navigator.deviceMemory<=2 ? 60 : 90)",
            timeout=340000,
        )
        print(
            "initial",
            speed,
            p.evaluate(
                '[readerMetrics.audio,readerMetrics.synthesisMs,document.querySelector("#position").max]'
            ),
        )
        if speed == 1:
            assert p.evaluate("readerMetrics.synthesisMs.count >= 5")
        else:
            assert p.evaluate("!readerMetrics.synthesisMs")
        pages.append(p)
    for p in pages:
        p.click("#play-btn")
        p.wait_for_function("readerMetrics.playToPlayingMs")
    t = time.monotonic()
    while True:
        pages[0].wait_for_timeout(10000)
        for j, p in enumerate(pages):
            print(
                "elapsed",
                int(time.monotonic() - t),
                j,
                p.evaluate(
                    '[readerMetrics.audio,readerMetrics.transitionMs?.count,document.querySelector("#play-btn").innerText]'
                ),
            )
        if time.monotonic() - t >= 610:
            break
    for p in pages:
        assert p.evaluate(
            'readerMetrics.audio.underruns===0 && readerMetrics.audio.index>125 && document.querySelector("#play-btn").innerText==="Pause"'
        )
    assert not errors, errors
    b.close()
