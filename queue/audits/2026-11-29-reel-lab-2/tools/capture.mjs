// Capture a product page's real UI imagery, signed out, at 2x, no browser chrome.
//   node capture.mjs <url> <outdir> [--min 700]
// Writes <outdir>/<n>-img.png for every visible image/picture/video poster at least --min CSS px wide
// (element screenshots at device scale 2, so a 900 px image comes out 1800 px), plus
// <outdir>/<n>-view.png full 1920x1080 viewport shots (at 2x: 3840x2160) every screen height down the page,
// and <outdir>/manifest.json (file, alt text, size). Cookie banners are dismissed when found.
import { createRequire } from 'module';
import fs from 'fs';
import path from 'path';
const require = createRequire(import.meta.url);
const { chromium } = require('/Users/dzearing/.npm/_npx/9833c18b2d85bc59/node_modules/playwright-core');
const args = process.argv.slice(2);
const [url, out] = args;
const minAt = args.indexOf('--min');
const MIN = minAt > -1 ? Number(args[minAt + 1]) : 700;
fs.mkdirSync(out, { recursive: true });
const browser = await chromium.launch({ executablePath: '/Applications/Google Chrome.app/Contents/MacOS/Google Chrome', headless: true, args: ['--hide-scrollbars'] });
const killer = setTimeout(() => { console.error('capture timed out'); process.exit(3); }, 170000);
const ctx = await browser.newContext({ viewport: { width: 1920, height: 1080 }, deviceScaleFactor: 2, locale: 'en-US', colorScheme: 'light' });
const page = await ctx.newPage();
try { await page.goto(url, { waitUntil: 'networkidle', timeout: 45000 }); } catch (e) { console.log('goto:', e.message.split('\n')[0]); }
for (const label of ['Accept', 'Accept all', 'Reject', 'Close']) {
  try { await page.getByRole('button', { name: label, exact: true }).first().click({ timeout: 800 }); } catch {}
}
// Scroll through so lazy images load.
const height = await page.evaluate(() => document.body.scrollHeight);
const manifest = [];
let v = 0;
for (let y = 0; y < Math.min(height, 14000); y += 1080) {
  await page.evaluate((yy) => window.scrollTo(0, yy), y);
  await page.waitForTimeout(900);
  const f = path.join(out, `${String(++v).padStart(2, '0')}-view.png`);
  await page.screenshot({ path: f });
  manifest.push({ file: path.basename(f), kind: 'view', scrollY: y });
}
await page.evaluate(() => window.scrollTo(0, 0));
const handles = await page.$$('img, picture, video');
let n = 0;
for (const h of handles) {
  try {
    const box = await h.boundingBox();
    if (!box || box.width < MIN || box.height < 200) continue;
    const alt = await h.evaluate((el) => el.getAttribute('alt') || el.getAttribute('aria-label') || el.currentSrc || el.getAttribute('src') || '');
    await h.scrollIntoViewIfNeeded({ timeout: 2000 });
    await page.waitForTimeout(600);
    const f = path.join(out, `${String(++n).padStart(2, '0')}-img.png`);
    await h.screenshot({ path: f, timeout: 5000 });
    manifest.push({ file: path.basename(f), kind: 'img', alt: String(alt).slice(0, 160), w: Math.round(box.width * 2), h: Math.round(box.height * 2) });
  } catch {}
}
fs.writeFileSync(path.join(out, 'manifest.json'), JSON.stringify({ url, final: page.url(), title: await page.title(), items: manifest }, null, 1));
console.log(`${manifest.length} captures in ${out} (${page.url()})`);
clearTimeout(killer);
await browser.close();
