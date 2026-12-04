#!/usr/bin/env node
// The measured bar for the set dressed with light (task
// `the-set-is-dressed-with-light-not-clip-art-shape`): how much a film moves
// over one second, how much over one frame, and whether words stay legible.
//
//   node Scripts/ambient-light-bar.mjs <video> [<video> ...] [--held] [--words x,y,w,h] [--json out.json]
//
// For every video: the mean difference (0 to 255 levels, grey, at 320 x 180)
// between frames one second apart, and between neighbouring frames, at every
// frame. With --held (reference films) a second that holds a cut is left out,
// so a cut does not read as motion: what is left is how fast a held shot
// drifts. The bar for an ambient effect is that its one-second difference
// lands inside the range the references' held seconds span (slow, alive) and
// its one-frame difference stays under 0.35 of its one-second difference
// (it moves smoothly, never flickers).
//
// --words gives a box (in the video's own pixels) holding dark words on a
// light card: each sampled frame reports the contrast between the box's
// darkest ink (2nd percentile luminance) and its card (90th percentile), as
// WCAG's (L1 + 0.05) / (L2 + 0.05).

import { spawnSync } from "node:child_process";
import { writeFileSync } from "node:fs";

const args = process.argv.slice(2);
const held = args.includes("--held");
const at = (flag) => { const i = args.indexOf(flag); return i >= 0 ? args[i + 1] : undefined; };
const wordsArg = at("--words");
const jsonOut = at("--json");
const videos = args.filter((a, i) => !a.startsWith("--") && !["--words", "--json"].includes(args[i - 1]));
if (!videos.length) {
  console.error("usage: ambient-light-bar.mjs <video> [...] [--held] [--words x,y,w,h] [--json out.json]");
  process.exit(2);
}

const W = 320, H = 180, FPS = 30;

function probeSize(video) {
  const r = spawnSync("ffprobe", ["-v", "error", "-select_streams", "v:0", "-show_entries", "stream=width,height",
    "-of", "csv=p=0", video], { encoding: "utf8" });
  const [w, h] = r.stdout.trim().split(",").map(Number);
  return { w, h };
}

function frames(video, filter, w, h, limitSeconds = 120) {
  const r = spawnSync("ffmpeg", ["-v", "error", "-t", String(limitSeconds), "-i", video, "-vf", filter,
    "-f", "rawvideo", "-pix_fmt", "gray", "-"], { maxBuffer: 1 << 30 });
  const size = w * h;
  const out = [];
  for (let i = 0; i + size <= r.stdout.length; i += size) out.push(r.stdout.subarray(i, i + size));
  return out;
}

function diff(a, b) {
  let total = 0;
  for (let i = 0; i < a.length; i++) total += Math.abs(a[i] - b[i]);
  return total / a.length;
}

const pct = (sorted, p) => sorted.length ? sorted[Math.min(sorted.length - 1, Math.floor(p * sorted.length))] : NaN;
const r2 = (x) => Math.round(x * 100) / 100;

const results = [];
for (const video of videos) {
  const grey = frames(video, `fps=${FPS},scale=${W}:${H}`, W, H);
  const step = grey.map((f, i) => (i + 1 < grey.length ? diff(f, grey[i + 1]) : null)).slice(0, -1);
  const seconds = [];
  const neighbours = [];
  for (let i = 0; i + FPS < grey.length; i += 3) {
    const inside = step.slice(i, i + FPS);
    // A cut is one frame that changes far more than the rest of its second.
    if (held && Math.max(...inside) > Math.max(6, 4 * (inside.reduce((s, x) => s + x, 0) / inside.length))) continue;
    seconds.push(diff(grey[i], grey[i + FPS]));
    neighbours.push(...inside);
  }
  seconds.sort((a, b) => a - b);
  neighbours.sort((a, b) => a - b);
  const result = {
    video,
    heldSeconds: seconds.length,
    second: { p10: r2(pct(seconds, 0.1)), p25: r2(pct(seconds, 0.25)), median: r2(pct(seconds, 0.5)), p75: r2(pct(seconds, 0.75)) },
    frame: { median: r2(pct(neighbours, 0.5)), p95: r2(pct(neighbours, 0.95)) },
  };
  result.smoothness = r2(result.frame.median / Math.max(result.second.median, 1e-6));
  if (wordsArg) {
    const [bx, by, bw, bh] = wordsArg.split(",").map(Number);
    const { w, h } = probeSize(video);
    const crop = frames(video, `fps=2,crop=${bw}:${bh}:${bx}:${by},format=rgb24,format=gray`, bw, bh);
    const lin = (v) => { const c = v / 255; return c <= 0.04045 ? c / 12.92 : Math.pow((c + 0.055) / 1.055, 2.4); };
    const ratios = crop.map((f) => {
      const ls = Array.from(f, lin).sort((a, b) => a - b);
      const ink = pct(ls, 0.02), card = pct(ls, 0.9);
      return (card + 0.05) / (ink + 0.05);
    }).sort((a, b) => a - b);
    result.words = { box: [bx, by, bw, bh], videoSize: [w, h], worstContrast: r2(ratios[0]), medianContrast: r2(pct(ratios, 0.5)) };
  }
  results.push(result);
  console.log(`${video.split("/").pop()}: 1 s apart median ${result.second.median} (p25 ${result.second.p25}, p75 ${result.second.p75}) over ${result.heldSeconds} seconds; `
    + `1 frame apart median ${result.frame.median}, so ${result.smoothness} of a second's change per frame`
    + (result.words ? `; words worst contrast ${result.words.worstContrast}:1` : ""));
}
if (jsonOut) writeFileSync(jsonOut, JSON.stringify(results, null, 2));
