#!/usr/bin/env node
// The measured bar for a window turned in space as a lit pane of glass
// (task a-window-turned-in-space-reads-as-a-lit-glass-sl), read off a product
// shot made by Scripts/product-shot-reel.mjs (its .mp4 and the .json beside it).
//
//   node Scripts/glass-slab-bar.mjs <shot.mp4> [<shot.mp4> ...]
//
// For each shot, at four moments:
//   edge   the share of a 20 px band just outside the window's lower and near
//          edges (the side that swung toward the camera) that is lighter than
//          the window's face beside it by 30 levels AND unlike the set 45 to 60
//          px past the band's start by 20 in some channel: a lit thickness,
//          not the set or its soft shadow. The band starts where the face is
//          seen to end, found by looking along each edge's normal, since the
//          corners worked out here can sit a dozen pixels off the drawn ones.
//   sheen  on the face's dark pixels, how much lighter the band a third of the
//          way in from the light's corner is than the far third, in levels
// A flat card scores about nought on both.

import { execFileSync } from "node:child_process";
import { readFileSync } from "node:fs";

const W = 1920, H = 1080;
const eye = H / 2 / Math.tan(22.5 * Math.PI / 180);

function frameAt(video, seconds) {
  return execFileSync("ffmpeg", ["-v", "error", "-ss", String(seconds), "-i", video, "-frames:v", "1",
    "-f", "rawvideo", "-pix_fmt", "rgb24", "-"], { maxBuffer: W * H * 3 + 1024 });
}

function swingAt(win, seconds, length) {
  const t = Math.min(1, Math.max(0, seconds / length));
  const eased = t < 0.5 ? 2 * t * t : 1 - Math.pow(-2 * t + 2, 2) / 2;
  return win.swingFrom + (win.swingTo - win.swingFrom) * eased;
}

// A spot on the window's face, (s, t) from its top left, on screen.
function onFace(win, swing, s, t) {
  const { box } = win;
  const cx = box.x + box.width / 2, cy = box.y + box.height / 2;
  const a = win.tip * Math.PI / 180, b = swing * Math.PI / 180;
  let x = box.x + s * box.width - cx, y = box.y + t * box.height - cy, z = 0;
  const y1 = Math.cos(a) * y - Math.sin(a) * z, z1 = Math.sin(a) * y + Math.cos(a) * z;
  const x2 = Math.cos(b) * x + Math.sin(b) * z1, z2 = -Math.sin(b) * x + Math.cos(b) * z1;
  const f = eye / (eye - (z2 + win.depth));
  return { x: W / 2 + (x2 + cx - W / 2) * f, y: H / 2 + (y1 + cy - H / 2) * f };
}

const px = (frame, p) => {
  const x = Math.round(p.x), y = Math.round(p.y);
  if (x < 0 || y < 0 || x >= W || y >= H) return null;
  const i = (y * W + x) * 3;
  return [frame[i], frame[i + 1], frame[i + 2]];
};
const light = (c) => (c[0] + c[1] + c[2]) / 3;

function edgeShare(frame, win, swing) {
  // The lower edge, and the side that came toward the camera: the right one
  // when the swing is negative (right edge nearer), else the left.
  const near = swing < 0 ? 1 : 0;
  const edges = [
    (u) => [u, 1], // lower
    (u) => [near, u],
  ];
  let lit = 0, all = 0;
  const middle = onFace(win, swing, 0.5, 0.5);
  for (const edge of edges) {
    for (let u = 0.08; u <= 0.92; u += 0.01) {
      const [s, t] = edge(u);
      const p = onFace(win, swing, s, t);
      const [s2, t2] = edge(u + 0.01);
      const q = onFace(win, swing, s2, t2);
      let nx = -(q.y - p.y), ny = q.x - p.x;
      const len = Math.hypot(nx, ny) || 1;
      nx /= len; ny /= len;
      if ((p.x - middle.x) * nx + (p.y - middle.y) * ny < 0) { nx = -nx; ny = -ny; }
      const at = (d) => ({ x: p.x + nx * d, y: p.y + ny * d });
      // The face beside it, well inside the edge.
      const faceSamples = [40, 46, 52, 58].map((d) => px(frame, at(-d))).filter(Boolean);
      if (!faceSamples.length) continue;
      const face = faceSamples.map(light).reduce((a, b) => a + b, 0) / faceSamples.length;
      // Where the face really ends: the worked-out corner can be a dozen
      // pixels off the drawn one, so the edge is found by looking.
      let start = null;
      for (let d = -30; d <= 40; d++) {
        const c = px(frame, at(d));
        if (c && light(c) >= face + 30) { start = d; break; }
      }
      if (start === null) continue;
      const setSamples = [45, 50, 55, 60].map((d) => px(frame, at(start + d))).filter(Boolean);
      if (!setSamples.length) continue;
      const set = [0, 1, 2].map((i) => setSamples.reduce((a, c) => a + c[i], 0) / setSamples.length);
      for (let d = start; d < start + 20; d++) {
        const c = px(frame, at(d));
        if (!c) continue;
        all++;
        const unlikeSet = Math.max(...c.map((v, i) => Math.abs(v - set[i]))) >= 20;
        if (light(c) >= face + 30 && unlikeSet) lit++;
      }
    }
  }
  return all ? lit / all : 0;
}

function sheen(frame, win, swing) {
  // Light from the top left: across the face from its top left corner.
  const near = [], far = [];
  for (let s = 0.03; s <= 0.97; s += 0.01) {
    for (let t = 0.03; t <= 0.97; t += 0.01) {
      const c = px(frame, onFace(win, swing, s, t));
      if (!c || light(c) > 140) continue;
      const u = (s + t) / 2;
      if (u >= 0.25 && u <= 0.55) near.push(light(c));
      if (u >= 0.75) far.push(light(c));
    }
  }
  const mean = (a) => a.reduce((x, y) => x + y, 0) / Math.max(a.length, 1);
  return mean(near) - mean(far);
}

for (const video of process.argv.slice(2)) {
  const meta = JSON.parse(readFileSync(video.replace(/\.mp4$/, ".json"), "utf8"));
  if (!meta.window) { console.log(`${video}: made before the window was written down; remake it`); continue; }
  const rows = [];
  for (const seconds of [0.5, 1.5, 2.5, 3.5]) {
    const swing = swingAt(meta.window, seconds, meta.lengthSeconds);
    const frame = frameAt(video, seconds);
    rows.push({ seconds, edge: edgeShare(frame, meta.window, swing), sheen: sheen(frame, meta.window, swing) });
  }
  const mean = (k) => rows.reduce((a, r) => a + r[k], 0) / rows.length;
  console.log(`${meta.label}: edge ${(mean("edge") * 100).toFixed(1)}% of the band lit, sheen ${mean("sheen").toFixed(1)} levels`
    + `  (${rows.map((r) => `${r.seconds}s ${(r.edge * 100).toFixed(0)}%/${r.sheen.toFixed(0)}`).join(", ")})`);
}
