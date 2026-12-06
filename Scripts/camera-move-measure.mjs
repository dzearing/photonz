#!/usr/bin/env node
// How a camera move reads in a written video (task
// a-camera-for-the-whole-edit-drift-push-in-whip-p): patches tracked frame to
// frame at full size, so a drift that creeps, a whip that smears and a path
// that stalls at its keys can each be put as a number.
//
//   node Scripts/camera-move-measure.mjs track <video.mp4> <from s> <to s> [x,y;x,y...]
//       per frame: how far each patch moved since the frame before (px)
//   node Scripts/camera-move-measure.mjs drift <video.mp4> <from s> <to s> [x,y]
//       a hold with a drift: px a second, the least and most a frame moved,
//       and how many frames did not move at all (a step or a stall)
//   node Scripts/camera-move-measure.mjs stalls <video.mp4> <from s> <to s> [x,y;x,y...]
//       a path through keys: places the speed fell under 35% of what it was
//       either side (stopped and went again), per patch
//   node Scripts/camera-move-measure.mjs edge <video.mp4> <from s> <to s> <y[,y...]>
//       a hold with a drift, read off a hard edge instead of a patch: where
//       the first edge from the left crosses half way between dark and light
//       on row y, to a hundredth of a pixel, and from that px a second, the
//       least and most a frame moved, and frames that did not move or jumped
//   node Scripts/camera-move-measure.mjs frames <video.mp4> <from s> <to s>
//       mean difference between each frame and the one before, 0 to 255: a
//       frame repeated inside a move reads near 0
//
// Frames are read 1920 by 1080 in grey with ffmpeg, 30 a second.

import { execFileSync } from "node:child_process";

const [mode, file, fromText, toText, patchText] = process.argv.slice(2);
if (!mode || !file || fromText === undefined || toText === undefined) {
  console.error("usage: camera-move-measure.mjs track|drift|stalls|frames <video> <from s> <to s> [x,y;x,y]");
  process.exit(2);
}
const from = Number(fromText);
const to = Number(toText);
const W = 1920;
const H = 1080;
const FPS = 30;
const raw = execFileSync("ffmpeg", ["-v", "error", "-ss", String(from), "-t", String(to - from), "-i", file,
  "-vf", `scale=${W}:${H},fps=${FPS},format=gray`, "-f", "rawvideo", "-"], { maxBuffer: 2 ** 31 });
const count = Math.floor(raw.length / (W * H));
const frame = (i) => raw.subarray(i * W * H, (i + 1) * W * H);
const patches = (patchText || "960,540").split(";").map((s) => s.split(",").map(Number));
const SIZE = 100;
const REACH = 12;

function sad(a, b, cx, cy, dx, dy) {
  let sum = 0;
  for (let y = cy - SIZE; y < cy + SIZE; y += 2) {
    const ra = y * W;
    const rb = (y + dy) * W + dx;
    for (let x = cx - SIZE; x < cx + SIZE; x += 2) sum += Math.abs(a[ra + x] - b[rb + x]);
  }
  return sum;
}

// How far the picture round (cx, cy) moved from a to b, to a tenth of a pixel.
function shift(a, b, cx, cy) {
  const grid = new Map();
  let best = [Infinity, 0, 0];
  for (let dy = -REACH; dy <= REACH; dy++) {
    for (let dx = -REACH; dx <= REACH; dx++) {
      const s = sad(a, b, cx, cy, dx, dy);
      grid.set(`${dx},${dy}`, s);
      if (s < best[0]) best = [s, dx, dy];
    }
  }
  const [low, bx, by] = best;
  const at = (x, y) => grid.get(`${x},${y}`) ?? low;
  const sub = (m, c, p) => {
    const d = m - 2 * c + p;
    return d > 0 ? (0.5 * (m - p)) / d : 0;
  };
  return [bx + sub(at(bx - 1, by), low, at(bx + 1, by)), by + sub(at(bx, by - 1), low, at(bx, by + 1))];
}

function tracks() {
  const rows = [];
  for (let i = 1; i < count; i++) {
    rows.push({ t: from + i / FPS, moves: patches.map(([x, y]) => shift(frame(i - 1), frame(i), x, y)) });
  }
  return rows;
}

const fixed = (n, d = 2) => n.toFixed(d);

// The hitch rule of Scripts/depth-transition-measure.mjs, on steps in px: a
// step more than twice the two beside it, or under a quarter of either.
function hitches(steps, floor) {
  let count = 0;
  for (let i = 1; i < steps.length - 1; i++) {
    const beside = (steps[i - 1] + steps[i + 1]) / 2;
    const either = Math.max(steps[i - 1], steps[i + 1]);
    if (steps[i] > floor && steps[i] > 2 * beside) count++;
    else if (either > floor && steps[i] < either / 4) count++;
  }
  return count;
}

if (mode === "track") {
  for (const row of tracks()) {
    console.log(fixed(row.t), row.moves.map((m) => m.map((v) => fixed(v).padStart(6)).join(",")).join("  |  "));
  }
} else if (mode === "drift") {
  const speeds = tracks().map((row) => Math.hypot(...row.moves[0]));
  const still = speeds.filter((s) => s < 0.05).length;
  const sorted = [...speeds].sort((a, b) => a - b);
  const median = sorted[Math.floor(sorted.length / 2)];
  const steps = speeds.filter((s) => s > Math.max(median * 3, 1)).length;
  const perSecond = (speeds.reduce((a, b) => a + b, 0) / speeds.length) * FPS;
  console.log(JSON.stringify({ frames: speeds.length, pxPerSecond: +fixed(perSecond), leastPerFrame: +fixed(sorted[0], 3),
    mostPerFrame: +fixed(sorted[sorted.length - 1], 3), framesNotMoving: still, framesStepping: steps }));
} else if (mode === "stalls") {
  const rows = tracks();
  patches.forEach((_, p) => {
    const speed = rows.map((row) => Math.hypot(...row.moves[p]));
    const stalls = [];
    const span = 15;
    for (let i = span; i < speed.length - span; i++) {
      const before = Math.max(...speed.slice(i - span, i));
      const after = Math.max(...speed.slice(i + 1, i + span + 1));
      const local = Math.min(...speed.slice(i - 3, i + 4));
      if (speed[i] <= local && speed[i] < 0.35 * before && speed[i] < 0.35 * after && before > 0.6 && after > 0.6) {
        stalls.push(fixed(rows[i].t));
      }
    }
    const moving = speed.slice(span, speed.length - span);
    const mean = moving.reduce((a, b) => a + b, 0) / Math.max(moving.length, 1);
    const least = Math.min(...moving);
    console.log(JSON.stringify({ patch: patches[p].join(","), stalls, leastOverMean: +fixed(least / mean, 3) }));
  });
} else if (mode === "edge") {
  // One row or several (300,500,700): several are averaged, so the noise a
  // video's compression puts on one row does not read as a step.
  const rows = (patchText || "540").split(",").map(Number);
  const places = [];
  for (let i = 0; i < count; i++) {
    const f = frame(i);
    let sum = 0;
    for (const row of rows) sum += edgeAt(f.subarray(row * W, (row + 1) * W));
    places.push(sum / rows.length);
  }
  function edgeAt(line) {
    const low = Math.min(...line.subarray(0, 300));
    const high = Math.max(...line);
    const middle = (low + high) / 2;
    let at = NaN;
    for (let x = 1; x < W; x++) {
      if (line[x - 1] < middle && line[x] >= middle) {
        // Where the edge is, by how much light there is round it: a box
        // edge at x leaves (end - x) of light in the window, whatever the
        // smoothing across its pixels.
        const start = x - 8;
        const end = x + 8;
        const dark = line.subarray(x - 20, x - 10).reduce((a, b) => a + b, 0) / 10;
        const bright = line.subarray(x + 10, x + 20).reduce((a, b) => a + b, 0) / 10;
        let light = 0;
        for (let k = start; k < end; k++) light += Math.min(Math.max((line[k] - dark) / (bright - dark), 0), 1);
        at = end - light;
        break;
      }
    }
    return at;
  }
  const moves = places.slice(1).map((p, i) => Math.abs(p - places[i]));
  const sorted = [...moves].sort((a, b) => a - b);
  const median = sorted[Math.floor(sorted.length / 2)];
  console.log(JSON.stringify({ frames: moves.length, from: +fixed(places[0]), to: +fixed(places[places.length - 1]),
    pxPerSecond: +fixed((moves.reduce((a, b) => a + b, 0) / moves.length) * FPS), medianPerFrame: +fixed(median, 3),
    leastPerFrame: +fixed(sorted[0], 3), mostPerFrame: +fixed(sorted[sorted.length - 1], 3),
    framesNotMoving: moves.filter((m) => m < 0.02).length, framesStepping: moves.filter((m) => m > Math.max(median * 3, 1)).length,
    hitches: hitches(moves, 0.1), ...(process.env.STEPS ? { steps: moves.map((m) => +fixed(m, 2)) } : {}) }));
} else if (mode === "frames") {
  for (let i = 1; i < count; i++) {
    const a = frame(i - 1);
    const b = frame(i);
    let sum = 0;
    for (let k = 0; k < a.length; k += 7) sum += Math.abs(a[k] - b[k]);
    console.log(fixed(from + i / FPS), fixed(sum / (a.length / 7), 3));
  }
} else {
  console.error(`no mode ${mode}`);
  process.exit(2);
}
