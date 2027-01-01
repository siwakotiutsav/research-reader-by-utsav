"""Run from repository root after building extension/dist. Only speech is synthetic."""
from http.server import SimpleHTTPRequestHandler, ThreadingHTTPServer
from functools import partial
import shutil
import threading

from playwright.sync_api import sync_playwright
from dock_smoke import FAKE_WORKER, fixture


handler = partial(SimpleHTTPRequestHandler, directory="extension/dist")
with ThreadingHTTPServer(("127.0.0.1", 0), handler) as server, sync_playwright() as pw:
    threading.Thread(target=server.serve_forever, daemon=True).start()
    browser = pw.chromium.launch(executable_path=shutil.which("chromium"))
    page = browser.new_page()
    errors = []
    page.on("pageerror", lambda e: errors.append(str(e)))
    page.add_init_script(FAKE_WORKER + """
        window.issued = 0;
        const send = Worker.prototype.postMessage;
        Worker.prototype.postMessage = function(m,...args) {
          if(m.type==='synthesize') window.issued++;
          return send.call(this,m,...args);
        };
    """)
    page.goto(f"http://127.0.0.1:{server.server_port}/sidepanel.html?readerMetrics")
    for attempt in range(2):
        if attempt:
            page.reload()
        page.locator("#ext-retain").check()
        page.locator("#ext-pdf-input").set_input_files(fixture())
        page.wait_for_function("document.querySelector('#ext-ready-pill').innerText.includes('34s')")
        assert page.evaluate("issued") == (0 if attempt else 17)
        page.click("#ext-play-btn")
        page.wait_for_function("document.querySelector('#ext-caption').textContent.includes('group 0')")
        assert not errors, errors
    browser.close()
