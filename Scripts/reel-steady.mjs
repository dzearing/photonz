#!/usr/bin/env node
// Whether a reel's long moves keep going, or pulse: slow down and speed up
// again and again at even intervals, the mark of a move keyed at many moments
// with an ease at every key (craft floor 14 of queue/reel-lessons.md).
//
//   node Scripts/reel-steady.mjs --reel <reel.mp4> [--from 49 --to 55] [--json out.json]
//
// The user on the sports car film, 2026-12-20: "when we 3d orbit, it's not
// smooth, it's stuttery like we move to a new place and then slow and then
// move to a new place and then slow. it's somewhat subtle but very obvious to
// the eye." Its car was keyed every half second with an ease at each key, and
// the picture's change from frame to frame fell from about 2 to 0.35 at every
// fifteenth frame.
//
// Read: how much the picture changes from each frame to the next, at the
// film's own frame rate, whole and in a 16 by 9 grid. A DIP is a moment the
// change falls under 0.6 of the hump either side of it, with the same parts of
// the picture moving in both humps (one move interrupted, rather than one
// piece arriving after another). Five dips or more in a row at even
// intervals (each within a fifth of their middle one, 0.25 to 2.5 s) are a
// pulse. A move that slows once, or stops where the story stops, is not.
import { spawnSync } from 'child_process';
import fs from 'fs';

const W = 240, H = 135, GX = 16, GY = 9;
export const DIP = 0.6, ALIKE = 0.8, EVEN = 0.2, IN_A_ROW = 5, SHORTEST = 0.25, LONGEST = 2.5, FAINTEST = 0.15, CUT = 18;

function rate(file) {
  const r = spawnSync('ffprobe', ['-v', 'error', '-select_streams', 'v:0', '-show_entries', 'stream=avg_frame_rate', '-of', 'csv=p=0', file], { encoding: 'utf8' });
  const [a, b] = r.stdout.trim().split(',')[0].split('/').map(Number);
  return a / (b || 1);
}

/** The change from each frame to the next: whole, and by part of the picture. */
export function changes(file, { from = 0, to = null } = {}) {
  const span = [...(from ? ['-ss', String(from)] : []), ...(to ? ['-t', String(to - from)] : [])];
  const r = spawnSync('ffmpeg', ['-v', 'error', ...span, '-i', file, '-vf', `scale=${W}:${H}:flags=area`, '-fps_mode', 'passthrough', '-f', 'rawvideo', '-pix_fmt', 'gray', '-'], { maxBuffer: 2 ** 31 });
  if (r.status !== 0) throw new Error(`ffmpeg failed on ${file}: ${r.stderr}`);
  const size = W * H, count = Math.floor(r.stdout.length / size), out = [];
  for (let k = 1; k < count; k++) {
    const a = (k - 1) * size, b = k * size, parts = new Float64Array(GX * GY);
    let sum = 0;
    for (let y = 0, i = 0; y < H; y++) {
      const row = Math.floor(y * GY / H) * GX;
      for (let x = 0; x < W; x++, i++) {
        const d = Math.abs(r.stdout[b + i] - r.stdout[a + i]);
        sum += d;
        parts[row + Math.floor(x * GX / W)] += d;
      }
    }
    out.push({ whole: sum / size, parts });
  }
  return out;
}

const alike = (a, b) => {
  let ab = 0, aa = 0, bb = 0;
  for (let i = 0; i < a.length; i++) { ab += a[i] * b[i]; aa += a[i] * a[i]; bb += b[i] * b[i]; }
  return aa && bb ? ab / Math.sqrt(aa * bb) : 0;
};

/** The pulses in a list of frame to frame changes at `fps`. */
export function pulses(steps, fps, from = 0) {
  // Walk the line turning point by turning point: a trough counts once the
  // line has climbed back out of it, a hump once it has fallen far enough.
  // One odd frame (a key frame of the video's own) is not a turning point.
  const raw = steps.map(s => s.whole), turns = [];
  const d = raw.map((v, i) => v > CUT || i === 0 || i === raw.length - 1 ? v : [raw[i - 1], v, raw[i + 1]].sort((a, b) => a - b)[1]);
  let low = 0, high = 0, rising = true;
  for (let i = 1; i < d.length; i++) {
    if (d[i] > CUT) { turns.push({ cut: true, at: i }); low = high = Math.min(i + 1, d.length - 1); rising = true; continue; }
    if (rising) {
      if (d[i] > d[high]) high = i;
      else if (d[i] < d[high] * DIP && d[high] > FAINTEST) { turns.push({ hump: true, at: high }); low = i; rising = false; }
    } else if (d[i] < d[low]) low = i;
    else if (d[low] < d[i] * DIP && d[i] > FAINTEST) { turns.push({ at: low }); high = i; rising = true; }
  }
  if (rising && d[high] > FAINTEST) turns.push({ hump: true, at: high });
  const moved = (a, b) => {
    const sum = new Float64Array(GX * GY);
    for (let i = a; i <= b; i++) steps[i].parts.forEach((v, j) => { sum[j] += v; });
    // Softened over the parts beside, so an edge crossing into the next part
    // still reads as the same thing.
    return sum.map((_, j) => {
      let all = 0;
      const x = j % GX, y = Math.floor(j / GX);
      for (let v = Math.max(0, y - 1); v <= Math.min(GY - 1, y + 1); v++) for (let u = Math.max(0, x - 1); u <= Math.min(GX - 1, x + 1); u++) all += sum[v * GX + u];
      return all;
    });
  };
  // Each trough between two humps of the same move.
  const dips = [];
  for (let k = 1; k + 1 < turns.length; k++) {
    const t = turns[k], l = turns[k - 1], r = turns[k + 1];
    if (t.cut || t.hump || !l.hump || !r.hump) continue;
    // What moves in the fifth of a second either side of it: a thing turning
    // is soon somewhere else in the picture, but not that soon.
    const near = Math.max(2, Math.round(fps / 5));
    if (alike(moved(Math.max(l.at, t.at - near), t.at), moved(t.at, Math.min(r.at, t.at + near))) < ALIKE) continue;
    dips.push({ at: t.at / fps, share: d[t.at] / Math.min(d[l.at], d[r.at]) });
  }
  const found = [];
  for (let i = 0; i < dips.length;) {
    let j = i + 1;
    const gaps = [];
    while (j < dips.length) {
      const gap = dips[j].at - dips[j - 1].at, all = [...gaps, gap].sort((p, q) => p - q), middle = all[all.length >> 1];
      if (gap < SHORTEST || gap > LONGEST || all.some(g => Math.abs(g - middle) > Math.max(EVEN * middle, 1.5 / fps))) break;
      gaps.push(gap);
      j++;
    }
    if (j - i >= IN_A_ROW) {
      const middle = [...gaps].sort((p, q) => p - q)[gaps.length >> 1], shares = dips.slice(i, j).map(x => x.share).sort((p, q) => p - q);
      found.push({ at: +(from + dips[i].at).toFixed(1), until: +(from + dips[j - 1].at).toFixed(1), dips: j - i, every: +middle.toFixed(2), fallsTo: +shares[shares.length >> 1].toFixed(2) });
    }
    i = Math.max(j - 1, i + 1);
  }
  return found;
}

export function reelSteady(file, span = {}) {
  const fps = rate(file);
  return { findings: pulses(changes(file, span), fps, span.from || 0) };
}

if (process.argv[1] && fs.realpathSync(process.argv[1]) === fs.realpathSync(new URL(import.meta.url).pathname)) {
  const argv = process.argv.slice(2), value = k => { const i = argv.indexOf(k); return i < 0 ? null : argv[i + 1]; };
  const file = value('--reel');
  if (!file) { console.error('usage: node Scripts/reel-steady.mjs --reel <reel.mp4> [--from s --to s] [--json out.json]'); process.exit(2); }
  const { findings } = reelSteady(file, { from: Number(value('--from') || 0), to: value('--to') ? Number(value('--to')) : null });
  if (value('--json')) fs.writeFileSync(value('--json'), JSON.stringify(findings, null, 1));
  for (const f of findings) console.log(`PULSES  ${f.at} to ${f.until} s: ${f.dips} dips, one every ${f.every} s, the motion falling to ${f.fallsTo} of what it was`);
  if (!findings.length) console.log('steady: no move pulses');
  process.exit(findings.length ? 1 : 0);
}
