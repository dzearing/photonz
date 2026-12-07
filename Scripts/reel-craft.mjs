#!/usr/bin/env node
// The craft bar of the commercial-VFX reels task, read off an export:
//
//   node Scripts/reel-craft.mjs <name>=<reel.mp4> [...] [--json out.json]
//
// For each reel:
//   longest hold   the longest run of frames where nothing moves: at 10 frames
//                  a second, 64x36 grey, every step between frames under 0.35
//                  grey levels a pixel on average (a slow drift or push moves
//                  well over that; a held still or a frozen card does not).
//                  The bar: no hold over 1.5 s unless the treatment calls for it.
//                  A hold that runs to the last frame is the end card, which
//                  every treatment calls for: it is reported apart (end card)
//                  and not held to the bar.
//   loudness jump  the largest rise in momentary loudness (EBU R128, 400 ms
//                  window, read every 100 ms) inside any 0.5 s. The bar: no
//                  rise over 6 LU, so a hit lands without a jump in level.
//                  Rises out of near silence (under -45 LUFS) are not counted:
//                  the first note after a silent open is not a jump.
//   peak at        when the loudest momentary reading is, so the big moment
//                  can be checked against the reveal the treatment names.
// Exits 1 when any reel breaks either bar.
import { execFileSync, spawnSync } from 'child_process';
import fs from 'fs';

const argv = process.argv.slice(2);
const ji = argv.indexOf('--json');
const jsonOut = ji >= 0 ? argv.splice(ji, 2)[1] : null;
if (!argv.length) { console.error('usage: reel-craft.mjs <name>=<reel.mp4> [...] [--json out.json]'); process.exit(2); }

const W = 64, H = 36, FPS = 10, STILL = 0.35, HOLD_BAR = 1.5, JUMP_BAR = 6, FLOOR = -45;

function holds(mp4) {
  const buf = execFileSync('ffmpeg', ['-loglevel', 'error', '-i', mp4, '-vf', `fps=${FPS},scale=${W}:${H}:flags=area,format=gray`,
    '-f', 'rawvideo', '-'], { maxBuffer: 1 << 28 });
  const n = W * H, count = Math.floor(buf.length / n);
  const still = [];
  for (let k = 1; k < count; k++) {
    let d = 0;
    for (let i = 0; i < n; i++) d += Math.abs(buf[k * n + i] - buf[(k - 1) * n + i]);
    still.push(d / n < STILL);
  }
  // The end card: the still run that reaches the last frame.
  let endCard = 0;
  while (endCard < still.length && still[still.length - 1 - endCard]) endCard++;
  let run = 0, best = 0, bestEnd = 0;
  for (let k = 0; k < still.length - endCard; k++) {
    if (still[k]) { run++; if (run > best) { best = run; bestEnd = k + 1; } } else run = 0;
  }
  return { seconds: best / FPS, endsAt: bestEnd / FPS, endCard: endCard / FPS };
}

function loudness(mp4) {
  // ebur128 writes its per-frame log to stderr, and only at verbose level.
  const text = String(spawnSync('ffmpeg', ['-hide_banner', '-nostats', '-v', 'verbose', '-i', mp4, '-af', 'ebur128=framelog=verbose',
    '-f', 'null', '-'], { maxBuffer: 1 << 28 }).stderr || '');
  const rows = [];
  for (const m of text.matchAll(/t:\s*([\d.]+)\s+TARGET:.*?M:\s*(-?[\d.]+|-inf)/g)) {
    rows.push({ t: +m[1], m: m[2] === '-inf' ? -120 : +m[2] });
  }
  if (!rows.length) return null;
  let jump = 0, jumpAt = 0, peak = -120, peakAt = 0;
  for (let i = 0; i < rows.length; i++) {
    if (rows[i].m > peak) { peak = rows[i].m; peakAt = rows[i].t; }
    for (let j = i + 1; j < rows.length && rows[j].t - rows[i].t <= 0.5; j++) {
      if (rows[i].m < FLOOR) break;
      const rise = rows[j].m - rows[i].m;
      if (rise > jump) { jump = rise; jumpAt = rows[j].t; }
    }
  }
  const integrated = (text.match(/Integrated loudness:\s*\n\s*I:\s*(-?[\d.]+)/) || [])[1];
  return { jump: +jump.toFixed(1), jumpAt: +jumpAt.toFixed(1), peak: +peak.toFixed(1), peakAt: +peakAt.toFixed(1),
    integrated: integrated == null ? null : +integrated };
}

const out = [];
let broke = false;
for (const pair of argv) {
  const at = pair.indexOf('=');
  const name = at > 0 ? pair.slice(0, at) : pair, file = at > 0 ? pair.slice(at + 1) : pair;
  const len = Number(execFileSync('ffprobe', ['-v', 'error', '-show_entries', 'format=duration', '-of', 'csv=p=0', file]).toString());
  const h = holds(file), l = loudness(file);
  const holdOk = h.seconds <= HOLD_BAR, jumpOk = !l || l.jump <= JUMP_BAR;
  if (!holdOk || !jumpOk) broke = true;
  out.push({ name, file, seconds: +len.toFixed(1), longestHold: h.seconds, holdEndsAt: h.endsAt, endCardHold: h.endCard, holdOk, loudness: l, jumpOk });
  console.log(`${name.padEnd(20)} ${len.toFixed(1).padStart(5)} s  hold ${h.seconds.toFixed(1)} s${holdOk ? '' : ' OVER'} (to ${h.endsAt.toFixed(1)} s, end card ${h.endCard.toFixed(1)} s)  ` +
    (l ? `jump ${l.jump} LU${jumpOk ? '' : ' OVER'} at ${l.jumpAt} s  peak ${l.peak} LUFS at ${l.peakAt} s  I ${l.integrated}` : 'silent'));
}
if (jsonOut) fs.writeFileSync(jsonOut, JSON.stringify({ bars: { holdSeconds: HOLD_BAR, jumpLU: JUMP_BAR }, reels: out }, null, 2) + '\n');
process.exit(broke ? 1 : 0);
