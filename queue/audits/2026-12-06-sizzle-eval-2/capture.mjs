// Second sizzle eval: captures five public web apps (stills at 2x + a recording of use).
// Every wait is bounded; the whole run is killed by the caller's alarm.
import { createRequire } from 'module';
import fs from 'fs';
const require = createRequire(import.meta.url);
const pw = require(process.env.PLAYWRIGHT_CORE);
const out = '/tmp/sizzle-eval-2/apps';
const which = process.argv[2];
fs.mkdirSync(`${out}/${which}`, { recursive: true });
const browser = await pw.chromium.launch({ headless: true, channel: 'chrome' });
const ctx = await browser.newContext({
  viewport: { width: 1920, height: 1080 }, deviceScaleFactor: 2,
});
const page = await ctx.newPage();
const recDir = `${out}/${which}/rec`; fs.mkdirSync(recDir, { recursive: true });
const cdp = await ctx.newCDPSession(page);
const frames = [];
cdp.on('Page.screencastFrame', async (f) => {
  const name = `${recDir}/f${String(frames.length).padStart(5, '0')}.jpg`;
  fs.writeFileSync(name, Buffer.from(f.data, 'base64'));
  frames.push({ name, t: f.metadata.timestamp });
  try { await cdp.send('Page.screencastFrameAck', { sessionId: f.sessionId }); } catch {}
});
await cdp.send('Page.startScreencast', { format: 'jpeg', quality: 85, maxWidth: 1920, maxHeight: 1080 });
page.setDefaultTimeout(15000);
const shot = (n) => page.screenshot({ path: `${out}/${which}/${n}.png` });
const wait = (ms) => page.waitForTimeout(ms);
const m = page.mouse;
const clickText = async (re) => { try { await page.getByText(re).first().click({ timeout: 4000 }); await wait(500); return true; } catch { return false; } };
const consent = async () => { for (const re of [/^accept all$/i, /^accept$/i, /^agree$/i, /^got it$/i, /^i agree$/i, /^allow all$/i, /^ok$/i]) await clickText(re); };
try {
  if (which === 'desmos') {
    await page.goto('https://www.desmos.com/calculator', { waitUntil: 'domcontentloaded', timeout: 60000 });
    await wait(5000); await consent(); await shot('s01-empty');
    const field = page.locator('.dcg-mq-editable-field').first();
    await field.click(); await wait(300);
    await page.keyboard.type('y=sin(x)', { delay: 80 }); await wait(1500); await shot('s02-sine');
    await page.keyboard.press('Enter'); await page.keyboard.type('y=a*cos(bx)', { delay: 80 }); await wait(1500);
    await clickText(/^all$/i); await wait(1500); await shot('s03-sliders');
    await page.keyboard.press('Enter'); await page.keyboard.type('x^2+y^2=9', { delay: 80 }); await wait(1500); await shot('s04-circle');
    await m.move(1300, 540); for (let i = 0; i < 5; i++) { await m.wheel(0, 200); await wait(200); } await wait(800); await shot('s05-zoomed-out');
    await m.move(1300, 540); await m.down(); for (let x = 1300; x >= 1000; x -= 15) { await m.move(x, 540 - (1300 - x) / 3); await wait(25); } await m.up(); await wait(800); await shot('s06-panned');
  } else if (which === 'coolors') {
    await page.goto('https://coolors.co/generate', { waitUntil: 'domcontentloaded', timeout: 60000 });
    await wait(6000); await consent(); await page.keyboard.press('Escape'); await wait(800);
    await shot('s01-palette');
    for (let i = 2; i <= 6; i++) { await m.click(960, 200); await page.keyboard.press('Space'); await wait(1600); await shot(`s0${i}-palette`); }
  } else if (which === 'osm') {
    await page.goto('https://www.openstreetmap.org/#map=4/40/-95', { waitUntil: 'domcontentloaded', timeout: 60000 });
    await wait(5000); await consent(); await shot('s01-continent');
    await page.goto('https://www.openstreetmap.org/#map=12/37.7749/-122.4194'); await wait(5000); await shot('s02-city');
    await page.goto('https://www.openstreetmap.org/#map=16/37.8024/-122.4058'); await wait(5000); await shot('s03-streets');
    await page.goto('https://www.openstreetmap.org/#map=18/37.8086/-122.4098'); await wait(5000); await shot('s04-pier');
    try { await page.fill('#sidebar input[name=query], input[name=query]', 'Golden Gate Bridge'); await page.keyboard.press('Enter'); await wait(6000); await shot('s05-search'); } catch (e) { console.error('osm search', e.message); }
    await m.move(1300, 540); for (let i = 0; i < 6; i++) { await m.wheel(0, -300); await wait(400); } await wait(3000); await shot('s06-zoom-in');
  } else if (which === 'monkeytype') {
    await page.goto('https://monkeytype.com/', { waitUntil: 'domcontentloaded', timeout: 60000 });
    await wait(6000); await consent(); await clickText(/reject non-essential|accept all/i); await wait(800); await shot('s01-ready');
    // Type the words shown, for ~10 s.
    const words = await page.$$eval('#words .word', (ws) => ws.slice(0, 40).map((w) => w.textContent));
    let n = 0;
    for (const w of words) { await page.keyboard.type(w + ' ', { delay: 55 }); n++; if (n === 6) await shot('s02-typing'); if (n === 14) await shot('s03-typing-more'); }
    await wait(16000); await shot('s04-result');
    await m.move(960, 700); await wait(1500); await shot('s05-result-chart');
  } else if (which === 'windy') {
    await page.goto('https://www.windy.com/?40.0,-40.0,3', { waitUntil: 'domcontentloaded', timeout: 60000 });
    await wait(9000); await consent(); await wait(1500); await shot('s01-wind-atlantic');
    await page.goto('https://www.windy.com/-Temperature-temp?temp,35.0,-90.0,4'); await wait(9000); await shot('s02-temperature');
    await page.goto('https://www.windy.com/-Rain-thunder-rain?rain,25.0,-75.0,4'); await wait(9000); await shot('s03-rain');
    await page.goto('https://www.windy.com/-Waves-waves?waves,30.0,-50.0,3'); await wait(9000); await shot('s04-waves');
    await page.goto('https://www.windy.com/?gust,47.6,-122.3,7'); await wait(9000); await shot('s05-gusts-city');
    await m.move(1100, 540); for (let i = 0; i < 4; i++) { await m.wheel(0, -300); await wait(700); } await wait(4000); await shot('s06-zoomed');
  } else if (which === 'lichess') {
    await page.goto('https://lichess.org/analysis', { waitUntil: 'domcontentloaded', timeout: 60000 });
    await wait(4000); await consent(); await shot('s01-board');
    // Play a short opening by clicking squares (board at right of nav; read its box).
    const board = await page.locator('cg-board').first().boundingBox();
    const sq = (f, r) => ({ x: board.x + (f + 0.5) * board.width / 8, y: board.y + (8 - r - 0.5) * board.height / 8 });
    const mv = async (a, b) => { const p = sq(...a), q = sq(...b); await m.click(p.x, p.y); await wait(250); await m.click(q.x, q.y); await wait(900); };
    const files = 'abcdefgh';
    const s = (x) => [files.indexOf(x[0]), Number(x[1]) - 1];
    for (const [a, b] of [['e2','e4'],['e7','e5'],['g1','f3'],['b8','c6'],['f1','b5'],['a7','a6']]) await mv(s(a), s(b));
    await shot('s02-opening');
    try { await page.keyboard.press('l'); await wait(6000); } catch {}
    await shot('s03-engine');
    for (const [a, b] of [['b5','a4'],['g8','f6'],['e1','g1']]) await mv(s(a), s(b));
    await wait(4000); await shot('s04-castled');
    await page.keyboard.press('f'); await wait(1500); await shot('s05-flipped');
  }
} catch (e) { console.error('capture error:', e.message); }
try { await cdp.send('Page.stopScreencast'); } catch {}
await ctx.close(); await browser.close();
if (frames.length > 2) {
  const lines = [];
  for (let i = 0; i < frames.length; i++) {
    const d = i + 1 < frames.length ? Math.min(2, Math.max(0.01, frames[i + 1].t - frames[i].t)) : 0.5;
    lines.push(`file '${frames[i].name}'`, `duration ${d.toFixed(3)}`);
  }
  lines.push(`file '${frames[frames.length - 1].name}'`);
  fs.writeFileSync(`${recDir}/list.txt`, lines.join('\n'));
  const { execFileSync } = await import('child_process');
  execFileSync('ffmpeg', ['-v', 'error', '-y', '-f', 'concat', '-safe', '0', '-i', `${recDir}/list.txt`, '-vf', 'fps=30,scale=1920:1080:force_original_aspect_ratio=decrease,pad=1920:1080:(ow-iw)/2:(oh-ih)/2,format=yuv420p', '-c:v', 'libx264', '-crf', '18', `${out}/${which}/v01-using-it.mp4`]);
  fs.rmSync(recDir, { recursive: true, force: true });
}
for (const f of fs.readdirSync(`${out}/${which}`)) console.log(which, f);
