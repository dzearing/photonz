#!/usr/bin/env node
// How alike two reels look, read off their contact sheets: the originality bar
// of the commercial-VFX reels task (sizzle-reels-that-compete-with-commercial-vfx-or).
//
//   node Scripts/reel-likeness.mjs <name>=<reel.mp4> [<name>=<reel.mp4> ...]
//        [--frames 24] [--new <name>[,<name>...]] [--bar 0.7] [--json out.json]
//
// Each reel is sampled at --frames evenly spaced frames (the sheet), every
// frame shrunk to 32x18. Two frames are compared two ways:
//   layout  the correlation of their grey levels (where things sit, what is
//           bright and what is dark)
//   colour  one minus half the L1 distance of their 4x4x4 colour histograms
//           (palette and grade)
// and a frame pair is alike by the geometric mean of the two: it has to share
// both the composition and the palette. Colour alone matched every dark film
// to every other one (a 4x4x4 histogram puts most of a dark grade in one bin),
// and layout alone misses a re-shoot that moved things a little.
// Each frame of A takes its best match anywhere in B and the other way round;
// a reel pair's likeness is the mean of those best matches, 0 to 1. It is
// order free: two reels with the same shots cut in a different order still
// read as alike.
//
// Calibrated 2026-12-07 on 17 reels (7 of ours, 4 earlier ads, 6 commercial
// product films): re-shoots of one storyboard (photonz-reel-3, -4, -7) read
// 0.87 to 0.93, two reels from one make_reel template (Photonz and Ghoztty)
// 0.73, every other pair 0.58 or less, and commercial films against each other
// 0.46 or less. The bar of 0.70 fails the re-shoots and the template twins and
// passes the rest. Matrix: queue/audits/2026-12-07-sizzle-vfx-floor.json.
//
// A pair breaks the bar when the whole sheets or the openings are over it.
//
// With --new, only pairs that involve a named new reel are judged against the
// bar (earlier reels are allowed to be alike each other) and the script exits
// 1 when any of them is over it. Without --new every pair is judged.
import { execFileSync } from 'child_process';
import fs from 'fs';

const argv = process.argv.slice(2);
function take(flag, fallback) {
  const i = argv.indexOf(flag);
  if (i < 0) return fallback;
  const v = argv[i + 1];
  argv.splice(i, 2);
  return v;
}
const FRAMES = Number(take('--frames', 24));
const BAR = Number(take('--bar', 0.7));
const NEW = (take('--new', '') || '').split(',').filter(Boolean);
const JSON_OUT = take('--json', null);
if (argv.length < 2) {
  console.error('usage: reel-likeness.mjs <name>=<reel.mp4> <name>=<reel.mp4> [...] [--frames 24] [--new a,b] [--bar 0.7] [--json out.json]');
  process.exit(2);
}

const W = 32, H = 18;

function sheet(mp4) {
  const len = Number(execFileSync('ffprobe', ['-v', 'error', '-show_entries', 'format=duration', '-of', 'csv=p=0', mp4]).toString());
  const frames = [];
  for (let k = 0; k < FRAMES; k++) {
    // Centre of each slice, so the first black frame and the last fade out are not sampled.
    const t = (len * (k + 0.5)) / FRAMES;
    const buf = execFileSync('ffmpeg', ['-loglevel', 'error', '-ss', t.toFixed(3), '-i', mp4, '-frames:v', '1',
      '-vf', `scale=${W}:${H}:flags=area,format=rgb24`, '-f', 'rawvideo', '-'], { maxBuffer: 1 << 20 });
    if (buf.length < W * H * 3) continue;
    frames.push(features(buf));
  }
  return { len, frames };
}

function features(buf) {
  const n = W * H;
  const grey = new Float64Array(n);
  const hist = new Float64Array(64);
  for (let i = 0; i < n; i++) {
    const r = buf[i * 3], g = buf[i * 3 + 1], b = buf[i * 3 + 2];
    grey[i] = 0.2126 * r + 0.7152 * g + 0.0722 * b;
    hist[(r >> 6) * 16 + (g >> 6) * 4 + (b >> 6)] += 1 / n;
  }
  let mean = 0;
  for (const v of grey) mean += v / n;
  let sd = 0;
  for (const v of grey) sd += (v - mean) ** 2 / n;
  sd = Math.sqrt(sd);
  // A flat frame (black, one colour) has no layout to compare.
  const z = sd < 4 ? null : grey.map((v) => (v - mean) / sd);
  return { z, hist };
}

function frameLikeness(a, b) {
  let colour = 0;
  for (let i = 0; i < 64; i++) colour += Math.abs(a.hist[i] - b.hist[i]);
  colour = Math.max(0, 1 - colour / 2);
  let layout = 0;
  if (a.z && b.z) {
    let s = 0;
    for (let i = 0; i < a.z.length; i++) s += a.z[i] * b.z[i];
    layout = Math.max(0, s / a.z.length);
  }
  return { layout, colour, both: Math.sqrt(layout * colour) };
}

function oneWay(A, B, key) {
  let sum = 0;
  for (const fa of A.frames) {
    let best = 0;
    for (const fb of B.frames) best = Math.max(best, frameLikeness(fa, fb)[key]);
    sum += best;
  }
  return sum / Math.max(1, A.frames.length);
}

function likeness(A, B, key = 'both') {
  return (oneWay(A, B, key) + oneWay(B, A, key)) / 2;
}

// The first sixth of each sheet against the other's: an opening shot lifted
// from an earlier reel shows here even when the rest of the film is new.
function opening(A, B) {
  const head = (R) => ({ frames: R.frames.slice(0, Math.max(2, Math.round(R.frames.length / 6))) });
  return likeness(head(A), head(B));
}

const reels = argv.map((pair) => {
  const at = pair.indexOf('=');
  const name = at > 0 ? pair.slice(0, at) : pair;
  const file = at > 0 ? pair.slice(at + 1) : pair;
  process.stderr.write(`sheet ${name}\n`);
  return { name, file, ...sheet(file) };
});

const pairs = [];
for (let i = 0; i < reels.length; i++) {
  for (let j = i + 1; j < reels.length; j++) {
    const a = reels[i], b = reels[j];
    const judged = NEW.length === 0 || NEW.includes(a.name) || NEW.includes(b.name);
    const value = likeness(a, b);
    pairs.push({
      a: a.name, b: b.name,
      likeness: +value.toFixed(3),
      layout: +likeness(a, b, 'layout').toFixed(3),
      colour: +likeness(a, b, 'colour').toFixed(3),
      opening: +opening(a, b).toFixed(3),
      judged,
      over: judged && (value > BAR || opening(a, b) > BAR),
    });
  }
}
pairs.sort((p, q) => q.likeness - p.likeness);
const f = (v) => v.toFixed(3);
console.log(`bar ${BAR}: a pair over it, whole sheet or opening, reads as the same film`);
for (const p of pairs) {
  console.log(`${p.over ? 'OVER ' : p.judged ? 'ok   ' : '     '}${f(p.likeness)}  layout ${f(p.layout)} colour ${f(p.colour)} opening ${f(p.opening)}  ${p.a}  ~  ${p.b}`);
}
if (JSON_OUT) fs.writeFileSync(JSON_OUT, JSON.stringify({ bar: BAR, frames: FRAMES, reels: reels.map((r) => ({ name: r.name, file: r.file, seconds: +r.len.toFixed(1) })), pairs }, null, 2) + '\n');
process.exit(pairs.some((p) => p.over) ? 1 : 0);
