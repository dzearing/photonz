#!/usr/bin/env node
// A reel's light is smooth: no static on floors, walls, glass or paint
// (queue/reel-lessons.md, "Smooth light, smooth surfaces").
//
//   node Scripts/reel-specks.mjs <frame.png> [--json]
//   node Scripts/reel-specks.mjs --reel <reel.mp4> [--every 1] [--json out.json]
//
// Also floor 13 of Scripts/reel-floors.mjs.
//
// A speck is a pixel brighter than the median of its 9 by 9 neighbourhood by
// more than 0.1 in linear light AND brighter than every one of its eight
// neighbours by more than 0.05: a point on its own, the sparkle of a few
// lucky samples, never the corner or the line of a real bright shape (which
// the median alone takes for one). A frame fails at more than SPECK_BAR of
// its pixels.
//
// Measured 2026-12-18 on the sports car reel's frame at 44 s (task
// rendered-light-is-smooth-no-static-or-speckle-on): draft 1 as the user saw
// it 0.21 per cent, the same frame traced again before the fix 0.33 (draft)
// and 0.07 (finished), after it 0.01 or less at both.
//
// The user, 2026-12-17: "light only causes speckling when the texturing of
// the floor is gritty. Most of the time, light becomes diffused and
// distributed naturally so that speckling like this is soft and non visible."
import { spawnSync } from 'child_process';
import fs from 'fs';

export const SPECK_BAR = 0.0005; // a share of the frame's pixels

/// Grey values (gamma encoded) of one frame of a picture or a video.
function grey(file, at) {
  const probe = spawnSync('ffprobe', ['-v', 'error', '-select_streams', 'v:0', '-show_entries', 'stream=width,height', '-of', 'csv=p=0', file], { encoding: 'utf8' });
  const [W, H] = probe.stdout.trim().split(',').map(Number);
  const seek = at === undefined ? [] : ['-ss', String(at)];
  const r = spawnSync('ffmpeg', ['-v', 'error', ...seek, '-i', file, '-frames:v', '1', '-f', 'rawvideo', '-pix_fmt', 'gray', '-'], { maxBuffer: 2 ** 28 });
  if (r.status !== 0 || r.stdout.length < W * H) throw new Error(`ffmpeg could not read ${file}${at === undefined ? '' : ` at ${at} s`}`);
  return { values: r.stdout, width: W, height: H };
}

const LINEAR = Array.from({ length: 256 }, (_, v) => {
  const c = v / 255;
  return c <= 0.04045 ? c / 12.92 : ((c + 0.055) / 1.055) ** 2.4;
});

/// The share of a frame's pixels that are specks.
export function speckShare({ values, width, height }) {
  const r = 4, want = 41;
  let specks = 0, seen = 0;
  for (let y = r; y < height - r; y++) {
    const hist = new Int32Array(256);
    for (let yy = y - r; yy <= y + r; yy++) for (let x = 0; x < 2 * r + 1; x++) hist[values[yy * width + x]]++;
    for (let x = r; x < width - r; x++) {
      if (x > r) {
        for (let yy = y - r; yy <= y + r; yy++) { hist[values[yy * width + x - r - 1]]--; hist[values[yy * width + x + r]]++; }
      }
      seen++;
      const c = values[y * width + x];
      const lc = LINEAR[c];
      if (lc < 0.1) continue;
      let n = 0, m = 0;
      while (m < 255) { n += hist[m]; if (n >= want) break; m++; }
      if (lc - LINEAR[m] <= 0.1) continue;
      let alone = true;
      for (let dy = -1; dy <= 1 && alone; dy++) for (let dx = -1; dx <= 1; dx++) {
        if ((dx || dy) && lc - LINEAR[values[(y + dy) * width + x + dx]] <= 0.05) { alone = false; break; }
      }
      if (alone) specks++;
    }
  }
  return specks / Math.max(seen, 1);
}

/// Every `every` seconds of a reel (at most 60 frames, spread over it): each
/// reading, and the frames over the bar.
export function reelSpecks(file, every = 1) {
  const len = Number(spawnSync('ffprobe', ['-v', 'error', '-show_entries', 'format=duration', '-of', 'csv=p=0', file], { encoding: 'utf8' }).stdout.trim());
  const step = Math.max(every, len / 60);
  const rows = [];
  for (let t = 0; t < len - 0.05; t += step) rows.push({ at: Number(t.toFixed(2)), share: speckShare(grey(file, t)) });
  return { readings: rows, findings: rows.filter((r) => r.share > SPECK_BAR) };
}

if (import.meta.url === `file://${process.argv[1]}`) {
  const args = process.argv.slice(2);
  const opt = (name) => { const i = args.indexOf(name); return i >= 0 ? args[i + 1] : undefined; };
  const reel = opt('--reel');
  const rows = [];
  if (reel) {
    rows.push(...reelSpecks(reel, Number(opt('--every') ?? 1)).readings);
  } else {
    const file = args.find((a) => !a.startsWith('--'));
    if (!file) { console.error('usage: reel-specks.mjs <frame.png> | --reel <reel.mp4> [--every 1] [--json out.json]'); process.exit(2); }
    rows.push({ at: null, share: speckShare(grey(file)) });
  }
  const worst = rows.reduce((a, b) => (b.share > a.share ? b : a));
  const failed = rows.filter((r) => r.share > SPECK_BAR);
  for (const r of rows) console.log(`${r.at === null ? 'frame' : `${r.at.toFixed(1)} s`}  specks ${(r.share * 100).toFixed(3)}%${r.share > SPECK_BAR ? '  FAIL' : ''}`);
  console.log(failed.length ? `${failed.length} of ${rows.length} frames speckled; worst ${(worst.share * 100).toFixed(3)}% (bar ${SPECK_BAR * 100}%)`
    : `smooth: worst ${(worst.share * 100).toFixed(3)}% (bar ${SPECK_BAR * 100}%)`);
  const json = opt('--json');
  if (json) fs.writeFileSync(json, JSON.stringify({ bar: SPECK_BAR, frames: rows }, null, 2));
  process.exit(failed.length ? 1 : 0);
}
