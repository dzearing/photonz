#!/usr/bin/env node
// A sculpting run (`run.mjs`) as a sped-up film: every frame that changed, the
// 3D view alone, the stage said small at the foot, the finished head held.
//
//   node Scripts/sculpt-by-hand/film.mjs --run DIR --out FILM.mp4 [--seconds 40]
//
// The reference pictures stand behind the clay in many frames. Unless they are
// yours to publish, the film goes on the Reels page with --private.
import { execFileSync, spawnSync } from 'node:child_process';
import { createHash } from 'node:crypto';
import { mkdtempSync, readFileSync, readdirSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { dirname, join } from 'node:path';
import { fileURLToPath } from 'node:url';

const args = process.argv.slice(2);
const opt = (k, or) => { const i = args.indexOf('--' + k); return i > -1 ? args[i + 1] : or; };
const run = opt('run'), out = opt('out'), seconds = Number(opt('seconds', 40)), fps = 30, hold = 3;
if (!run || !out) { console.error('usage: film.mjs --run DIR --out FILM.mp4 [--seconds 40]'); process.exit(2); }

const look = JSON.parse(readFileSync(join(run, 'look.json')));
const dir = join(run, 'frames');
let last = '';
const kept = readdirSync(dir).filter((f) => f.endsWith('.png')).sort().filter((f) => {
  const now = createHash('md5').update(readFileSync(join(dir, f))).digest('hex');
  const isNew = now !== last;
  last = now;
  return isNew;
}).map((f) => ({ f, n: Number(f.match(/\d+/)[0]) }));
if (!kept.length) { console.error(`no frames in ${dir}`); process.exit(1); }

// Which stage a frame is of: the first one signed off after it.
const ends = look.stages.map((s) => ({ stage: s.stage, frame: s.frame }));
const stageOf = (n) => (ends.find((e) => n <= e.frame) || ends.at(-1) || { stage: '' }).stage;
const groups = [];
for (const k of kept) {
  const stage = stageOf(k.n);
  if (groups.at(-1)?.stage !== stage) groups.push({ stage, frames: [] });
  groups.at(-1).frames.push(k.f);
}
// Each stage has a share by how much was done in it, none so short it cannot be read.
const least = 3.5, spare = Math.max(0, seconds - hold - least * groups.length);
const work = mkdtempSync(join(tmpdir(), 'sculpt-film-'));
try {
  const parts = [];
  for (const [i, g] of groups.entries()) {
    const long = least + spare * g.frames.length / kept.length, count = Math.round(long * fps);
    const list = [];
    for (let k = 0; k < count; k++) list.push(g.frames[Math.min(g.frames.length - 1, Math.floor(k * g.frames.length / count))]);
    if (i === groups.length - 1) for (let k = 0; k < hold * fps; k++) list.push(g.frames.at(-1));
    const names = join(work, `${i}.txt`), part = join(work, `${i}.mp4`), words = join(work, `${i}.png`);
    writeFileSync(names, list.map((f) => `file '${join(dir, f)}'\nduration ${1 / fps}`).join('\n') + '\n');
    execFileSync('swift', [join(dirname(fileURLToPath(import.meta.url)), 'label.swift'), words, g.stage]);
    // The view alone: under the header, left of the panel, over the bar.
    const filter = `[0]crop=iw*0.816:ih*0.86:0:ih*0.07,scale=1920:1080:force_original_aspect_ratio=increase:flags=lanczos,crop=1920:1080,fps=${fps}[v];[v][1]overlay=0:0,format=yuv420p`;
    execFileSync('ffmpeg', ['-loglevel', 'error', '-y', '-f', 'concat', '-safe', '0', '-i', names, '-i', words, '-filter_complex', filter,
      '-c:v', 'libx264', '-crf', '19', '-preset', 'veryfast', part]);
    parts.push(`file '${part}'`);
  }
  const all = join(work, 'all.txt');
  writeFileSync(all, parts.join('\n') + '\n');
  const done = spawnSync('ffmpeg', ['-loglevel', 'error', '-y', '-f', 'concat', '-safe', '0', '-i', all, '-c', 'copy', '-movflags', '+faststart', out], { stdio: 'inherit' });
  if (done.status !== 0) process.exit(1);
  console.log(`${out}: ${kept.length} frames that changed, ${groups.map((g) => `${g.stage} ${g.frames.length}`).join(', ')}`);
} finally { rmSync(work, { recursive: true, force: true }); }
