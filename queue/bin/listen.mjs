#!/usr/bin/env node
// Blind listening: the user is the ear that judges generated music.
//
//   node queue/bin/listen.mjs make <old folder> <new folder> --round "<name>" [--task <id>] [--append]
//       Pairs every WAV with the same name in both folders (one request, two
//       versions), shuffles which side each lands on, encodes them to AAC in
//       queue/listening/audio/ (ignored by git) and writes the pairs and the
//       answer key to queue/listening/pairs.json. The Listen page on the
//       dashboard plays them and never sees which side is which. --append
//       adds the round after the pairs already there (a round not yet heard
//       is kept) instead of replacing them.
//   node queue/bin/listen.mjs report [--scores <old.score.json> <new.score.json>]
//       Reads queue/listening/votes.jsonl: how many pairs preferred the new
//       version, mean commercial grade for each, and, with the score files,
//       whether the score's ranking of each pair agrees with the ear.
//
// Asked for on 2026-11-28 (generated-music-sounds-commercial-mixed-and-mast):
// "listening is the final judge, and the user is the ear".
import { execFileSync } from 'node:child_process';
import { existsSync, mkdirSync, readdirSync, readFileSync, writeFileSync } from 'node:fs';
import { dirname, join, resolve } from 'node:path';
import { fileURLToPath } from 'node:url';

const REPO = resolve(dirname(fileURLToPath(import.meta.url)), '..', '..');
const DIR = join(process.env.PHOTONZ_QUEUE_DIR || join(REPO, 'queue'), 'listening');
const PAIRS = join(DIR, 'pairs.json');
const VOTES = join(DIR, 'votes.jsonl');
const args = process.argv.slice(2);
const opt = (k) => { const i = args.indexOf('--' + k); return i > -1 ? args[i + 1] : undefined; };

// A fixed shuffle per round, so making the same round again lands the same sides.
function sideFor(seed) {
  let h = 2166136261;
  for (const c of seed) h = Math.imul(h ^ c.charCodeAt(0), 16777619);
  return (h >>> 0) % 2 === 0;
}

function make() {
  const [, oldDir, newDir] = args;
  const round = opt('round');
  if (!oldDir || !newDir || !round) {
    console.error('usage: listen.mjs make <old folder> <new folder> --round "<name>" [--task id]');
    process.exit(2);
  }
  mkdirSync(join(DIR, 'audio'), { recursive: true });
  const names = readdirSync(newDir).filter((n) => n.endsWith('.wav') && existsSync(join(oldDir, n))).sort();
  const slug = round.toLowerCase().replace(/[^a-z0-9]+/g, '-').replace(/^-|-$/g, '').slice(0, 40);
  const pairs = names.map((n, i) => {
    const id = `${slug}-${n.replace(/\.wav$/, '')}`;
    const enc = (src, tag) => {
      // Named by a hash-free counter, never by old or new, so the file name gives nothing away.
      const out = `${id}-${tag}.m4a`;
      execFileSync('ffmpeg', ['-v', 'error', '-y', '-i', src, '-c:a', 'aac', '-b:a', '256k', join(DIR, 'audio', out)]);
      return out;
    };
    const newOnA = sideFor(`${round}:${n}`);
    const a = enc(join(newOnA ? newDir : oldDir, n), 'a');
    const b = enc(join(newOnA ? oldDir : newDir, n), 'b');
    return { id, round, old: resolve(oldDir), new: resolve(newDir),
      label: `${args.includes('--append') ? round.replace(/^.*?,\s*/, '').replace(/^./, (c) => c.toUpperCase()) + ', request' : 'Request'} ${i + 1}: ${n.replace(/\.wav$/, '').replace(/-(\d)$/, ' $1')}`, file: n,
      a: { audio: a, version: newOnA ? 'new' : 'old' }, b: { audio: b, version: newOnA ? 'old' : 'new' } };
  });
  let all = pairs;
  let first = { round, old: resolve(oldDir), new: resolve(newDir) };
  if (args.includes('--append') && existsSync(PAIRS)) {
    const was = JSON.parse(readFileSync(PAIRS, 'utf8'));
    const kept = (was.pairs || []).filter((p) => (p.round || was.round) !== round)
      .map((p) => ({ round: was.round, old: was.old, new: was.new, ...p }));
    all = [...kept, ...pairs];
    first = { round: was.round, old: was.old, new: was.new };
  }
  writeFileSync(PAIRS, JSON.stringify({ ...first, task: opt('task') || null, made: new Date().toISOString(),
    pairs: all }, null, 1) + '\n');
  console.log(`${pairs.length} pairs written to ${PAIRS}; open the dashboard's Listen page (Project > Status & progress > Listen).`);
}

function report() {
  if (!existsSync(PAIRS)) { console.log('No pairs yet: listen.mjs make first.'); return; }
  const set = JSON.parse(readFileSync(PAIRS, 'utf8'));
  const votes = existsSync(VOTES) ? readFileSync(VOTES, 'utf8').split('\n').filter(Boolean).map((l) => JSON.parse(l)) : [];
  const last = new Map();
  for (const v of votes) last.set(v.pair, v); // the latest vote on a pair counts
  const scores = {};
  const si = args.indexOf('--scores');
  if (si > -1) {
    for (const [tag, f] of [['old', args[si + 1]], ['new', args[si + 2]]]) {
      for (const m of JSON.parse(readFileSync(f, 'utf8'))) scores[`${tag}:${m.file}`] = m.inside;
    }
  }
  const rounds = [...new Set(set.pairs.map((p) => p.round || set.round))];
  for (const round of rounds) tally(round, set.pairs.filter((p) => (p.round || set.round) === round), last, scores, si);
}

function tally(round, pairs, last, scores, si) {
  let heard = 0, preferNew = 0, preferOld = 0, same = 0, agree = 0, compared = 0;
  const grades = { old: [], new: [] };
  for (const p of pairs) {
    const v = last.get(p.id);
    if (!v) continue;
    heard++;
    const pick = v.prefer === 'same' ? 'same' : p[v.prefer].version;
    if (pick === 'new') preferNew++; else if (pick === 'old') preferOld++; else same++;
    if (v.gradeA) grades[p.a.version].push(v.gradeA);
    if (v.gradeB) grades[p.b.version].push(v.gradeB);
    const so = scores[`old:${p.file}`], sn = scores[`new:${p.file}`];
    if (so != null && sn != null && pick !== 'same' && so !== sn) {
      compared++;
      if ((sn > so) === (pick === 'new')) agree++;
    }
    const tagsOf = (ver) => (v[p.a.version === ver ? 'tagsA' : 'tagsB'] || []).join('+');
    console.log(`  ${p.label.padEnd(28)} prefers ${pick.padEnd(4)}  grade old ${v[p.a.version === 'old' ? 'gradeA' : 'gradeB'] ?? '-'}${tagsOf('old') ? ' ' + tagsOf('old') : ''} new ${v[p.a.version === 'new' ? 'gradeA' : 'gradeB'] ?? '-'}${tagsOf('new') ? ' ' + tagsOf('new') : ''}` +
      (so != null ? `  score old ${so} new ${sn}` : ''));
  }
  const mean = (a) => (a.length ? (a.reduce((x, y) => x + y, 0) / a.length).toFixed(2) : '-');
  console.log(`\n${round}: ${heard} of ${pairs.length} pairs heard. New preferred in ${preferNew}, old in ${preferOld}, same in ${same}.`);
  console.log(`Commercial grade (1 to 5): old ${mean(grades.old)}, new ${mean(grades.new)}.`);
  if (si > -1) console.log(`The score agrees with the ear on ${agree} of ${compared} pairs where both took a side.`);
}

if (args[0] === 'make') make();
else if (args[0] === 'report') report();
else { console.error('usage: listen.mjs make <old> <new> --round "<name>" | report [--scores old.json new.json]'); process.exit(2); }
