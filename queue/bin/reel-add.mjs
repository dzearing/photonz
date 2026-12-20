#!/usr/bin/env node
// Put a reel where the user can watch it: queue/reels/, listed in reels.json,
// shown on the dashboard's Reels page and in ~/Movies/Photonz Reels.
//
//   node queue/bin/reel-add.mjs <video.mp4> --title "..." [--task <id>]
//        [--made-on "0.25.0 Dev"] [--kind sample|before|after|reference] [--notes "..."]
//        [--private] [--refs <source.json>]
//
// Every sizzle reel, transition reel, title reel or before/after an agent makes
// for the user goes through here (asked for on 2026-11-26: "i would love for
// the sizzle reels to be saved somewhere so i can see samples"). A copy over
// 1080p or 25 MB is re-encoded to 1080p H.264 so the folder stays watchable and
// small enough to commit; the original is left where it was.
//
// --private keeps the reel off git: it goes in queue/reels/private/ with its own
// list there, both ignored, and the Reels page shows it beside the rest. Spec ads
// for real brands (Microsoft, Google, Nike) go this way, since the repo is public
// and a made-up ad wearing a real brand must never be published as theirs.
//
// --refs names a source file (queue/reels/README.md has its
// shape): the films the reel was judged against and where every clip came
// from. The Reels page then shows the references beside the reel, a bar of
// where each second came from and how ours differs (reel-refs.mjs; asked for on
// 2026-12-01). Every reel lab ad carries one.
import { copyFileSync, existsSync, readFileSync, statSync, writeFileSync, mkdirSync, symlinkSync, lstatSync } from 'node:fs';
import { basename, dirname, join, resolve } from 'node:path';
import { execFileSync } from 'node:child_process';
import { fileURLToPath } from 'node:url';
import os from 'node:os';
import { buildRefs, attach } from './reel-refs.mjs';

const REPO = resolve(dirname(fileURLToPath(import.meta.url)), '..', '..');
const args = process.argv.slice(2);
const PRIVATE = args.includes('--private');
const ROOT_DIR = join(process.env.PHOTONZ_QUEUE_DIR || join(REPO, 'queue'), 'reels');
const DIR = PRIVATE ? join(ROOT_DIR, 'private') : ROOT_DIR;
const LIST = join(DIR, 'reels.json');

const FLAGS = new Set(['--private']);
const src = args.find((a, i) => !a.startsWith('--') && (i === 0 || !args[i - 1].startsWith('--') || FLAGS.has(args[i - 1])));
const opt = (k) => { const i = args.indexOf('--' + k); return i > -1 ? args[i + 1] : undefined; };
if (!src || !existsSync(src) || !opt('title')) {
  console.error('usage: reel-add.mjs <video.mp4> --title "..." [--task id] [--made-on ver] [--kind sample] [--notes ...]');
  process.exit(2);
}
mkdirSync(DIR, { recursive: true });
const day = new Date().toISOString().slice(0, 10);
const slug = opt('title').toLowerCase().replace(/[^a-z0-9]+/g, '-').replace(/^-|-$/g, '').slice(0, 60);
let name = `${day}-${slug}.mp4`;
for (let n = 2; existsSync(join(DIR, name)); n++) name = `${day}-${slug}-${n}.mp4`;
const out = join(DIR, name);

let height = 0;
try {
  height = Number(execFileSync('ffprobe', ['-v', 'error', '-select_streams', 'v:0', '-show_entries', 'stream=height',
    '-of', 'csv=p=0', src]).toString().trim()) || 0;
} catch {}
const big = statSync(src).size > 25 * 1024 * 1024 || height > 1080;
if (big) {
  // Only the picture is made smaller. The sound goes over as the film has it:
  // until 2026-12-20 it was encoded a second time by ffmpeg's own AAC at 160
  // kbps, which put noise over the music on its loud parts ("clipping and
  // staticy noise"). Sound that is not AAC is encoded once, by Apple's encoder.
  let codec = '';
  try {
    codec = execFileSync('ffprobe', ['-v', 'error', '-select_streams', 'a:0', '-show_entries', 'stream=codec_name',
      '-of', 'csv=p=0', src]).toString().trim();
  } catch {}
  const sound = codec === 'aac' ? ['-c:a', 'copy'] : ['-c:a', 'aac_at', '-b:a', '256k'];
  execFileSync('ffmpeg', ['-v', 'error', '-y', '-i', src, '-vf', 'scale=-2:min(ih\\,1080)', '-c:v', 'libx264',
    '-crf', '22', '-preset', 'medium', '-pix_fmt', 'yuv420p', ...sound, '-movflags', '+faststart', out]);
} else {
  copyFileSync(src, out);
}

let list = [];
try { list = JSON.parse(readFileSync(LIST, 'utf8')); } catch {}
const entry = {
  file: name, title: opt('title'), added: new Date().toISOString(),
  ...(opt('task') ? { task: opt('task') } : {}),
  ...(opt('made-on') ? { madeOn: opt('made-on') } : {}),
  kind: opt('kind') || 'sample',
  ...(PRIVATE ? { private: true } : {}),
  ...(opt('notes') ? { notes: opt('notes') } : {}),
};
list.unshift(entry);
writeFileSync(LIST, JSON.stringify(list, null, 2) + '\n');

if (opt('refs')) {
  const source = JSON.parse(readFileSync(opt('refs'), 'utf8'));
  const refs = buildRefs(source, out);
  attach(name, refs);
  const p = (k) => `${Math.round(refs.share[k] * 100)}%`;
  console.log(`references attached: ${p('reference')} from the films it is judged against, ${p('ours')} ours; originality bar ${refs.originality.pass ? 'passed' : 'FAILED'}`);
}

// The Finder way in: ~/Movies/Photonz Reels points at this folder.
if (!process.env.PHOTONZ_QUEUE_DIR) {
  const link = join(os.homedir(), 'Movies', 'Photonz Reels');
  try { lstatSync(link); } catch { try { symlinkSync(ROOT_DIR, link); } catch {} }
}
console.log(`queue/reels/${PRIVATE ? 'private/' : ''}${name}${big ? ' (re-encoded to 1080p)' : ''}`);
