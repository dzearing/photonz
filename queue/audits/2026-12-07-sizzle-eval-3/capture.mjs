// Third sizzle eval: stills at 2x of five public web apps. Every wait bounded.
import { createRequire } from 'module';
import fs from 'fs';
const require = createRequire(import.meta.url);
const pw = require('/tmp/pm/ref/node_modules/playwright-core');
const out = '/tmp/sizzle-eval-3/apps';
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
const consent = async () => { for (const re of [/^accept all$/i, /^accept$/i, /^agree$/i, /^got it$/i, /^i agree$/i, /^allow all$/i, /^ok$/i, /^consent$/i]) await clickText(re); };
const drag = async (x1, y1, x2, y2, steps = 20) => { await m.move(x1, y1); await m.down(); for (let i = 1; i <= steps; i++) { await m.move(x1 + (x2 - x1) * i / steps, y1 + (y2 - y1) * i / steps); await wait(15); } await m.up(); await wait(300); };
try {
  if (which === 'tldraw') {
    await page.goto('https://www.tldraw.com/', { waitUntil: 'domcontentloaded', timeout: 60000 });
    await wait(7000); await consent(); await kb.press('Escape'); await wait(500); await shot('s01-empty');
    await kb.press('r'); await drag(500, 350, 800, 550);
    await kb.press('o'); await drag(1100, 350, 1350, 560);
    await kb.press('a'); await drag(810, 450, 1090, 455);
    await kb.press('Escape'); await shot('s02-shapes');
    await kb.press('t'); await m.click(560, 640); await wait(300); await kb.type('Sketch the idea', { delay: 40 }); await kb.press('Escape'); await wait(400);
    await kb.press('d'); await drag(1450, 650, 1700, 820, 30); await kb.press('Escape'); await wait(400); await shot('s03-text-and-pen');
    await kb.press('Control+a'); await kb.press('Meta+a'); await wait(600); await shot('s04-all-selected');
    await m.click(960, 900); await kb.press('Escape');
    await kb.press('r'); for (let i = 0; i < 4; i++) await drag(450 + i * 260, 750, 650 + i * 260, 880); await kb.press('Escape'); await wait(500); await shot('s05-board');
  } else if (which === 'regex101') {
    await page.goto('https://regex101.com/', { waitUntil: 'domcontentloaded', timeout: 60000 });
    await wait(6000); await consent(); await kb.press('Escape'); await shot('s01-empty');
    const ta = page.locator('textarea').nth(1);
    try { await page.locator('.CodeMirror, [contenteditable=true], textarea').nth(1).click({ timeout: 4000 }); } catch {}
    await kb.type('Order #4521 shipped to ana@example.com on 2026-03-14\nOrder #7710 shipped to li.wei@mail.org on 2026-04-02\nRefund #0093 for sam+news@post.net on 2026-05-21', { delay: 5 });
    await wait(800);
    try { await page.locator('.CodeMirror, [contenteditable=true], textarea').first().click({ timeout: 4000 }); } catch { await m.click(700, 230); }
    await kb.type('(\\w[\\w.+]*)@(\\w+\\.\\w+)', { delay: 30 }); await wait(1500); await shot('s02-emails');
    await kb.press('Meta+a'); await kb.press('Control+a'); await kb.type('#(\\d{4}).*?(\\d{4})-(\\d{2})-(\\d{2})', { delay: 30 }); await wait(1500); await shot('s03-dates');
    await m.move(1600, 420); await wait(800); await shot('s04-explanation');
  } else if (which === 'songmaker') {
    await page.goto('https://musiclab.chromeexperiments.com/Song-Maker/', { waitUntil: 'domcontentloaded', timeout: 60000 });
    await wait(8000); await consent(); await shot('s01-grid');
    const box = { x0: 120, x1: 1800, y0: 140, y1: 820 };
    const notes = [[0, 7], [2, 5], [4, 3], [6, 5], [8, 7], [9, 7], [10, 7], [12, 5], [13, 5], [14, 5], [16, 7], [18, 4], [19, 4]];
    const cw = (box.x1 - box.x0) / 32, ch = (box.y1 - box.y0) / 14;
    for (const [c, r] of notes) { await m.click(box.x0 + (c + 0.5) * cw, box.y0 + (r + 0.5) * ch); await wait(120); }
    await wait(800); await shot('s02-melody');
    for (let c = 0; c < 32; c += 4) { await m.click(box.x0 + (c + 0.5) * cw, 900); await wait(60); }
    await wait(800); await shot('s03-drums');
    await kb.press('Space'); await wait(1800); await shot('s04-playing');
  } else if (which === 'photopea') {
    await page.goto('https://www.photopea.com/', { waitUntil: 'domcontentloaded', timeout: 60000 });
    await wait(6000); await consent(); await clickText(/Start using Photopea/i); await wait(9000); await consent(); await kb.press('Escape'); await wait(800); await shot('s01-start');
    await clickText(/New Project/i); await wait(1500); await shot('s02-new-dialog');
    await clickText(/^Create$/i); await wait(2000); await kb.press('Escape');
    await kb.press('u'); await drag(700, 350, 1100, 650); await wait(600); await shot('s03-shape');
    await kb.press('t'); await m.click(780, 760); await wait(500); await kb.type('Summer Sale', { delay: 40 }); await kb.press('Escape'); await wait(600); await shot('s04-text');
    await kb.press('b'); await drag(600, 800, 1200, 850, 40); await wait(600); await shot('s05-brush');
  } else if (which === 'mermaid') {
    await page.goto('https://mermaid.live/edit', { waitUntil: 'domcontentloaded', timeout: 60000 });
    await wait(8000); await consent(); await shot('s01-default');
    try { await page.locator('.monaco-editor').first().click({ timeout: 4000 }); } catch { await m.click(300, 400); }
    await kb.press('Meta+a'); await kb.press('Control+a'); await kb.press('Backspace');
    await kb.type('flowchart LR\n  Idea --> Draft\n  Draft --> Review{Review}\n  Review -->|ok| Ship\n  Review -->|fix| Draft\n  Ship --> Users((Users))\n', { delay: 8 });
    await wait(2500); await shot('s02-flow');
    await kb.type('  Users --> Feedback\n  Feedback --> Idea\n', { delay: 8 }); await wait(2500); await shot('s03-loop');
    await kb.press('Meta+a'); await kb.press('Control+a'); await kb.press('Backspace');
    await kb.type('sequenceDiagram\n  App->>API: sign in\n  API->>DB: find user\n  DB-->>API: user\n  API-->>App: token\n', { delay: 8 }); await wait(2500); await shot('s04-sequence');
  }
} catch (e) { console.error('capture error:', e.message); }
await ctx.close(); await browser.close();
for (const f of fs.readdirSync(`${out}/${which}`)) console.log(which, f);
