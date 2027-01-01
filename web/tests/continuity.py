"""Offline render and real IndexedDB/PDF playback tests with a synthetic WAV worker."""
import threading
from functools import partial
from http.server import SimpleHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
import shutil
import os

from playwright.sync_api import sync_playwright
from dock_smoke import FAKE_WORKER, fixture


def verify(browser, root):
    ctx = browser.new_context()
    paper = fixture()
    page = ctx.new_page()
    page.set_default_timeout(12000)
    errors = []
    page.on('pageerror', lambda e: errors.append(str(e)))
    page.goto(root + '/src/session.js')
    # Render nonzero samples at four boundaries. No physical output device is involved.
    missing = page.evaluate("""async () => {
        const {AudioClock}=await import('/src/session.js');
        const ctx=new OfflineAudioContext(1,48000,48000);
        const player=new AudioClock(ctx,()=>{});
        for(let i=0;i<5;i++){
          const clip=ctx.createBuffer(1,9600,48000);
          clip.getChannelData(0).fill(.25);
          player.append(clip,i);
        }
        const samples=(await ctx.startRendering()).getChannelData(0);
        return samples.filter(s=>s<.24).length;
    }""")
    assert missing == 0, missing
    page.add_init_script("if(!localStorage.useReal){" + FAKE_WORKER + "}")
    page.goto(root + '/dist/?readerMetrics')
    page.evaluate("navigator.serviceWorker.ready.then(()=>true)")
    page.locator('#ephemeral-checkbox').uncheck()
    page.locator('#pdf-input').set_input_files(paper)
    page.wait_for_function("readerMetrics.audio?.ahead === 34")
    page.locator('#offline-bake-checkbox').check()
    page.wait_for_function("document.querySelector('#ready-pill').innerText.includes('Offline Ready')")
    assert page.locator('#play-btn').inner_text() == 'Listen'
    page.click('#play-btn')
    page.click('#next-btn')
    page.click('#next-btn')
    page.wait_for_function("document.querySelector('#now-reading-sub').textContent.includes('group 0')")
    page.click('#play-btn')
    assert page.locator('#play-btn').inner_text() == 'Resume'
    page.evaluate("""()=>{const el=document.querySelector('#speed-select');el.value=[...el.options].find(o=>Number(o.value)===1.5).value;el.dispatchEvent(new Event('change'));}""")
    page.click('#play-btn')
    page.wait_for_function("document.querySelector('#now-reading-sub').textContent.includes('group 1')")
    page.click('#stop-btn')
    page.evaluate("localStorage.useReal='1'")
    ctx.set_offline(True)
    page.reload()
    assert page.evaluate("crossOriginIsolated")
    page.locator('#pdf-input').set_input_files(paper)
    page.wait_for_function("document.querySelector('#now-reading-sub').textContent.includes('group 1')")
    page.click('#play-btn')
    page.wait_for_function("document.querySelector('#now-reading-sub').textContent.includes('group 2')")
    assert page.evaluate("!readerMetrics.synthesisMs")
    assert not errors, errors
    print('Zero missing samples across four boundaries. Speed change, seek, saved position and offline playback passed.')
    ctx.close()


if __name__ == '__main__':
    handler = partial(SimpleHTTPRequestHandler, directory=Path(__file__).resolve().parents[1])
    with ThreadingHTTPServer(('127.0.0.1', 0), handler) as server, sync_playwright() as pw:
        threading.Thread(target=server.serve_forever, daemon=True).start()
        if os.getenv('BROWSER') == 'firefox':
            browser = pw.firefox.launch()
        else:
            browser = pw.chromium.launch(executable_path=os.getenv('CHROMIUM') or shutil.which('chromium'))
        try:
            verify(browser, f'http://127.0.0.1:{server.server_port}')
        finally:
            browser.close()
            server.shutdown()
