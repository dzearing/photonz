#!/usr/bin/env node
// Does a reel move in space, or go slide to slide? Read off an export.
//
//   node Scripts/reel-motion.mjs <name>=<reel.mp4> [...] [--json out.json] [--skip-end S]
//
// The user, 2026-12-08, on a make_reel film: "the transitions are completely
// abrupt ... the motion is way too slow and slideshowish. sizzle reels move in
// space, they don't just go slide to slide". This puts numbers on both halves.
//
// The picture is read at 10 frames a second, 96x54 grey. A step is the mean
// change a pixel between two frames 0.1 s apart, in grey levels.
//
//   cuts        steps over 18: the picture changed all at once (a hard cut or
//               a flash).
//   moving      the share of the film, cuts left out, where the picture moves
//               at a pace a viewer reads as movement: a step of 2 or more. A
//               moving backdrop behind a still screen sits well under it; a
//               push, a slide, a turn or a whip is over it.
//   abrupt cuts the share of cuts where the picture was not moving on either
//               side: still for the 0.3 s before AND the 0.3 s after (no step
//               of 2 or more in either). A cut inside a move (a whip, a push
//               that carries over) is not abrupt; a still panel cut to a
//               still panel is.
//   longest still  the longest run of steps under 2 (cuts left out).
//
// --skip-end S leaves the last S seconds out (an end card held on purpose).
import { spawnSync } from 'child_process';
import fs from 'fs';

const argv = process.argv.slice(2);
const take = (flag) => { const i = argv.indexOf(flag); return i >= 0 ? argv.splice(i, 2)[1] : null; };
const jsonOut = take('--json');
const skipEnd = Number(take('--skip-end') ?? 0);
if (!argv.length) { console.error('usage: reel-motion.mjs <name>=<reel.mp4> [...] [--json out.json] [--skip-end S]'); process.exit(2); }

const W = 96, H = 54, FPS = 10, CUT = 18, MOVE = 2, AROUND = 3;

function steps(file) {
  const r = spawnSync('ffmpeg', ['-loglevel', 'error', '-i', file, '-vf', `fps=${FPS},scale=${W}:${H},format=gray`,
    '-f', 'rawvideo', '-'], { maxBuffer: 1 << 30 });
  if (r.status !== 0) throw new Error(`ffmpeg failed on ${file}: ${r.stderr}`);
  const buf = r.stdout, n = Math.floor(buf.length / (W * H)), out = [];
  for (let f = 1; f < n; f++) {
    let s = 0; const a = (f - 1) * W * H, b = f * W * H;
    for (let i = 0; i < W * H; i++) s += Math.abs(buf[a + i] - buf[b + i]);
    out.push(s / (W * H));
  }
  return out;
}

const results = [];
for (const pair of argv) {
  const at = pair.indexOf('=');
  const name = at > 0 ? pair.slice(0, at) : pair, file = at > 0 ? pair.slice(at + 1) : pair;
  let st = steps(file);
  if (skipEnd > 0) st = st.slice(0, Math.max(1, st.length - Math.round(skipEnd * FPS)));
  const isCut = st.map((v) => v > CUT);
  const body = st.filter((v, i) => !isCut[i]);
  const moving = body.filter((v) => v >= MOVE).length / Math.max(1, body.length);
  const cutAt = []; let abrupt = 0;
  for (let i = 0; i < st.length; i++) if (isCut[i] && !isCut[i - 1]) {
    cutAt.push(+((i + 1) / FPS).toFixed(1));
    const before = st.slice(Math.max(0, i - AROUND), i).filter((v) => v <= CUT);
    let j = i; while (isCut[j]) j++;
    const after = st.slice(j, j + AROUND).filter((v) => v <= CUT);
    if (!before.some((v) => v >= MOVE) && !after.some((v) => v >= MOVE)) abrupt++;
  }
  let run = 0, longest = 0;
  for (let i = 0; i < st.length; i++) { if (isCut[i]) continue; run = st[i] < MOVE ? run + 1 : 0; longest = Math.max(longest, run); }
  const sorted = [...body].sort((x, y) => x - y);
  const r = { name, seconds: +((st.length + 1) / FPS).toFixed(1), moving: +moving.toFixed(2),
    medianStep: +(sorted[Math.floor(sorted.length / 2)] ?? 0).toFixed(2),
    cuts: cutAt.length, abrupt, abruptShare: cutAt.length ? +(abrupt / cutAt.length).toFixed(2) : 0,
    longestStill: +(longest / FPS).toFixed(1), cutAt };
  results.push(r);
  console.log(`${name.padEnd(22)} ${String(r.seconds).padStart(5)} s  moving ${r.moving.toFixed(2)}  median step ${r.medianStep.toFixed(2)}  cuts ${r.cuts} (abrupt ${r.abrupt}, ${r.abruptShare.toFixed(2)})  longest still ${r.longestStill} s`);
}
if (jsonOut) fs.writeFileSync(jsonOut, JSON.stringify(results, null, 1) + '\n');
