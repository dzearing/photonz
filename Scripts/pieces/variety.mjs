#!/usr/bin/env node
// How varied a reel looks over time: the measure the Compose Shot task
// (re-mocking-the-app-for-an-ad-hero-compositions-t) holds a reel to.
//
//   node Scripts/pieces/variety.mjs <reel.mp4> [--from S] [--to S] [--fps 2]
//
// Takes the reel at 2 frames a second, each frame shrunk to 64 x 36 grey, and
// measures each step: the mean difference, in grey levels of 255, between a
// frame and the one before it. A step under 2.0 is a look-alike (nothing a
// person would see change in half a second). Prints the longest run of
// look-alike frames, at 2.0 and at 3.0, and where it is. The bar: no run of
// four look-alike frames at 2.0 (the Photonz reel take 1 held one for 17).
//
// Measure a reel on a still backdrop: a moving backdrop changes every frame
// and flatters the number.

import { spawnSync } from "node:child_process";

const argv = process.argv.slice(2);
const opt = (name, fallback) => {
  const at = argv.indexOf(name);
  return at >= 0 ? Number(argv.splice(at, 2)[1]) : fallback;
};
const from = opt("--from", 0), to = opt("--to", undefined), fps = opt("--fps", 2);
const [file] = argv;
if (!file) { console.error("usage: variety.mjs <reel.mp4> [--from S] [--to S] [--fps 2]"); process.exit(2); }
const W = 64, H = 36;
const args = ["-v", "error", "-ss", String(from)];
if (to !== undefined) args.push("-to", String(to));
args.push("-i", file, "-vf", `fps=${fps},scale=${W}:${H}:flags=area,format=gray`, "-f", "rawvideo", "-");
const out = spawnSync("ffmpeg", args, { maxBuffer: 1 << 28 });
if (out.status !== 0) { console.error(String(out.stderr)); process.exit(1); }
const raw = out.stdout, size = W * H, n = Math.floor(raw.length / size);
const steps = [];
for (let k = 1; k < n; k++) {
  let sum = 0;
  for (let i = 0; i < size; i++) sum += Math.abs(raw[k * size + i] - raw[(k - 1) * size + i]);
  steps.push(sum / size);
}
function longest(bar) {
  let best = { frames: 1, at: from }, run = 1;
  for (let k = 0; k < steps.length; k++) {
    run = steps[k] < bar ? run + 1 : 1;
    if (run > best.frames) best = { frames: run, at: from + (k + 2 - run) / fps };
  }
  return best;
}
const median = [...steps].sort((a, b) => a - b)[Math.floor(steps.length / 2)] ?? 0;
const result = { file, frames: n, fps, medianStep: +median.toFixed(2) };
for (const bar of [2, 3]) {
  const r = longest(bar);
  result[`longestRunUnder${bar}`] = r.frames;
  result[`longestRunUnder${bar}At`] = +r.at.toFixed(1);
}
result.passes = result.longestRunUnder2 < 4;
console.log(JSON.stringify(result));
