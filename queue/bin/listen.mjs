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
//   node queue/bin/listen.mjs round <round.json> [--task <id>] [--append]
//       A round written out pair by pair: {"round", "says", "pairs": [{"id",
//       "label", "kind", "says"?, "sides": {"<version>": "<file.wav>", ...}}]}
//       with two sides each. `says` is the one line the page shows over the
//       round (what changed, so the user knows what to listen for, never which
//       side is which). `kind` is "compare" (old against new, the only kind
//       that counts as a preference), "anchor" (a real commercial cue against
//       a take: a grade of 4 or 5 reads as close to the real thing),
//       "apart" (two genres side by side: Same means they sound alike) or
//       "hear" (two things to hear, not a contest: the pair's `says` names
//       which is A and which is B, the sides are never shuffled and never
//       refused for being close, and nothing counts as a preference; stems
//       soloed, a take beside its stems added back, 2026-12-03).
//       Every pair is measured first (Scripts/music-score/score.sh prep
//       apart) and a pair whose sides are too close to hear is refused
//       unless it says "made": "two ways". The rounds already up are moved
//       to retired.json (their votes stay readable) unless --append.
//       A pair with "picture": "<video.mp4>" plays each side UNDER that
//       picture (the music judged under an ad, never on its own: the user,
//       2026-11-29): each side's WAV replaces the picture's sound, and the
//       video ends where the shorter of the two ends. "private": true keeps
//       a brand's picture marked as this Mac only.
//   node queue/bin/listen.mjs report [--scores <old.score.json> <new.score.json>]
//       Reads queue/listening/votes.jsonl: how many pairs preferred the new
//       version, mean commercial grade for each, and, with the score files,
//       whether the score's ranking of each pair agrees with the ear.
//
// Asked for on 2026-11-28 (generated-music-sounds-commercial-mixed-and-mast):
// "listening is the final judge, and the user is the ear".
import { execFileSync } from 'node:child_process';
import { existsSync, mkdirSync, readdirSync, readFileSync, writeFileSync } from 'node:fs';
import { basename, dirname, join, resolve } from 'node:path';
import { fileURLToPath } from 'node:url';

const REPO = resolve(dirname(fileURLToPath(import.meta.url)), '..', '..');
const DIR = join(process.env.PHOTONZ_QUEUE_DIR || join(REPO, 'queue'), 'listening');
const PAIRS = join(DIR, 'pairs.json');
const RETIRED = join(DIR, 'retired.json');
const VOTES = join(DIR, 'votes.jsonl');
const args = process.argv.slice(2);
const opt = (k) => { const i = args.indexOf('--' + k); return i > -1 ? args[i + 1] : undefined; };

// A fixed shuffle per round, so making the same round again lands the same sides.
function sideFor(seed) {
  let h = 2166136261;
  for (const c of seed) h = Math.imul(h ^ c.charCodeAt(0), 16777619);
  return (h >>> 0) % 2 === 0;
}

// A note is a hill-climb order, not a vote (the user, 2026-12-04: "The
// feedback should send another hillclimb on that to improve but new options
// shouldn't be presented until we have better evals that improve the quality
// in the noted areas"). So a round for a task is refused while any Listen note
// on that task has no answer: a measure of the noted problem, its value on the
// noted take (before) and on the new takes (after), and that it got better.
// The round JSON carries them as "answers": [{"note": "<the note's t>",
// "measure": "...", "before": n, "after": n, "better": true}]; answered notes
// go to answered.jsonl so they are asked once.
const NOTES = join(DIR, 'notes.jsonl');
const ANSWERED = join(DIR, 'answered.jsonl');
const lines = (f) => (existsSync(f) ? readFileSync(f, 'utf8').split('\n').filter(Boolean).map((l) => { try { return JSON.parse(l); } catch { return null; } }).filter(Boolean) : []);
export function openNotes(task, notes = lines(NOTES), answered = lines(ANSWERED)) {
  if (!task) return [];
  const done = new Set(answered.map((a) => a.note));
  return notes.filter((n) => n.where === 'listen' && n.task === task && !done.has(n.t));
}
export function checkAnswers(open, answers) {
  const by = new Map((Array.isArray(answers) ? answers : []).map((a) => [a && a.note, a]));
  const missing = [];
  for (const n of open) {
    const a = by.get(n.t);
    const ok = a && typeof a.measure === 'string' && a.measure.trim() && Number.isFinite(a.before) && Number.isFinite(a.after) && a.better === true;
    if (!ok) missing.push(n);
  }
  return missing;
}
function gate(task, answers) {
  const open = openNotes(task);
  const missing = checkAnswers(open, answers);
  if (missing.length) {
    console.error(`refused: ${missing.length} Listen note${missing.length === 1 ? '' : 's'} on ${task} not answered by a measure that improved.`);
    for (const n of missing) console.error(`  ${n.t}  ${n.title || n.ref}${n.side ? ` (take ${n.side})` : ''}: ${n.text}`);
    console.error('Build or extend a measure that catches each noted problem, climb on it, and put {"note": "<t>", "measure", "before", "after", "better": true} for each in the round\'s "answers". New takes go up only once the measure says they are better.');
    process.exit(3);
  }
  return () => {
    if (!open.length) return;
    const now = new Date().toISOString();
    writeFileSync(ANSWERED, (existsSync(ANSWERED) ? readFileSync(ANSWERED, 'utf8') : '') +
      open.map((n) => JSON.stringify({ t: now, note: n.t, task, answer: (answers || []).find((a) => a.note === n.t) })).join('\n') + '\n');
  };
}

function make() {
  const [, oldDir, newDir] = args;
  const round = opt('round');
  if (!oldDir || !newDir || !round) {
    console.error('usage: listen.mjs make <old folder> <new folder> --round "<name>" [--task id]');
    process.exit(2);
  }
  // `make` carries no answers: it is refused while notes on its task are open.
  const markAnswered = gate(opt('task'), []);
  mkdirSync(join(DIR, 'audio'), { recursive: true });
  const names = readdirSync(newDir).filter((n) => n.endsWith('.wav') && existsSync(join(oldDir, n))).sort();
  const slug = round.toLowerCase().replace(/[^a-z0-9]+/g, '-').replace(/^-|-$/g, '').slice(0, 40);
  const pairs = names.map((n, i) => {
    const id = `${slug}-${n.replace(/\.wav$/, '')}`;
    const enc = (src, tag) => {
      // Named by a hash-free counter, never by old or new, so the file name gives nothing away.
      const out = `${id}-${tag}.m4a`;
      execFileSync('ffmpeg', ['-v', 'error', '-y', '-i', src, '-c:a', 'aac_at', '-b:a', '256k', join(DIR, 'audio', out)]);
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
  markAnswered();
  console.log(`${pairs.length} pairs written to ${PAIRS}; open the dashboard's Listen page (Project > Status & progress > Listen).`);
}

function round() {
  const spec = JSON.parse(readFileSync(args[1], 'utf8'));
  if (!spec.round || !spec.says || !Array.isArray(spec.pairs)) {
    console.error('round.json needs "round", "says" (one line: what changed) and "pairs"');
    process.exit(2);
  }
  const markAnswered = gate(opt('task'), spec.answers);
  mkdirSync(join(DIR, 'audio'), { recursive: true });
  const slug = spec.round.toLowerCase().replace(/[^a-z0-9]+/g, '-').replace(/^-|-$/g, '').slice(0, 40);
  const files = spec.pairs.flatMap((p) => Object.values(p.sides));
  const measured = execFileSync(join(REPO, 'Scripts', 'music-score', 'score.sh'), ['prep', 'apart', ...files], { encoding: 'utf8' })
    .split('\n').filter((l) => l.startsWith('{')).map((l) => JSON.parse(l));
  const pairs = [];
  spec.pairs.forEach((p, i) => {
    const versions = Object.keys(p.sides);
    if (versions.length !== 2) throw new Error(`${p.id}: a pair has two sides`);
    const m = measured[i];
    if (m.subtle && p.made !== 'two ways' && p.kind !== 'hear') {
      console.log(`  refused ${p.id}: the sides never part by 3 dB (curves ${m.curveGap} dB, bands ${m.bandGap} dB), too close to hear`);
      return;
    }
    const id = `${slug}-${p.id}`;
    // A "hear" pair says which side is which, so its order is kept.
    const flip = p.kind === 'hear' ? false : sideFor(`${spec.round}:${p.id}`);
    const [va, vb] = flip ? [versions[1], versions[0]] : versions;
    const enc = (v, tag) => {
      if (p.picture) {
        const out = `${id}-${tag}.mp4`;
        execFileSync('ffmpeg', ['-v', 'error', '-y', '-i', p.picture, '-i', p.sides[v], '-map', '0:v:0', '-map', '1:a:0',
          '-c:v', 'copy', '-c:a', 'aac_at', '-b:a', '256k', '-shortest', '-movflags', '+faststart', join(DIR, 'audio', out)]);
        return { video: out, version: v, from: resolve(p.sides[v]), picture: resolve(p.picture) };
      }
      const out = `${id}-${tag}.m4a`;
      execFileSync('ffmpeg', ['-v', 'error', '-y', '-i', p.sides[v], '-c:a', 'aac_at', '-b:a', '256k', join(DIR, 'audio', out)]);
      return { audio: out, version: v, from: resolve(p.sides[v]) };
    };
    pairs.push({ id, round: spec.round, kind: p.kind || 'compare', label: p.label, says: p.says || null,
      ...(opt('task') ? { task: opt('task') } : {}),
      ...(p.private ? { private: true } : {}),
      apart: { curveGap: m.curveGap, bandGap: m.bandGap }, file: basename(p.sides[versions[0]]), a: enc(va, 'a'), b: enc(vb, 'b') });
    console.log(`  ${p.id.padEnd(18)} ${(p.kind || 'compare').padEnd(8)} apart by ${m.curveGap} dB (curves), ${m.bandGap} dB (bands)`);
  });
  let keep = [];
  let rounds = { [spec.round]: spec.says };
  if (existsSync(PAIRS)) {
    const was = JSON.parse(readFileSync(PAIRS, 'utf8'));
    const old = (was.pairs || []).filter((p) => (p.round || was.round) !== spec.round)
      .map((p) => ({ round: was.round, old: was.old, new: was.new, task: was.task || null, ...p }));
    // Each kept pair carries its own task: the file's one task is the new
    // round's, and the page sends a note on a pair to p.task || the file's
    // (until 2026-12-01 an appended round took every older round's notes).
    if (args.includes('--append')) { keep = old; rounds = { ...(was.rounds || {}), ...rounds }; }
    else if (old.length) {
      const retired = existsSync(RETIRED) ? JSON.parse(readFileSync(RETIRED, 'utf8')) : { pairs: [] };
      const ids = new Set(retired.pairs.map((p) => p.id));
      retired.pairs.push(...old.filter((p) => !ids.has(p.id)));
      writeFileSync(RETIRED, JSON.stringify(retired, null, 1) + '\n');
      console.log(`  retired ${old.length} pairs of the rounds before (${[...new Set(old.map((p) => p.round))].join('; ')}) to ${RETIRED}`);
    }
  }
  writeFileSync(PAIRS, JSON.stringify({ round: spec.round, rounds, task: opt('task') || null, made: new Date().toISOString(),
    pairs: [...keep, ...pairs] }, null, 1) + '\n');
  markAnswered();
  console.log(`${pairs.length} pairs up on the Listen page (Project > Status & progress > Listen).`);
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
  const all = [...(existsSync(RETIRED) && !args.includes('--current') ? JSON.parse(readFileSync(RETIRED, 'utf8')).pairs : []),
    ...set.pairs.map((p) => ({ round: set.round, ...p }))];
  const rounds = [...new Set(all.map((p) => p.round))];
  for (const round of rounds) tally(round, all.filter((p) => p.round === round), last, scores, si);
}

// The two sides of a round's compare pairs. Most rounds are old against new;
// later ones name their own sides (lowpad and today, before and after, now and
// trips), and on 2026-12-01 the report died on the first of those.
function sidesOf(pairs) {
  const seen = [];
  for (const p of pairs) {
    if ((p.kind || 'compare') !== 'compare') continue;
    for (const v of [p.a.version, p.b.version]) if (!seen.includes(v)) seen.push(v);
  }
  if (seen.includes('old') && seen.includes('new')) return ['old', 'new', ...seen.filter((v) => v !== 'old' && v !== 'new')];
  return seen.sort();
}

function tally(round, pairs, last, scores, si) {
  const sides = sidesOf(pairs);
  let heard = 0, same = 0, agree = 0, compared = 0;
  const prefer = Object.fromEntries(sides.map((s) => [s, 0]));
  const grades = Object.fromEntries(sides.map((s) => [s, []]));
  const others = [];
  for (const p of pairs) {
    const v = last.get(p.id);
    if (!v) continue;
    const pick = v.prefer === 'same' ? 'same' : p[v.prefer].version;
    const gradeOf = (ver) => v[p.a.version === ver ? 'gradeA' : 'gradeB'] ?? '-';
    const tagsOf = (ver) => (v[p.a.version === ver ? 'tagsA' : 'tagsB'] || []).join('+');
    const withTags = (ver) => `${gradeOf(ver)}${tagsOf(ver) ? ' ' + tagsOf(ver) : ''}`;
    if ((p.kind || 'compare') !== 'compare') {
      // An anchor or a genres-apart pair is never a preference win.
      const [x, y] = [p.a.version, p.b.version].sort();
      if (p.kind === 'hear') { others.push(`  heard ${p.label}${v.prefer === 'same' ? ': heard as the same' : `: ${p[v.prefer].version} preferred`}`); continue; }
      others.push(p.kind === 'anchor'
        ? `  anchor ${p.label}: the real cue graded ${withTags('real')}, the take ${withTags(x === 'real' ? y : x)}; ${pick === 'same' ? 'heard as the same' : pick + ' preferred'}`
        : `  apart ${p.label}: ${pick === 'same' ? 'heard as the SAME kind of music' : 'heard as different'} (${x} graded ${withTags(x)}, ${y} ${withTags(y)})`);
      continue;
    }
    heard++;
    if (pick === 'same') same++; else prefer[pick] = (prefer[pick] || 0) + 1;
    for (const [g, side] of [[v.gradeA, p.a.version], [v.gradeB, p.b.version]]) if (g) (grades[side] ||= []).push(g);
    const so = scores[`old:${p.file}`], sn = scores[`new:${p.file}`];
    if (so != null && sn != null && pick !== 'same' && so !== sn) {
      compared++;
      if ((sn > so) === (pick === 'new')) agree++;
    }
    console.log(`  ${p.label.padEnd(28)} prefers ${pick.padEnd(4)}  grade ${[p.a.version, p.b.version].sort((m, n) => sides.indexOf(m) - sides.indexOf(n)).map((s) => `${s} ${withTags(s)}`).join(' ')}` +
      (so != null ? `  score old ${so} new ${sn}` : ''));
  }
  const mean = (a) => (a.length ? (a.reduce((x, y) => x + y, 0) / a.length).toFixed(2) : '-');
  const compares = pairs.filter((p) => (p.kind || 'compare') === 'compare').length;
  const anchors = pairs.length - compares;
  const answered = pairs.filter((p) => (p.kind || 'compare') !== 'compare' && last.get(p.id)).length;
  const cap = (s) => s.charAt(0).toUpperCase() + s.slice(1);
  console.log(`\n${round}: ${heard} of ${compares} pairs heard${anchors ? `, ${answered} of ${anchors} beside real music` : ''}.` +
    (compares ? ` ${sides.map((s) => `${cap(s)} preferred in ${prefer[s] || 0}`).join(', ')}, same in ${same}.` : ''));
  if (heard && same * 2 > heard) console.log('Mostly Same: the change was not audible to the ear, so this round is no preference win.');
  for (const o of others) console.log(o);
  if (compares) console.log(`Commercial grade (1 to 5): ${sides.map((s) => `${s} ${mean(grades[s] || [])}`).join(', ')}.`);
  if (si > -1) console.log(`The score agrees with the ear on ${agree} of ${compared} pairs where both took a side.`);
}

// Run as a command, not when a drill imports the gate.
const main = process.argv[1] && resolve(process.argv[1]) === fileURLToPath(import.meta.url);
if (!main) { /* imported */ }
else if (args[0] === 'make') make();
else if (args[0] === 'round') round();
else if (args[0] === 'report') report();
else { console.error('usage: listen.mjs make <old> <new> --round "<name>" | report [--scores old.json new.json]'); process.exit(2); }
