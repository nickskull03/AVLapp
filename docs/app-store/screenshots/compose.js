const { chromium } = require('playwright');
const path = require('path');
const [src, out] = [process.argv[2], process.argv[3]];
const shots = [
  // iPad 13" landscape 2752x2064
  { f: '10', o: 'ipad-1-lights-and-sound.png', w: 2752, h: 2064, t: 'Lights and sound.<br>One remote.', s: 'Your mixer and your lighting console, side by side.' },
  { f: '8',  o: 'ipad-2-key-panel.png',        w: 2752, h: 2064, t: 'Every key on your console.', s: 'Command line, number pad and playback keys for grandMA3, Eos, MagicQ.' },
  { f: '9',  o: 'ipad-3-eq.png',               w: 2752, h: 2064, t: 'Drag the EQ.', s: 'Move bands on the curve with your finger. Pinch for width.' },
  { f: '11', o: 'ipad-4-layouts.png',          w: 2752, h: 2064, t: 'One pane or two.', s: 'Side by side, stacked, or whatever fits the screen.' },
  { f: '12', o: 'ipad-5-devices.png',          w: 2752, h: 2064, t: 'Add a console. Go.', s: 'Behringer, Allen &amp; Heath, Yamaha, grandMA3, Eos, MagicQ and Art-Net.' },
  // iPhone 6.9" portrait 1320x2868
  { f: '7',  o: 'iphone-1-faders.png',         w: 1320, h: 2868, t: 'The desk,<br>in your pocket.', s: 'Faders, mutes and scenes for your mixer.' },
];
(async () => {
  const browser = await chromium.launch();
  for (const x of shots) {
    const page = await browser.newPage({ viewport: { width: x.w, height: x.h }, deviceScaleFactor: 1 });
    const portrait = x.h > x.w;
    const img = 'data:image/webp;base64,' + require('fs').readFileSync(path.join(src, x.f + '.webp')).toString('base64');
    const html = `<!doctype html><html><head>
<link href="https://fonts.googleapis.com/css2?family=Inter:wght@500;800&display=block" rel="stylesheet">
<style>
html,body{margin:0;width:${x.w}px;height:${x.h}px;overflow:hidden}
body{background:radial-gradient(120% 70% at 50% 0%, #3a0f45 0%, #12051a 45%, #050507 100%);
 font-family:Inter,-apple-system,Helvetica,sans-serif;color:#fff;display:flex;flex-direction:column;align-items:center}
h1{margin:${portrait?190:95}px 0 0;font-weight:800;letter-spacing:-0.02em;text-align:center;line-height:1.05;
 font-size:${portrait?132:128}px}
p{margin:${portrait?44:26}px 80px 0;font-weight:500;color:#c9b7d4;text-align:center;font-size:${portrait?54:54}px;line-height:1.3}
.shot{margin-top:${portrait?150:64}px;border-radius:${portrait?70:44}px;overflow:hidden;
 box-shadow:0 0 0 3px rgba(255,255,255,.12),0 40px 120px rgba(214,46,240,.28);
 width:${portrait?1200:2100}px}
.shot img{display:block;width:100%}
</style></head><body><h1>${x.t}</h1><p>${x.s}</p><div class="shot"><img src="${img}"></div></body></html>`;
    await page.setContent(html, { waitUntil: 'networkidle' });
    await page.evaluate(() => document.fonts.ready);
    await page.screenshot({ path: path.join(out, x.o) });
    await page.close();
    console.log('made', x.o);
  }
  await browser.close();
})();
