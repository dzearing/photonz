#!/usr/bin/env node
// Put a still picture where the user can watch the work move: queue/pictures/,
// listed in pictures.json, shown on the dashboard's Pictures page.
//
//   node queue/bin/picture-add.mjs <image> --of "Empty room, lamp on" --version "Before"
//        --says "One plain sentence: what changed since the last one" [--task <id>]
//        [--kind before|step|now|reference] [--private] [--credit "who, licence, link"]
//
// Pictures with the same --of (and task) are versions of one subject, oldest
// first in the order they were added. Draw every version from the same view at
// the same size, so the page can slide one over the other.
//
// Asked for on 2026-12-24, eleven hours into a task about light: "rather than
// just videos, sometimes if we're generating stills I'd love to see that, with
// some explanation, or before/after, or version history when we're iterating...
// otherwise these long running tasks give me no indication of progress".
//
// The copy is a JPEG at most 1920 on its long side. --private keeps it off git
// (queue/pictures/private/, ignored): reference photographs always go this way.
import { existsSync, mkdirSync, readFileSync, renameSync, statSync, writeFileSync } from 'node:fs';
import { dirname, join, resolve } from 'node:path';
import { execFileSync } from 'node:child_process';
import { fileURLToPath } from 'node:url';

const REPO = resolve(dirname(fileURLToPath(import.meta.url)), '..', '..');
const KINDS = ['before', 'step', 'now', 'reference'];
const args = process.argv.slice(2);
const opt = {};
let src;
for (let i = 0; i < args.length; i++) {
  if (args[i] === '--private') opt.private = true;
  else if (args[i].startsWith('--')) opt[args[i].slice(2)] = args[++i];
  else src = args[i];
}
const die = (m) => { console.error(m); process.exit(2); };
if (!src || !opt.of || !opt.version || !opt.says)
  die('usage: picture-add.mjs <image> --of "subject" --version "Before" --says "what changed" [--task id] [--kind before|step|now|reference] [--private] [--credit "..."]');
if (!existsSync(src)) die(`no such picture: ${src}`);
const kind = opt.kind || 'step';
if (!KINDS.includes(kind)) die(`--kind is one of ${KINDS.join(', ')}`);
if (kind === 'reference' && !opt.private) die('a reference picture is somebody else\'s: add --private so it never reaches git');

const ROOT = join(process.env.PHOTONZ_QUEUE_DIR || join(REPO, 'queue'), 'pictures');
const DIR = opt.private ? join(ROOT, 'private') : ROOT;
const LIST = join(DIR, 'pictures.json');
mkdirSync(DIR, { recursive: true });
// A list that cannot be read stops here: writing over it would lose the history.
const list = existsSync(LIST) ? JSON.parse(readFileSync(LIST, 'utf8')) : [];

const slug = (s) => s.toLowerCase().replace(/[^a-z0-9]+/g, '-').replace(/^-|-$/g, '').slice(0, 50);
const base = `${new Date().toISOString().slice(0, 10)}-${slug(opt.of)}-${slug(opt.version)}`;
let file = `${base}.jpg`;
for (let n = 2; existsSync(join(DIR, file)); n++) file = `${base}-${n}.jpg`;
execFileSync('ffmpeg', ['-v', 'error', '-n', '-i', src, '-vf',
  "scale='if(gte(iw,ih),min(iw,1920),-2)':'if(gte(iw,ih),-2,min(ih,1920))':flags=area",
  '-frames:v', '1', '-update', '1', '-map_metadata', '-1', '-q:v', '2', join(DIR, file)]);

list.push({
  file, of: opt.of, version: opt.version, says: opt.says, kind,
  ...(opt.task ? { task: opt.task } : {}),
  ...(opt.credit ? { credit: opt.credit } : {}),
  made: statSync(src).mtime.toISOString(), added: new Date().toISOString(),
});
writeFileSync(LIST + '.tmp', JSON.stringify(list, null, 2) + '\n');
renameSync(LIST + '.tmp', LIST);
console.log(`queue/pictures/${opt.private ? 'private/' : ''}${file}`);
