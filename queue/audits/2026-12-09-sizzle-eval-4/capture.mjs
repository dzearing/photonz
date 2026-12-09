// Fourth sizzle eval: stills at 2x of five public web apps no reel has used. Every wait bounded.
import { createRequire } from 'module';
import fs from 'fs';
const require = createRequire(import.meta.url);
const pw = require('/tmp/pm/ref/node_modules/playwright-core');
const out = '/tmp/sizzle-eval-4/apps';
const which = process.argv[2];
fs.mkdirSync(`${out}/${which}`, { recursive: true });
const browser = await pw.chromium.launch({ headless: true, channel: 'chrome' });
const ctx = await browser.newContext({ viewport: { width: 1920, height: 1080 }, deviceScaleFactor: 2 });
const page = await ctx.newPage();
page.setDefaultTimeout(15000);
const shot = (n) => page.screenshot({ path: `${out}/${which}/${n}.png` });
const wait = (ms) => page.waitForTimeout(ms);
const m = page.mouse; const kb = page.keyboard;
const clickText = async (re) => { try { await page.getByText(re).first().click({ timeout: 3000 }); await wait(400); return true; } catch { return false; } };
const consent = async () => { for (const re of [/^accept all$/i, /^accept$/i, /^agree$/i, /^got it$/i, /^i agree$/i, /^allow all$/i, /^ok$/i, /^consent$/i, /^dismiss$/i]) await clickText(re); };
const drag = async (x1, y1, x2, y2, steps = 20) => { await m.move(x1, y1); await m.down(); for (let i = 1; i <= steps; i++) { await m.move(x1 + (x2 - x1) * i / steps, y1 + (y2 - y1) * i / steps); await wait(15); } await m.up(); await wait(300); };
try {
  if (which === 'geogebra') {
    await page.goto('https://www.geogebra.org/graphing', { waitUntil: 'domcontentloaded', timeout: 60000 });
    await wait(10000); await consent(); await kb.press('Escape'); await wait(500);
    const ev = async (c) => { for (let k = 0; k < 20; k++) { try { await page.evaluate((c) => window.ggbApplet.evalCommand(c), c); break; } catch { await wait(1000); } } await wait(1200); }; const evOld = async (c) => { await page.evaluate((c) => window.ggbApplet.evalCommand(c), c); await wait(1200); };
    await ev('f(x)=sin(x)'); await shot('s01-sine');
    await ev('a=2'); await ev('g(x)=a*cos(x/a)'); await ev('SetVisibleInView(a,1,true)'); await shot('s02-slider');
    await ev('A=Intersect(f,g,-6,6)'); await ev('B=Intersect(f,g,0,3)'); await shot('s03-intersect');
    await ev('h(x)=Integral(f,0,x)'); await ev('r=Integral(f,g,0,2)'); await shot('s04-area');
  } else if (which === 'hoppscotch') {
    await page.goto('https://hoppscotch.io/', { waitUntil: 'domcontentloaded', timeout: 60000 });
    await wait(8000); await consent(); await kb.press('Escape'); await shot('s01-start');
    try { await page.locator('input, .cm-content').filter({ hasText: '' }).first().click({ timeout: 4000 }); } catch {}
    try { const url = page.locator('.cm-content').first(); await url.click({ timeout: 4000 }); await kb.press('Meta+a'); await kb.type('https://httpbin.org/json', { delay: 20 }); } catch (e) { console.error('url', e.message); }
    await wait(600); await shot('s02-url');
    await clickText(/^Send$/); await wait(5000); await shot('s03-response');
    await clickText(/^Headers$/); await wait(1500); await shot('s04-headers');
  } else if (which === 'beepbox') {
    await page.goto('https://www.beepbox.co/', { waitUntil: 'domcontentloaded', timeout: 60000 });
    await wait(6000); await consent(); await shot('s01-start');
    for (let i = 0; i < 8; i++) { await m.click(420 + i * 60, 300 + (i % 4) * 40); await wait(150); }
    await wait(500); await shot('s02-notes');
    await kb.press('Space'); await wait(1500); await shot('s03-playing'); await kb.press('Space');
    await m.click(150, 120); await wait(800); await shot('s04-pattern');
  } else if (which === 'haikei') {
    await page.goto('https://app.haikei.app/', { waitUntil: 'domcontentloaded', timeout: 60000 });
    await wait(8000); await consent(); await shot('s01-start');
    const pick = async (re, n) => { if (await clickText(re)) { await wait(2500); await shot(n); } };
    await pick(/^Layered Waves$/i, 's02-waves');
    await pick(/^Randomize$/i, 's03-random');
    await kb.press('Escape'); await pick(/^Blob Scene$/i, 's04-blobs');
    await pick(/^Randomize$/i, 's05-blobs-random');
  } else if (which === 'drawio') {
    await page.goto('https://app.diagrams.net/?splash=0&ui=kennedy&lang=en', { waitUntil: 'domcontentloaded', timeout: 60000 });
    await wait(9000); await consent(); await clickText(/Decide later/i); await clickText(/^Create$/i); await clickText(/Device/i); await wait(1500); await kb.press('Escape'); await wait(800); await shot('s01-start');
    await clickText(/^Create New Diagram$/i); await wait(1500); await shot('s02-templates');
    await clickText(/^Create$/i); await wait(2500); await kb.press('Escape'); await shot('s03-blank');
    await m.dblclick(800, 400); await wait(800); await shot('s04-pick');
  } else if (which === 'fonts') {
    await page.goto('https://fonts.google.com/', { waitUntil: 'domcontentloaded', timeout: 60000 });
    await wait(6000); await consent(); await shot('s01-browse');
    try { await page.locator('input[aria-label*="preview" i], input[placeholder*="Type something" i]').first().fill('Ship it on Friday'); } catch (e) { console.error('preview', e.message); }
    await wait(2000); await shot('s02-preview');
    await page.goto('https://fonts.google.com/specimen/Fraunces', { waitUntil: 'domcontentloaded', timeout: 60000 });
    await wait(6000); await consent(); await shot('s03-specimen');
    await m.wheel(0, 900); await wait(1500); await shot('s04-styles');
  }
} catch (e) { console.error('capture error:', e.message); }
await ctx.close(); await browser.close();
for (const f of fs.readdirSync(`${out}/${which}`)) console.log(which, f);
