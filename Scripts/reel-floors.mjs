#!/usr/bin/env node
// The craft floors of queue/reel-lessons.md, read off a reel's export, and how
// alike it is to the reels before it.
//
//   node Scripts/reel-floors.mjs <name>=<reel.mp4> [...] [--against <a.mp4> ...]
//        [--planned-light 12-14,40-41] [--json out.json] [--frames <dir>] [--no-words]
//
// The user, 2026-12-12: "as we adjust these mistakes, can we learn from them
// and adjust skills that would create these reels". Each floor the ledger
// names that a picture alone can show is measured here; the ones that need the
// document (words on a face, a piece on the floor, glass against its wall, a
// click on a control) are watch_video's to measure, since only the app knows
// where each face, floor and control is. Dust (6) is not read here: a disc
// finder on the pictures took terminal letters and faint specks for motes
// (2026-12-13), so it waits for the dust task's measure of a mote's disc.
// Every change tweening through a transition (11) is watch_video's too: it
// draws each piece of each transition on its own (TransitionContinuity), which
// a finished export cannot be taken apart to do, and lists weirdFrames.
//
// Floors read here (numbers are the ledger's):
//   4 light     the room's light holds: no fall of more than a fifth in mean
//               brightness inside 2 s of one shot, outside --planned-light
//               stretches. A change at a cut and a dip to near black are
//               named for a look, not counted. A fall can also be the camera
//               turning to something darker: --frames writes each finding's
//               before and after so a person or agent can tell.
//   10 yo-yo    the camera's zoom read between frames 0.5 s apart (the scale
//               that best lines them up); a run of in, out, in (or out, in,
//               out) inside 6 s is a yo-yo.
//   3 jump back a part of the picture that moves one way and then snaps the
//               other way inside 1.2 s, once the camera's own pan and zoom are
//               taken out: three or more parts at once is a piece jumping back.
//               A part whose best match is 14 grey levels or more off is new
//               content arriving, not a piece moving, and is left out.
//               Calibrated 2026-12-13 on the Lamplighter gather clips: the
//               panes that dropped back read 4 parts at 1.2 s, the fixed clip
//               reads none (10 lost the first, 18 read slides as jumps).
//   8 link      a web address on screen in the closing stretch (the last 5 s
//               or fifth): it is held 2 s or more at 4.5 to 1.
//   9 words     every line of display type (its line 4 percent of the frame
//               or more) is on screen for its reading time (0.4 s and 0.3 s a
//               word) and at 3 to 1 or more against what is behind it.
//   12 in focus every line of words, read every half second at the reel's own
//               size, has letters whose edges (10 to 90 percent rise) are no
//               more than 1.5 px at 1080 wider than crisp type's: a lens, glow,
//               bloom or smear softening words meant to be read fails here
//               (Scripts/reel-sharpness.mjs, which also judges a frame against
//               the same frame drawn flat). --no-words skips it too.
//   13 smooth   a frame every second (60 at most): no more than 0.05 percent
//               of its pixels are specks, points brighter than their 9 by 9
//               neighbourhood's median by 0.1 (linear) and than all eight
//               neighbours: static on a floor, a wall, glass or paint
//               (Scripts/reel-specks.mjs).
//   14 steady   no long move pulses: the change from frame to frame does not
//               fall under 0.6 and climb back five times in a row at even
//               intervals while the same parts of the picture move, the mark
//               of a move eased at every one of its keys
//               (Scripts/reel-steady.mjs). Things made to pulse on the beat
//               are named too: look at the frames.
//   15 still    a reading every second (60 at most) of three frames in a
//               row: no more than 0.007 percent of the pixels blink (on, off,
//               on, or the reverse, by 0.1 linear) on their own: glints,
//               specks and edge pixels of traced light that come and go from
//               frame to frame though nothing moved (Scripts/reel-sparkle.mjs).
// Sameness (creative direction, never pass or fail): the form (cuts a minute,
// longest shot, share moving), the backdrop (the colour of the frame's edge)
// and the palette (hue and brightness) of each reel, against every --against
// reel; a reel that shares all three with one before it is named.
import { spawnSync } from 'child_process';
import fs from 'fs';
import os from 'os';
import path from 'path';
import { reelSharpness } from './reel-sharpness.mjs';
import { reelSpecks, SPECK_BAR } from './reel-specks.mjs';
import { reelSparkle, SPARKLE_BAR } from './reel-sparkle.mjs';
import { reelSteady } from './reel-steady.mjs';

const argv = process.argv.slice(2);
const reels = [], against = [];
let jsonOut = null, planned = [], words = true, mode = 'reels', framesDir = null;
for (let i = 0; i < argv.length; i++) {
  const a = argv[i];
  if (a === '--json') jsonOut = argv[++i];
  else if (a === '--planned-light') planned = argv[++i].split(',').map(r => r.split('-').map(Number));
  else if (a === '--no-words') words = false;
  else if (a === '--frames') framesDir = argv[++i];
  else if (a === '--against') mode = 'against';
  else if (mode === 'against') against.push(a);
  else { const k = a.indexOf('='); reels.push(k > 0 && !fs.existsSync(a) ? { name: a.slice(0, k), file: a.slice(k + 1) } : { name: path.basename(a, '.mp4'), file: a }); }
}
if (!reels.length) { console.error('usage: node Scripts/reel-floors.mjs <name>=<reel.mp4> [...] [--against <a.mp4> ...]'); process.exit(2); }
const here = path.dirname(new URL(import.meta.url).pathname);

function duration(file) {
  const r = spawnSync('ffprobe', ['-v', 'error', '-show_entries', 'format=duration', '-of', 'csv=p=0', file], { encoding: 'utf8' });
  return parseFloat(r.stdout);
}
function frames(file, w, h, fps, fmt = 'gray') {
  const ch = fmt === 'gray' ? 1 : 3;
  const r = spawnSync('ffmpeg', ['-v', 'error', '-i', file, '-vf', `fps=${fps},scale=${w}:${h}:flags=area`, '-f', 'rawvideo', '-pix_fmt', fmt, '-'],
    { maxBuffer: 2 ** 31 });
  if (r.status !== 0) throw new Error(`ffmpeg failed on ${file}: ${r.stderr}`);
  const size = w * h * ch, out = [];
  for (let o = 0; o + size <= r.stdout.length; o += size) out.push(r.stdout.subarray(o, o + size));
  return out;
}
const mean = f => { let s = 0; for (let i = 0; i < f.length; i++) s += f[i]; return s / f.length; };
const change = (a, b) => { let s = 0; for (let i = 0; i < a.length; i++) s += Math.abs(a[i] - b[i]); return s / a.length; };
const inPlanned = t => planned.some(([a, b]) => t >= a && t <= b);
const r1 = x => Math.round(x * 10) / 10, r2 = x => Math.round(x * 100) / 100;

// ---- 4 light, cuts, form ---------------------------------------------------
function lightAndForm(g, fps, len) {
  const steps = g.slice(1).map((f, i) => change(g[i], f));
  const cuts = [];
  steps.forEach((s, i) => { if (s > 18 && (!cuts.length || (i + 1) / fps - cuts[cuts.length - 1] > 0.3)) cuts.push((i + 1) / fps); });
  // A designed transition (a slide, a push, a whip) changes the whole frame
  // over a few frames, each step under a cut's. A fall in light across one is
  // still counted (the one take's light change of 2026-12-12 came in a fast
  // move) but labelled, since it can be two framings rather than the light.
  const changes = [...cuts];
  steps.forEach((s, i) => { if (s > 7 && s <= 18) changes.push((i + 1) / fps); });
  changes.sort((a, b) => a - b);
  const lum = g.map(mean);
  const avg = (a, b) => { const s = lum.slice(Math.max(0, a), Math.max(Math.max(0, a) + 1, b)); return s.reduce((x, y) => x + y, 0) / s.length; };
  const findings = [], dips = [], atCuts = [];
  for (const c of cuts) {
    const k = Math.round(c * fps), before = avg(k - 6, k - 1), after = avg(k + 1, k + 6);
    const hi = Math.max(before, after), rel = (after - before) / Math.max(hi, 1);
    if (Math.min(before, after) < 6) { dips.push(r1(c)); continue; }
    // Two shots of one room can differ in brightness by what they frame (a
    // dark pane, a lit window), so a change at a cut is named for a look,
    // never counted: the user's light notes were all inside a shot.
    if (Math.abs(rel) > 0.2 && !inPlanned(c)) atCuts.push({ at: r1(c), from: r1(before), to: r1(after), change: `${Math.round(rel * 100)}%` });
  }
  const w = Math.round(fps / 2);
  for (let k = 0; k + 2 * fps <= lum.length; k += w) {
    const a = avg(k, k + w), b = avg(k + 2 * fps - w, k + 2 * fps), t = k / fps;
    if (cuts.some(c => c > t && c < t + 2)) continue;
    const acrossAMove = changes.some(c => c > t && c < t + 2);
    if (Math.min(a, b) < 6) continue;
    const rel = (b - a) / Math.max(a, 1);
    if (rel < -0.2 && !inPlanned(t + 1)) {
      const last = findings[findings.length - 1];
      if (last && last.kind.startsWith('falls') && t - last.until <= 0.5) { last.until = r1(t + 2); last.to = r1(b); }
      else findings.push({ at: r1(t), until: r1(t + 2), kind: acrossAMove ? 'falls across a fast move' : 'falls', from: r1(a), to: r1(b), change: `${Math.round(rel * 100)}%` });
    }
  }
  const shots = [0, ...cuts, len];
  const longest = Math.max(...shots.slice(1).map((c, i) => c - shots[i]));
  const moving = steps.filter((s, i) => s < 18 && s >= 2).length / Math.max(1, steps.filter(s => s < 18).length);
  return { cuts, changes, light: { findings, dips, atCuts }, form: { cutsPerMinute: r1(cuts.length / len * 60), longestShot: r1(longest), moving: r2(moving) } };
}

// ---- 10 yo-yo ----------------------------------------------------------------
function sample(f, w, h, x, y) {
  const x0 = Math.floor(x), y0 = Math.floor(y), fx = x - x0, fy = y - y0;
  if (x0 < 0 || y0 < 0 || x0 + 1 >= w || y0 + 1 >= h) return -1;
  const i = y0 * w + x0;
  return (f[i] * (1 - fx) + f[i + 1] * fx) * (1 - fy) + (f[i + w] * (1 - fx) + f[i + w + 1] * fx) * fy;
}
function fit(a, b, w, h, s, dx, dy) {
  const cx = w / 2, cy = h / 2, m = 8; let t = 0, n = 0;
  for (let y = m; y < h - m; y += 1) for (let x = m; x < w - m; x += 1) {
    const v = sample(b, w, h, cx + (x - cx) * s + dx, cy + (y - cy) * s + dy);
    if (v < 0) continue; t += Math.abs(a[y * w + x] - v); n++;
  }
  return n ? t / n : 1e9;
}
function zoomOf(a, b, w, h) {
  let best = [1e9, 0, 0];
  for (let dy = -3; dy <= 3; dy++) for (let dx = -3; dx <= 3; dx++) { const e = fit(a, b, w, h, 1, dx, dy); if (e < best[0]) best = [e, dx, dy]; }
  let top = [best[0], 1];
  for (let s = 0.94; s <= 1.0601; s += 0.004) for (let dy = best[2] - 1; dy <= best[2] + 1; dy++) for (let dx = best[1] - 1; dx <= best[1] + 1; dx++) {
    const e = fit(a, b, w, h, s, dx, dy); if (e < top[0]) top = [e, s];
  }
  return Math.log(top[1]);
}
function yoyo(g, w, h, fps, cuts) {
  const gap = Math.round(fps / 2), z = [];
  for (let k = 0; k + gap < g.length; k += 2) {
    const t = k / fps;
    if (cuts.some(c => c > t && c <= t + 0.5 + 1e-6)) { z.push({ t, z: null }); continue; }
    z.push({ t, z: zoomOf(g[k], g[k + gap], w, h) });
  }
  // Runs of one direction, each at least 0.4 s, read as in or out.
  const runs = [];
  for (const p of z) {
    const d = p.z == null ? 0 : p.z > 0.02 ? 1 : p.z < -0.02 ? -1 : 0;
    const last = runs[runs.length - 1];
    if (last && last.d === d) last.until = p.t + 0.2; else runs.push({ d, at: p.t, until: p.t + 0.2 });
  }
  const moves = runs.filter(r => r.d !== 0 && r.until - r.at >= 0.4);
  const merged = [];
  for (const m of moves) { const l = merged[merged.length - 1]; if (l && l.d === m.d) l.until = m.until; else merged.push({ ...m }); }
  const findings = [];
  for (let i = 0; i + 2 < merged.length; i++) {
    if (merged[i + 2].until - merged[i].at <= 6) {
      const last = findings[findings.length - 1];
      const f = { at: r1(merged[i].at), until: r1(merged[i + 2].until), pattern: merged.slice(i, i + 3).map(m => m.d > 0 ? 'in' : 'out').join(', ') };
      if (last && f.at <= last.until) { last.until = f.until; last.pattern += ', ' + (merged[i + 2].d > 0 ? 'in' : 'out'); } else findings.push(f);
    }
  }
  return { findings, moves: merged.map(m => ({ d: m.d > 0 ? 'in' : 'out', at: r1(m.at), until: r1(m.until) })) };
}

// ---- 3 jump back ---------------------------------------------------------------
function jumpBack(g, w, h, fps, cuts) {
  const bw = 12, bh = 9, gx = Math.floor(w / bw), gy = Math.floor(h / bh), gap = 2, R = 4, series = [];
  for (let k = 0; k + gap < g.length; k += gap) {
    const t = k / fps;
    if (cuts.some(c => c > t - 0.05 && c <= t + gap / fps + 0.05)) { series.push(null); continue; }
    const a = g[k], b = g[k + gap], v = [];
    for (let by = 1; by < gy - 1; by++) for (let bx = 1; bx < gx - 1; bx++) {
      let s = 0, s2 = 0;
      for (let y = 0; y < bh; y++) for (let x = 0; x < bw; x++) { const p = a[(by * bh + y) * w + bx * bw + x]; s += p; s2 += p * p; }
      const n = bw * bh, varc = s2 / n - (s / n) ** 2;
      if (varc < 60) { v.push(null); continue; }
      let best = [1e9, 0, 0];
      for (let dy = -R; dy <= R; dy++) for (let dx = -R; dx <= R; dx++) {
        let e = 0;
        for (let y = 0; y < bh; y++) for (let x = 0; x < bw; x++) {
          const X = bx * bw + x + dx, Y = by * bh + y + dy;
          e += Math.abs(a[(by * bh + y) * w + bx * bw + x] - b[Y * w + X]);
        }
        if (e < best[0]) best = [e, dx, dy];
      }
      // A part that found no good match is new content arriving (a slide, a
      // card coming in), not a piece moving: it says nothing about direction.
      v.push(best[0] / n < 14 ? [best[1], best[2]] : null);
    }
    // The camera's own move: a pan (the median shift) and a zoom (the scale
    // about the centre that best explains what is left), taken out of every
    // part so only things moving on their own remain.
    const xs = v.filter(Boolean).map(p => p[0]).sort((p, q) => p - q), ys = v.filter(Boolean).map(p => p[1]).sort((p, q) => p - q);
    const mx = xs.length ? xs[xs.length >> 1] : 0, my = ys.length ? ys[ys.length >> 1] : 0;
    const centre = b => { const bx = 1 + b % (gx - 2), by = 1 + Math.floor(b / (gx - 2)); return [(bx + 0.5) * bw - w / 2, (by + 0.5) * bh - h / 2]; };
    let num = 0, den = 0;
    v.forEach((p, b) => { if (!p) return; const [cx, cy] = centre(b); num += (p[0] - mx) * cx + (p[1] - my) * cy; den += cx * cx + cy * cy; });
    const zoom = den ? num / den : 0;
    series.push({ t, v: v.map((p, b) => { if (!p) return null; const [cx, cy] = centre(b); return [p[0] - mx - zoom * cx, p[1] - my - zoom * cy]; }) });
  }
  const events = [], span = Math.round(1.2 * fps / gap);
  for (let i = 0; i < series.length; i++) {
    if (!series[i]) continue;
    const reversing = [];
    series[i].v.forEach((p, b) => {
      if (!p || Math.hypot(p[0], p[1]) < 2) return;
      for (let j = i + 1; j <= i + span && j < series.length; j++) {
        if (!series[j]) break;
        const q = series[j].v[b];
        if (q && Math.hypot(q[0], q[1]) >= 2 && p[0] * q[0] + p[1] * q[1] < -0.7 * Math.hypot(...p) * Math.hypot(...q)) { reversing.push(b); break; }
      }
    });
    if (reversing.length >= 3) {
      const t = series[i].t, last = events[events.length - 1];
      if (last && t - last.until <= 0.5) { last.until = r1(t + 0.2); last.parts = Math.max(last.parts, reversing.length); }
      else events.push({ at: r1(t), until: r1(t + 0.2), parts: reversing.length });
    }
  }
  return { findings: events };
}

// ---- 8 link, 9 words -----------------------------------------------------------
function wordsAndLink(file, len) {
  const fps = 4, W = 960, H = 540, dir = fs.mkdtempSync(path.join(os.tmpdir(), 'reel-floors-'));
  try {
    spawnSync('ffmpeg', ['-v', 'error', '-i', file, '-vf', `fps=${fps},scale=${W}:${H}`, path.join(dir, 'f%05d.png')]);
    const pngs = fs.readdirSync(dir).filter(n => n.endsWith('.png')).sort().map(n => path.join(dir, n));
    const grey = frames(file, W, H, fps);
    const lines = [];
    for (let i = 0; i < pngs.length; i += 60) {
      const r = spawnSync('swift', [path.join(here, 'reel-floors-words.swift'), ...pngs.slice(i, i + 60)], { encoding: 'utf8', maxBuffer: 2 ** 28 });
      if (r.status !== 0) throw new Error('Vision read failed: ' + r.stderr);
      lines.push(...JSON.parse(r.stdout));
    }
    const lin = v => { const c = v / 255; return c <= 0.04045 ? c / 12.92 : ((c + 0.055) / 1.055) ** 2.4; };
    const contrastIn = (g, [x, y, w, h]) => {
      const vals = [];
      for (let yy = Math.floor(y * H); yy < Math.min(H, Math.ceil((y + h) * H)); yy++)
        for (let xx = Math.floor(x * W); xx < Math.min(W, Math.ceil((x + w) * W)); xx++) vals.push(g[yy * W + xx]);
      if (vals.length < 10) return 1;
      vals.sort((p, q) => p - q);
      const lo = lin(vals[Math.floor(vals.length * 0.08)]), hi = lin(vals[Math.floor(vals.length * 0.92)]);
      return (hi + 0.05) / (lo + 0.05);
    };
    // One line read at many moments comes back as many spellings (a word
    // half in, a letter misread), so a reading joins the run whose words it
    // shares most (letter pairs, 0.6 or more) and whose place it overlaps.
    const key = s => s.toLowerCase().replace(/[^a-z0-9.]+/g, ' ').trim();
    const pairs = s => { const out = new Set(); for (let i = 0; i + 1 < s.length; i++) out.add(s.slice(i, i + 2)); return out; };
    const alike = (a, b) => { let n = 0; for (const x of a) if (b.has(x)) n++; return (2 * n) / Math.max(1, a.size + b.size); };
    const overlaps = (a, b) => !(a[0] + a[2] < b[0] - 0.05 || b[0] + b[2] < a[0] - 0.05 || a[1] + a[3] < b[1] - 0.05 || b[1] + b[3] < a[1] - 0.05);
    const runs = [];
    lines.forEach((ls, k) => {
      const t = k / fps, g = grey[k];
      for (const l of ls) {
        const text = key(l.text);
        if (text.length < 3 || l.confidence < 0.5) continue;
        const bigrams = pairs(text);
        let run = null, best = 0.6;
        for (const r of runs) {
          if (t - r.spans[r.spans.length - 1][1] > 1.5) continue;
          const score = alike(bigrams, r.bigrams);
          if (score >= best && overlaps(l.box, r.box)) { best = score; run = r; }
        }
        if (!run) runs.push(run = { text: l.text, bigrams, box: l.box, spans: [], contrast: [], height: 0 });
        if (l.text.length > run.text.length) { run.text = l.text; run.bigrams = bigrams; }
        run.box = l.box;
        run.height = Math.max(run.height, l.box[3]);
        const last = run.spans[run.spans.length - 1];
        if (last && t - last[1] <= 0.5 + 1e-6) last[1] = t; else run.spans.push([t, t]);
        if (g) run.contrast.push(contrastIn(g, l.box));
      }
    });
    // A line that comes in word by word is read first as its opening words:
    // a run whose letter pairs sit (seven in ten) inside a longer run at the
    // same place, within a second of it, is that run's entrance.
    const contained = (a, b) => { let n = 0; for (const x of a) if (b.has(x)) n++; return n / Math.max(1, a.size); };
    const near = (a, b) => a.spans.some(([x0, x1]) => b.spans.some(([y0, y1]) => x0 <= y1 + 1 && y0 <= x1 + 1));
    for (const a of [...runs].sort((p, q) => p.bigrams.size - q.bigrams.size)) {
      const into = runs.find(b => b !== a && !b.gone && b.bigrams.size > a.bigrams.size && contained(a.bigrams, b.bigrams) >= 0.7 && overlaps(a.box, b.box) && near(a, b));
      if (into) { a.gone = true; into.spans.push(...a.spans); into.contrast.push(...a.contrast); into.height = Math.max(into.height, a.height); }
    }
    for (let i = runs.length - 1; i >= 0; i--) if (runs[i].gone) runs.splice(i, 1);
    for (const r of runs) {
      r.spans.sort((p, q) => p[0] - q[0]);
      const merged = [];
      for (const sp of r.spans) { const l = merged[merged.length - 1]; if (l && sp[0] - l[1] <= 0.5 + 1e-6) l[1] = Math.max(l[1], sp[1]); else merged.push([...sp]); }
      r.spans = merged;
      r.display = r.height >= 0.04;
    }
    // Its contrast as held, not as it fades in: the upper quarter of its readings.
    const median = a => { const s = [...a].sort((p, q) => p - q); return s.length ? s[Math.floor(s.length * 0.75)] : 0; };
    const findings = [], link = [];
    const url = /\b([a-z0-9-]+\.)+(com|app|dev|io|org|net|ai|co|sh|me|so|xyz|studio|design)\b|https?:\/\//i;
    for (const run of runs) {
      const held = Math.max(...run.spans.map(([a, b]) => b - a + 1 / fps));
      const c = median(run.contrast);
      if (url.test(run.text) && run.spans[run.spans.length - 1][1] >= len - Math.max(5, len * 0.2)) link.push({ text: run.text, heldSeconds: r2(held), at: r1(run.spans[run.spans.length - 1][0]), contrast: r1(c), ok: held >= 2 && c >= 4.5 });
      if (!run.display) continue;
      const need = 0.4 + 0.3 * run.text.trim().split(/\s+/).length;
      // Read 4 times a second, a line's first and last moments are each
      // uncertain by a reading: half a second of grace.
      if (held + 0.5 < need) findings.push({ text: run.text, at: r1(run.spans[0][0]), heldSeconds: r2(held), needs: r2(need), kind: 'too short' });
      if (c < 3) findings.push({ text: run.text, at: r1(run.spans[0][0]), contrast: r1(c), kind: 'too faint' });
    }
    return { words: { findings, lines: runs.filter(r => r.display).length }, link };
  } finally { fs.rmSync(dir, { recursive: true, force: true }); }
}

// ---- sameness -----------------------------------------------------------------
function signature(file) {
  const W = 64, H = 36, f = frames(file, W, H, 2, 'rgb24');
  const hue = new Float64Array(12), edge = new Float64Array(12);
  let luma = 0, edgeLuma = 0, n = 0, ne = 0;
  for (const p of f) for (let y = 0; y < H; y++) for (let x = 0; x < W; x++) {
    const i = (y * W + x) * 3, r = p[i] / 255, g = p[i + 1] / 255, b = p[i + 2] / 255;
    const mx = Math.max(r, g, b), mn = Math.min(r, g, b), d = mx - mn, l = 0.299 * r + 0.587 * g + 0.114 * b;
    let h = 0;
    if (d > 0) h = mx === r ? ((g - b) / d + 6) % 6 : mx === g ? (b - r) / d + 2 : (r - g) / d + 4;
    const weight = d, bin = Math.floor(h * 2) % 12;
    const isEdge = x < 5 || x >= W - 5 || y < 3 || y >= H - 3;
    hue[bin] += weight; luma += l; n++;
    if (isEdge) { edge[bin] += weight; edgeLuma += l; ne++; }
  }
  const norm = (a, k) => { const s = a.reduce((x, y) => x + y, 0); return { hist: [...a].map(v => s ? v / s : 0), sat: s / k }; };
  return { palette: { ...norm(hue, n), luma: luma / n }, backdrop: { ...norm(edge, ne), luma: edgeLuma / ne } };
}
const hueDistance = (a, b) => a.hist.reduce((s, v, i) => s + Math.abs(v - b.hist[i]), 0) / 2;
const lookDistance = (a, b) => 0.5 * hueDistance(a, b) + Math.abs(a.luma - b.luma) * 1.5 + Math.abs(a.sat - b.sat) * 1.5;
const formOf = f => f.cutsPerMinute <= 3 && f.moving >= 0.5 ? 'one take' : f.cutsPerMinute >= 20 ? 'fast cuts' : 'beats';

// ---- run ----------------------------------------------------------------------
const report = [];
const prior = against.map(file => {
  const len = duration(file), g = frames(file, 96, 54, 10);
  return { file, form: lightAndForm(g, 10, len).form, sig: signature(file) };
});
for (const { name, file } of reels) {
  const len = duration(file), fps = 10, g = frames(file, 96, 54, fps);
  const base = lightAndForm(g, fps, len);
  const r = { name, file, seconds: r1(len), form: { ...base.form, kind: formOf(base.form) }, light: base.light,
    yoyo: yoyo(g, 96, 54, fps, base.cuts), jumpBack: jumpBack(g, 96, 54, fps, base.cuts) };
  if (words) Object.assign(r, wordsAndLink(file, len));
  if (words) r.focus = reelSharpness(file);
  r.smooth = reelSpecks(file, 1);
  r.still = reelSparkle(file, 1);
  r.steady = reelSteady(file);
  const sig = signature(file);
  r.sameness = prior.map(p => {
    const palette = lookDistance(sig.palette, p.sig.palette), backdrop = lookDistance(sig.backdrop, p.sig.backdrop);
    const sameForm = formOf(p.form) === r.form.kind;
    return { against: path.basename(p.file), form: formOf(p.form), sameForm, palette: r2(palette), backdrop: r2(backdrop),
      samePalette: palette < 0.2, sameBackdrop: backdrop < 0.2 };
  });
  r.sameAs = r.sameness.filter(s => s.sameForm && s.samePalette && s.sameBackdrop).map(s => s.against);
  report.push(r);
}

for (const r of report) {
  console.log(`\n${r.name}  ${r.seconds} s  form: ${r.form.kind} (${r.form.cutsPerMinute} cuts a minute, longest shot ${r.form.longestShot} s, moving ${r.form.moving})`);
  const line = (label, list, f) => console.log(`  ${label.padEnd(12)}${list.length ? list.map(f).join('; ') : 'ok'}`);
  line('4 light', r.light.findings, x => `${x.kind} at ${x.at} s ${x.from} -> ${x.to} (${x.change})`);
  if (r.light.dips.length) console.log(`  ${''.padEnd(12)}dips to dark at ${r.light.dips.join(', ')} s (named, not counted)`);
  if (r.light.atCuts.length) console.log(`  ${''.padEnd(12)}brightness changes at cuts (a look, not counted): ${r.light.atCuts.map(x => `${x.at} s ${x.change}`).join(', ')}`);
  line('10 yo-yo', r.yoyo.findings, x => `${x.pattern} from ${x.at} to ${x.until} s`);
  line('3 jump back', r.jumpBack.findings, x => `${x.parts} parts at ${x.at} s`);
  if (r.link) console.log(`  ${'8 link'.padEnd(12)}${r.link.length ? r.link.map(l => `"${l.text}" ${l.heldSeconds} s at ${l.contrast}:1 ${l.ok ? 'ok' : 'FAILS'}`).join('; ') : 'no address in the closing stretch: the film never says where to go next'}`);
  if (r.focus) line('12 in focus', r.focus.findings.slice(0, 6), x => `"${x.text}" ${x.edge} px (crisp ${x.allowed} at most) at ${x.at} s`);
  if (r.focus?.soft > 6) console.log(`  ${''.padEnd(12)}...and ${r.focus.soft - 6} more of ${r.focus.readings} readings`);
  line('13 smooth', r.smooth.findings.slice(0, 6), x => `${(x.share * 100).toFixed(3)}% specks at ${x.at} s (bar ${SPECK_BAR * 100}%)`);
  line('15 still', r.still.findings.slice(0, 6), x => `${(x.share * 100).toFixed(3)}% blinking pixels at ${x.at} s (bar ${(SPARKLE_BAR * 100).toFixed(3)}%)`);
  line('14 steady', r.steady.findings, x => `pulses from ${x.at} to ${x.until} s: ${x.dips} dips, one every ${x.every} s, the motion falling to ${x.fallsTo}`);
  if (r.words) line('9 words', r.words.findings, x => x.kind === 'too short' ? `"${x.text}" ${x.heldSeconds} s of ${x.needs} at ${x.at} s` : `"${x.text}" ${x.contrast}:1 at ${x.at} s`);
  if (r.sameness.length) console.log(`  ${'sameness'.padEnd(12)}${r.sameAs.length ? 'same form, backdrop and palette as ' + r.sameAs.join(', ') : 'unlike every reel compared'} (${r.sameness.length} compared)`);
}
// Each finding as a strip of the frames it is about, 480 wide each, so a
// person or an agent can see whether it is the defect or the design.
function strip(file, times, out) {
  const ins = times.flatMap(t => ['-ss', String(Math.max(0, t)), '-i', file]);
  const scale = times.map((_, i) => `[${i}:v]scale=480:-2,trim=end_frame=1[v${i}]`).join(';');
  const join = times.length > 1 ? `;${times.map((_, i) => `[v${i}]`).join('')}hstack=inputs=${times.length}` : '';
  spawnSync('ffmpeg', ['-v', 'error', '-y', ...ins, '-filter_complex', scale.replace(/\[v0\]$/, times.length > 1 ? '[v0]' : '') + join, '-frames:v', '1', out]);
}
if (framesDir) {
  fs.mkdirSync(framesDir, { recursive: true });
  for (const r of report) {
    const base = path.join(framesDir, r.name);
    r.light.findings.forEach((x, i) => strip(r.file, [x.at, x.until], `${base}-light-${i + 1}.png`));
    r.yoyo.findings.forEach((x, i) => strip(r.file, [x.at, (x.at + x.until) / 2, x.until], `${base}-yoyo-${i + 1}.png`));
    r.jumpBack.findings.forEach((x, i) => strip(r.file, [x.at - 0.4, x.at, x.at + 0.6], `${base}-jump-${i + 1}.png`));
    (r.words?.findings || []).forEach((x, i) => strip(r.file, [x.at], `${base}-words-${i + 1}.png`));
    (r.link || []).filter(l => !l.ok).forEach((x, i) => strip(r.file, [x.at], `${base}-link-${i + 1}.png`));
    [...new Set((r.focus?.findings || []).map(x => x.at))].forEach((at, i) => strip(r.file, [at], `${base}-focus-${i + 1}.png`));
    r.smooth.findings.slice(0, 6).forEach((x, i) => strip(r.file, [x.at], `${base}-specks-${i + 1}.png`));
    r.steady.findings.forEach((x, i) => strip(r.file, [x.at, x.at + x.every / 2, x.at + x.every], `${base}-pulse-${i + 1}.png`));
    r.still.findings.slice(0, 6).forEach((x, i) => strip(r.file, [x.at, x.at + 1 / 30, x.at + 2 / 30], `${base}-blink-${i + 1}.png`));
  }
}
if (jsonOut) fs.writeFileSync(jsonOut, JSON.stringify(report, null, 1));
