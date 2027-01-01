"""Run after npm run build. Requires Playwright, Pillow, ReportLab and Chromium."""
import io
import os
import shutil
import threading
from functools import partial
from http.server import SimpleHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path

from PIL import Image
from playwright.sync_api import sync_playwright
from reportlab.pdfgen.canvas import Canvas

# Only replace speech generation. Exercise the real PDF, WAV and playback paths.
FAKE_WORKER = """
const Original = Worker;
window.Worker = class extends Original {
  constructor(url,opts) {
    if(String(url).includes('tts-worker')) {
      const source = () => {
        onmessage = ({data}) => {
          if (data.type !== 'synthesize') return;
          const wavBuffer = new ArrayBuffer(32044), v = new DataView(wavBuffer);
          for(const [i,n] of [[0,0x52494646],[8,0x57415645],[12,0x666d7420],[36,0x64617461]]) v.setUint32(i,n);
          for(const [i,n] of [[4,32036],[16,16],[24,8000],[28,16000],[40,32000]]) v.setUint32(i,n,true);
          for(const [i,n] of [[20,1],[22,1],[32,2],[34,16]]) v.setUint16(i,n,true);
          for(let i=44;i<wavBuffer.byteLength;i+=2)v.setInt16(i,3500*Math.sin(i*.1),true);
          postMessage({type:'result',ok:true,requestId:data.requestId,wavBuffer});
        };
      };
      url = URL.createObjectURL(new Blob(['('+source+')()'],{type:'text/javascript'}));
    }
    super(url,opts);
  }
};
"""


def fixture():
    data = io.BytesIO()
    pdf = Canvas(data, pagesize=(600, 800))
    pdf.setFont('Helvetica', 23)
    pdf.drawString(55, 735, 'Paper Aware Reader')
    pdf.setFont('Helvetica', 15)
    pdf.drawString(55, 660, 'Abstract')
    pdf.setFont('Helvetica', 11)
    for i in range(15):
        pdf.drawString(55, 630 - i * 22, f'The trial included group {i}.')
    pdf.save()
    return dict(name='paper.pdf', mimeType='application/pdf', buffer=data.getvalue())


def check(page):
    page.add_init_script(FAKE_WORKER)
    page.set_default_timeout(15000)
    page.goto(f'http://127.0.0.1:{server.server_port}/')
    page.locator('#pdf-input').set_input_files(fixture())
    page.wait_for_function("document.querySelector('#ready-pill').innerText.includes('34s')")

    def sample():
        # Wait for the compositor to paint the changed filter before sampling.
        page.evaluate("() => new Promise(done => requestAnimationFrame(() => requestAnimationFrame(done)))")
        data = page.locator('canvas').first.screenshot()
        return Image.open(io.BytesIO(data)).convert('RGB').getpixel((15, 15))

    def expect_pixel(white):
        for _ in range(8):
            rgb = sample()
            if (min(rgb) > 252 if white else max(rgb) < 2):
                return
            page.wait_for_timeout(100)
        raise AssertionError(f"Unexpected rendered pixel {rgb}, expected white={white}")

    expect_pixel(True)
    page.locator('#theme-toggle').click()
    expect_pixel(False)
    page.locator('.quick-options .invert-page').uncheck()
    expect_pixel(True)
    page.locator('#theme-toggle').click()
    assert not page.locator('.quick-options .invert-page').is_checked()
    page.locator('#play-btn').click()
    page.wait_for_function("document.querySelector('#now-reading-sub').innerText==='Abstract'")
    assert page.evaluate("""() => {
        const track = document.querySelector('#position').style;
        const played = parseFloat(track.getPropertyValue('--played'));
        return played > 0 && parseFloat(track.getPropertyValue('--ready')) > played;
    }""")
    page.set_viewport_size(dict(width=1100,height=1150))
    page.evaluate("document.querySelector('main').scrollTop=0")
    page.wait_for_timeout(300)
    box=page.locator('.pdf-page-wrapper').first.bounding_box()
    x,y=box['x']+box['width']*.2,box['y']+box['height']*.33
    page.mouse.click(x,y)
    assert page.locator('#play-btn').inner_text()=='Pause'
    assert 'group 4' not in page.locator('#now-reading-sub').inner_text()
    page.mouse.dblclick(x,y)
    page.wait_for_function("document.querySelector('#now-reading-sub').innerText.includes('group 4')")
    page.click('#stop-btn')
    page.evaluate("document.querySelector('#read-region').click()")
    page.mouse.move(x-30,y-16)
    page.mouse.down()
    page.mouse.move(x+110,y+38,steps=5)
    page.mouse.up()
    assert page.locator('#read-region').inner_text()=='Restore paper'
    for width in (320, 390, 800, 1100, 1450):
        page.set_viewport_size(dict(width=width, height=800))
        assert page.evaluate("""[document.querySelector('footer'),document.querySelector('main')]
            .every(x=>x.scrollWidth<=x.clientWidth+1)""")
        assert page.locator('#ready-pill').is_visible()


if __name__ == '__main__':
    handler = partial(SimpleHTTPRequestHandler, directory=Path(__file__).resolve().parents[1] / 'dist')
    with ThreadingHTTPServer(('127.0.0.1', 0), handler) as server, sync_playwright() as pw:
        threading.Thread(target=server.serve_forever, daemon=True).start()
        browser = pw.chromium.launch(executable_path=os.getenv('CHROMIUM') or shutil.which('chromium'))
        try:
            check(browser.new_page(viewport=dict(width=970, height=820)))
            print('Dock, playback, layout and rendered pixels passed.')
        finally:
            browser.close()
            server.shutdown()
