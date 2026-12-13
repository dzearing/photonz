#!/usr/bin/env node
// Floor 12 of queue/reel-lessons.md: words meant to be read are in focus.
//
//   node Scripts/reel-sharpness.mjs <frame.png> [--flat <flat.png>] [--json]
//   node Scripts/reel-sharpness.mjs --reel <reel.mp4> [--every 0.5] [--frames <dir>] [--json out.json]
//
// How sharp the letters of every line of words are, read as the width of
// their edges: along each row and each column of a line's box, every rise
// from dark to light (or back) that spans at least half the line's contrast
// is measured from 10 to 90 percent of its height, in pixels, and the line's
// edge width is the middle of those. Crisp type drawn flat measures about one
// pixel whatever its size (its edge is one antialiased pixel); type behind a
// lens's blur, a glow or a bloom measures wider by about 2.6 times the blur's
// sigma.
//
// With --flat (the same frame drawn with no lens, glow or bloom, the way
// watch_video draws its reference), each line is judged against its own flat
// edge: it fails at more than FLAT_MARGIN pixels wider at 1080 (scaled to the
// frame's height). Off a reel there is no flat frame, so a line is judged
// against crisp type's own edge off an export, CRISP_EDGE (an antialiased
// edge is about a pixel at any size, so it is not scaled), with the same
// margin.
//
// Where each line is comes from Vision (Scripts/reel-floors-words.swift) read
// on the flat frame where there is one, so a line too soft to read is still
// found where it stands, and on the frame itself otherwise.
//
// The user, 2026-12-13: "You can use focal effects to diminish and/or
// highlight things ... but you can never do that on critical things a user
// should be able to read!"
import { spawnSync } from 'child_process';
import fs from 'fs';
import os from 'os';
import path from 'path';

// Measured 2026-12-13 on the Lamplighter pass 8 final at 720p (task
// words-meant-to-be-read-are-always-in-focus-lens): sharp lines off the export
// read 1.6 to 2.1 px, words drawn on a glass pane's face 2.2 to 2.6 (a picture
// enlarged by the camera), the f/22 glide 3.0 to 3.7 (a 180 degree shutter's
// smear), the pane words behind the f/1.2 lens 7.8 to 9.5 and the link 5.6.
export const FLAT_MARGIN = 1.5; // pixels at 1080 wider than the same words flat
export const CRISP_EDGE = 2.0; // crisp type's edge off a high quality export

const here = path.dirname(new URL(import.meta.url).pathname);

/// Grey values of a picture, top row first, through ffmpeg.
export function grey(file) {
  const probe = spawnSync('ffprobe', ['-v', 'error', '-select_streams', 'v:0', '-show_entries', 'stream=width,height', '-of', 'csv=p=0', file], { encoding: 'utf8' });
  const [W, H] = probe.stdout.trim().split(',').map(Number);
  const r = spawnSync('ffmpeg', ['-v', 'error', '-i', file, '-frames:v', '1', '-f', 'rawvideo', '-pix_fmt', 'gray', '-'], { maxBuffer: 2 ** 28 });
  if (r.status !== 0) throw new Error(`ffmpeg could not read ${file}`);
  return { values: r.stdout, width: W, height: H };
}

/// The edge width of the letters in `box` ([x, y, w, h] in pixels), or null
/// where too few edges rise far enough to be read.
export function edgeWidth({ values, width, height }, box) {
  const x0 = Math.max(0, Math.floor(box[0])), y0 = Math.max(0, Math.floor(box[1]));
  const x1 = Math.min(width, Math.ceil(box[0] + box[2])), y1 = Math.min(height, Math.ceil(box[1] + box[3]));
  if (x1 - x0 < 4 || y1 - y0 < 4) return null;
  const all = [];
  for (let y = y0; y < y1; y++) for (let x = x0; x < x1; x++) all.push(values[y * width + x]);
  all.sort((a, b) => a - b);
  const lo = all[Math.floor(all.length * 0.05)], hi = all[Math.floor(all.length * 0.95)];
  const span = hi - lo;
  if (span < 24) return null;
  const widths = [];
  const run = (get, n) => {
    let i = 0;
    while (i < n - 1) {
      const d = get(i + 1) - get(i);
      if (Math.abs(d) <= 2) { i++; continue; }
      const sign = Math.sign(d);
      let j = i + 1;
      // A rise carries on through a flat step or a wobble of two levels.
      while (j < n - 1 && sign * (get(j + 1) - get(j)) >= -2) j++;
      // From the run's own lowest to its own highest point.
      let s = i, e = i;
      for (let k = i; k <= j; k++) {
        if (sign * get(k) < sign * get(s)) s = k;
        if (sign * get(k) > sign * get(e)) e = k;
      }
      const a = get(s), b = get(e);
      if (e > s && Math.abs(b - a) >= span * 0.5) {
        const cross = (level) => {
          for (let k = s; k < e; k++) {
            const p = get(k), q = get(k + 1);
            if ((p - level) * (q - level) <= 0 && p !== q) return k + (level - p) / (q - p);
          }
          return null;
        };
        const p10 = cross(a + 0.1 * (b - a)), p90 = cross(a + 0.9 * (b - a));
        if (p10 != null && p90 != null) widths.push(Math.abs(p90 - p10));
      }
      i = Math.max(j, i + 1);
    }
  };
  for (let y = y0; y < y1; y++) run((k) => values[y * width + x0 + k], x1 - x0);
  for (let x = x0; x < x1; x++) run((k) => values[(y0 + k) * width + x], y1 - y0);
  if (widths.length < 8) return null;
  widths.sort((a, b) => a - b);
  return { width: widths[Math.floor(widths.length / 2)], edges: widths.length, contrast: span };
}

/// The lines Vision reads in each picture: [{ text, confidence, box: [x, y, w, h] fractions }].
export function linesIn(pngs) {
  const out = [];
  for (let i = 0; i < pngs.length; i += 60) {
    const r = spawnSync('swift', [path.join(here, 'reel-floors-words.swift'), ...pngs.slice(i, i + 60)], { encoding: 'utf8', maxBuffer: 2 ** 28 });
    if (r.status !== 0) throw new Error('Vision read failed: ' + r.stderr);
    out.push(...JSON.parse(r.stdout));
  }
  return out;
}

const r2 = (v) => Math.round(v * 100) / 100;

/// Each line of a frame with its edge width, judged against its flat edge
/// (with a flat frame) or crisp type's (without).
export function judge(frame, lines, flat) {
  const at1080 = frame.height / 1080;
  const out = [];
  for (const l of lines) {
    if (l.confidence < 0.3 || l.text.trim().length < 3) continue;
    // A little room round the box Vision draws, so the outer edges count.
    const pad = Math.max(2, l.box[3] * frame.height * 0.2);
    const box = [l.box[0] * frame.width - pad, l.box[1] * frame.height - pad, l.box[2] * frame.width + 2 * pad, l.box[3] * frame.height + 2 * pad];
    const ref = flat ? edgeWidth(flat, box) : null;
    // Against a flat frame, letters blurred until no edge is left to measure
    // are the softest of all: read as an edge as wide as the line is tall.
    const seen = edgeWidth(frame, box) ?? (ref ? { width: l.box[3] * frame.height } : null);
    if (!seen) continue;
    const allowed = (ref ? ref.width : CRISP_EDGE) + FLAT_MARGIN * at1080;
    out.push({ text: l.text, box: box.map(Math.round), edge: r2(seen.width), flat: ref ? r2(ref.width) : null,
      allowed: r2(allowed), sharp: seen.width <= allowed });
  }
  return out;
}

/// Every line read every `every` seconds of a reel at its own size, judged
/// against crisp type: { readings, soft, findings: [{ at, text, edge, allowed }] }.
export function reelSharpness(reel, { every = 0.5, frames = null } = {}) {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'reel-sharp-'));
  try {
    spawnSync('ffmpeg', ['-v', 'error', '-i', reel, '-vf', `fps=1/${every}`, path.join(dir, 'f%05d.png')]);
    const pngs = fs.readdirSync(dir).filter((n) => n.endsWith('.png')).sort().map((n) => path.join(dir, n));
    const lines = linesIn(pngs);
    const findings = [];
    let readings = 0;
    pngs.forEach((png, k) => {
      const at = r2((k + 0.5) * every);
      let soft = false;
      for (const l of judge(grey(png), lines[k])) {
        readings++;
        if (!l.sharp) { findings.push({ at, ...l }); soft = true; }
      }
      if (frames && soft) { fs.mkdirSync(frames, { recursive: true }); fs.copyFileSync(png, path.join(frames, `soft-${at}s.png`)); }
    });
    return { reel, readings, soft: findings.length, findings };
  } finally { fs.rmSync(dir, { recursive: true, force: true }); }
}

if (import.meta.url === `file://${process.argv[1]}`) {
  const argv = process.argv.slice(2);
  const opt = (k) => { const i = argv.indexOf(k); return i >= 0 ? argv[i + 1] : undefined; };
  const reel = opt('--reel');
  if (reel) {
    const result = reelSharpness(reel, { every: Number(opt('--every') ?? 0.5), frames: opt('--frames') ?? null });
    if (opt('--json')) fs.writeFileSync(opt('--json'), JSON.stringify(result, null, 1));
    console.log(`12 words in focus: ${result.soft ? `${result.soft} soft readings of ${result.readings}` : `all ${result.readings} readings sharp`}`);
    for (const f of result.findings) console.log(`   ${f.at}s  "${f.text}"  edge ${f.edge} px, allowed ${f.allowed}`);
    process.exitCode = result.soft ? 1 : 0;
  } else {
    const file = argv.find((a, i) => !a.startsWith('--') && argv[i - 1] !== '--flat');
    if (!file) { console.error('usage: node Scripts/reel-sharpness.mjs <frame.png> [--flat <flat.png>] | --reel <reel.mp4>'); process.exit(2); }
    const flatFile = opt('--flat');
    const [lines] = linesIn([flatFile ?? file]);
    const result = judge(grey(file), lines, flatFile ? grey(flatFile) : null);
    if (argv.includes('--json')) console.log(JSON.stringify(result, null, 1));
    else for (const l of result) console.log(`${l.sharp ? 'sharp' : 'SOFT '}  edge ${l.edge}${l.flat != null ? ` (flat ${l.flat})` : ''} allowed ${l.allowed}  "${l.text}"`);
    process.exitCode = result.some((l) => !l.sharp) ? 1 : 0;
  }
}
