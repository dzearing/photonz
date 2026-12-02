// Renders a reel page frame by frame (30 fps) into PNGs for ffmpeg.
//   PAGE=reel.html BPM=120 T0=-0.05 TOTAL=172 node render.mjs <outDir> <beats> [frame,frame,...]
// PAGE   the page beside this script; it must define window.render(t) for t in seconds
// BPM/T0 the music's tempo and the music time (s) of plan beat 0 (from make_music's beats)
// TOTAL  the plan's length in beats; START offsets the first frame (re-render one stretch)
// A third argument renders only those frame numbers (stills to check a moment).
// Needs playwright-core (npm i playwright-core) and Google Chrome.
import { chromium } from 'playwright-core';
import fs from 'fs';
const [, , outDir, beatsArg, only] = process.argv;
const PAGE = process.env.PAGE || 'reel.html', T0 = process.env.T0 || '0', TOTAL = process.env.TOTAL || '';
const BPM = Number(process.env.BPM || 128), FPS = 30, BEAT = 60 / BPM, beats = Number(beatsArg || 24.5);
fs.mkdirSync(outDir, { recursive: true });
const browser = await chromium.launch({ executablePath: '/Applications/Google Chrome.app/Contents/MacOS/Google Chrome',
  args: ['--allow-file-access-from-files', '--force-color-profile=srgb'] });
const page = await browser.newPage({ viewport: { width: 1920, height: 1200 } });
await page.goto('file://' + new URL('./' + PAGE, import.meta.url).pathname + (TOTAL ? '?total=' + TOTAL : '') + '#' + BPM + ',' + T0);
await page.evaluate(() => document.fonts.ready);
await page.waitForTimeout(500);
const START = Number(process.env.START || 0);
const frames = only ? only.split(',').map(Number) : [...Array(Math.round(beats * BEAT * FPS)).keys()].map(f => f + START);
for (const f of frames) {
  await page.evaluate(t => window.render(t), f / FPS);
  await page.screenshot({ path: `${outDir}/f${String(f).padStart(5, '0')}.png` });
}
await browser.close();
console.log('frames', frames.length);
