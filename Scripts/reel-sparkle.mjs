#!/usr/bin/env node
// A reel's light holds still from frame to frame: no glints, specks or edge
// pixels that blink on and off (queue/reel-lessons.md, "Light that holds
// still").
//
//   node Scripts/reel-sparkle.mjs <reel.mp4> [--every 1] [--json out.json]
//   node Scripts/reel-sparkle.mjs <frame-a.png> <frame-b.png> <frame-c.png>
//
// Also floor 15 of Scripts/reel-floors.mjs.
//
// Each reading is three frames in a row. A pixel SPARKLES when the middle
// frame stands off both of its neighbours the same way by more than 0.1 in
// linear light (on, off, on again, or off, on, off) and no pixel next to it
// does. Anything that moves smoothly (a pan, a fade) changes one way across
// three frames and is never counted; a real glint sweeping by blinks in a
// streak or a clump and is not counted either. A reading fails at more than
// SPARKLE_BAR of its pixels.
//
// Why: the lighthouse film (2026-12-20) passed floor 13 (specks in one
// frame) and the user still saw "small reflections flicker pixels off and on
// causing noise rather than smooth, consistent lighting": its thin rails'
// specks were few in any one frame and on different pixels in the next.
// Measured with this check (task rendered-light-holds-still-from-frame-to-
// frame-n): the user's finished export of that film fails 14 of 60 readings,
// worst 0.031 per cent, its draft 26 of 60, worst 0.046; two seconds of its
// gallery traced again before the fix 0.009, after it 0.004, and a 256-sample
// trace of the same frames 0.004. Reels with no traced light read 0.004 to
// 0.006 (compression and moving type).
import { spawnSync } from 'child_process';
import fs from 'fs';

export const SPARKLE_BAR = 0.00007; // a share of the frame's pixels

const LINEAR = Array.from({ length: 256 }, (_, v) => {
  const c = v / 255;
  return c <= 0.04045 ? c / 12.92 : ((c + 0.055) / 1.055) ** 2.4;
});

function size(file) {
  const probe = spawnSync('ffprobe', ['-v', 'error', '-select_streams', 'v:0', '-show_entries', 'stream=width,height', '-of', 'csv=p=0', file], { encoding: 'utf8' });
  const [W, H] = probe.stdout.trim().split(',').map(Number);
  return { W, H };
}

/// `count` frames in a row from `at` seconds (all of a picture file), grey.
function frames(file, at, count) {
  const { W, H } = size(file);
  const seek = at === undefined ? [] : ['-ss', String(at)];
  const r = spawnSync('ffmpeg', ['-v', 'error', ...seek, '-i', file, '-frames:v', String(count), '-f', 'rawvideo', '-pix_fmt', 'gray', '-'], { maxBuffer: 2 ** 30 });
  if (r.status !== 0 || r.stdout.length < W * H * count) throw new Error(`ffmpeg could not read ${count} frames of ${file}${at === undefined ? '' : ` at ${at} s`}`);
  return Array.from({ length: count }, (_, i) => ({ values: r.stdout.subarray(i * W * H, (i + 1) * W * H), width: W, height: H }));
}

/// The share of the middle frame's pixels that blink against both
/// neighbours on their own: no pixel round them blinks too. A real glint
/// that moves (a lens's prisms turning, a lit edge sweeping by) blinks in
/// streaks and clumps, a clean render's as much as a noisy one's; noise
/// blinks a pixel at a time.
export function sparkleShare(a, b, c, by = 0.1) {
  const W = b.width, H = b.height;
  const blinks = new Uint8Array(W * H);
  for (let i = 0; i < W * H; i++) {
    const lb = LINEAR[b.values[i]], la = LINEAR[a.values[i]], lc = LINEAR[c.values[i]];
    if ((lb - la > by && lb - lc > by) || (la - lb > by && lc - lb > by)) blinks[i] = 1;
  }
  let n = 0;
  for (let y = 0; y < H; y++) for (let x = 0; x < W; x++) {
    if (!blinks[y * W + x]) continue;
    let alone = true;
    for (let dy = -1; dy <= 1 && alone; dy++) for (let dx = -1; dx <= 1; dx++) {
      const xx = x + dx, yy = y + dy;
      if ((dx || dy) && xx >= 0 && yy >= 0 && xx < W && yy < H && blinks[yy * W + xx]) { alone = false; break; }
    }
    if (alone) n++;
  }
  return n / (W * H);
}

/// Every `every` seconds of a reel (at most 60 readings, spread over it).
export function reelSparkle(file, every = 1) {
  const len = Number(spawnSync('ffprobe', ['-v', 'error', '-show_entries', 'format=duration', '-of', 'csv=p=0', file], { encoding: 'utf8' }).stdout.trim());
  const step = Math.max(every, len / 60);
  const rows = [];
  for (let t = 0; t < len - 0.2; t += step) {
    const [a, b, c] = frames(file, t, 3);
    rows.push({ at: Number(t.toFixed(2)), share: sparkleShare(a, b, c) });
  }
  return { readings: rows, findings: rows.filter((r) => r.share > SPARKLE_BAR) };
}

if (import.meta.url === `file://${process.argv[1]}`) {
  const args = process.argv.slice(2);
  const opt = (name) => { const i = args.indexOf(name); return i >= 0 ? args[i + 1] : undefined; };
  const files = args.filter((a, i) => !a.startsWith('--') && !(i > 0 && args[i - 1].startsWith('--')));
  if (!files.length) { console.error('usage: reel-sparkle.mjs <reel.mp4> [--every 1] [--json out.json] | <a.png> <b.png> <c.png>'); process.exit(2); }
  const rows = files.length === 3
    ? [{ at: null, share: sparkleShare(...files.map((f) => frames(f, undefined, 1)[0])) }]
    : reelSparkle(files[0], Number(opt('--every') ?? 1)).readings;
  if (!rows.length) { console.error('no readings: the reel is shorter than three frames'); process.exit(2); }
  const worst = rows.reduce((p, q) => (q.share > p.share ? q : p));
  const failed = rows.filter((r) => r.share > SPARKLE_BAR);
  for (const r of rows) console.log(`${r.at === null ? 'frames' : `${r.at.toFixed(1)} s`}  sparkle ${(r.share * 100).toFixed(3)}%${r.share > SPARKLE_BAR ? '  FAIL' : ''}`);
  console.log(failed.length ? `${failed.length} of ${rows.length} readings sparkle; worst ${(worst.share * 100).toFixed(3)}% (bar ${(SPARKLE_BAR * 100).toFixed(3)}%)`
    : `holds still: worst ${(worst.share * 100).toFixed(3)}% (bar ${(SPARKLE_BAR * 100).toFixed(3)}%)`);
  const json = opt('--json');
  if (json) fs.writeFileSync(json, JSON.stringify({ bar: SPARKLE_BAR, readings: rows }, null, 2));
  process.exit(failed.length ? 1 : 0);
}
