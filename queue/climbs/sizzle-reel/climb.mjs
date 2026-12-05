#!/usr/bin/env node
// The climber's plumbing for queue/climbs/sizzle-reel: fills the locked
// prompts for subagents WITHOUT printing them (the climber never reads the
// graders), saves and restores the skill section, and scores a round.
//
//   node climb.mjs section save <file>      copy the sizzle section out
//   node climb.mjs section put <file>       put a saved section back
//   node climb.mjs section words            word count of the section now
//   node climb.mjs prep <round> [--holdout] builder prompts for every case
//   node climb.mjs person <round> <case>    person prompt from questions.json
//   node climb.mjs judges <round>           plan judge + set judge prompts
//   node climb.mjs score <round>            the round's score, per README.md
//   node climb.mjs film <round> <case> <planRound> [--holdout]
//                                           film builder prompt from a plan round's plan
//   node climb.mjs viewer <round> <case>    viewer prompt for the built reel.mp4
//   node climb.mjs message <round> <case>   message judge prompt from viewer.md's notes
//   node climb.mjs film-score <round>       the film round's message scores
//
// Rounds live in ~/.photonz-climb/sizzle-reel/runs/<round>/<case>/.
import fs from 'node:fs';
import path from 'node:path';
import os from 'node:os';

const here = path.dirname(new URL(import.meta.url).pathname);
const repo = path.resolve(here, '../../..');
const skill = path.join(repo, 'plugin/skills/photonz/SKILL.md');
const home = path.join(os.homedir(), '.photonz-climb/sizzle-reel');
const runs = path.join(home, 'runs');
const START = '### A sizzle reel: the brief, the storyboard, the build, the review';
const START_RE = /^### A sizzle reel[^\n]*$/m;
const END = '\n### Making a reel';

function sectionBounds(text) {
  const m = START_RE.exec(text);
  if (!m) throw new Error('sizzle section start not found');
  const e = text.indexOf(END, m.index);
  if (e < 0) throw new Error('sizzle section end not found');
  return [m.index, e + 1];
}
const words = (s) => s.split(/\s+/).filter(Boolean).length;
const fill = (tpl, vals) => tpl.replace(/\{\{(\w+)\}\}/g, (_, k) => {
  if (!(k in vals)) throw new Error(`no value for {{${k}}}`);
  return vals[k];
});
const readJSON = (p) => JSON.parse(fs.readFileSync(p, 'utf8'));
const caseDir = (holdout) => holdout ? path.join(home, 'holdout') : path.join(here, 'cases/train');
function roundMeta(round) {
  const d = path.join(runs, round);
  const metaPath = path.join(d, 'round.json');
  return { d, metaPath, meta: fs.existsSync(metaPath) ? readJSON(metaPath) : null };
}

const [cmd, ...args] = process.argv.slice(2);

if (cmd === 'section') {
  const text = fs.readFileSync(skill, 'utf8');
  const [a, b] = sectionBounds(text);
  if (args[0] === 'save') { fs.writeFileSync(args[1], text.slice(a, b)); console.log(`saved ${words(text.slice(a, b))} words`); }
  else if (args[0] === 'put') {
    const sec = fs.readFileSync(args[1], 'utf8');
    if (!START_RE.test(sec.split('\n')[0])) throw new Error('saved section does not start with the heading');
    fs.writeFileSync(skill, text.slice(0, a) + sec + text.slice(b));
    console.log(`put ${words(sec)} words`);
  } else console.log(words(text.slice(a, b)));
} else if (cmd === 'prep') {
  const round = args[0];
  const holdout = args.includes('--holdout');
  const { d, metaPath } = roundMeta(round);
  fs.mkdirSync(d, { recursive: true });
  const tpl = fs.readFileSync(path.join(here, 'builder-plan.md'), 'utf8');
  const cases = [];
  for (const f of fs.readdirSync(caseDir(holdout)).filter((f) => f.endsWith('.json')).sort()) {
    const c = readJSON(path.join(caseDir(holdout), f));
    const cd = path.join(d, c.id);
    fs.mkdirSync(cd, { recursive: true });
    fs.writeFileSync(path.join(cd, 'builder.md'), fill(tpl, { ask: c.ask, materials: c.materials, out: path.join(cd, 'plan.json') }));
    cases.push({ id: c.id, file: path.join(caseDir(holdout), f) });
  }
  const text = fs.readFileSync(skill, 'utf8');
  const [a, b] = sectionBounds(text);
  fs.writeFileSync(path.join(d, 'section.md'), text.slice(a, b));
  fs.writeFileSync(metaPath, JSON.stringify({ round, holdout, cases, words: words(text.slice(a, b)) }, null, 2));
  console.log(cases.map((c) => c.id).join(' '));
} else if (cmd === 'person') {
  const [round, id] = args;
  const { d, meta } = roundMeta(round);
  const c = readJSON(meta.cases.find((x) => x.id === id).file);
  const q = fs.readFileSync(path.join(d, id, 'questions.json'), 'utf8');
  const tpl = fs.readFileSync(path.join(here, 'person.md'), 'utf8');
  fs.writeFileSync(path.join(d, id, 'person.md'), fill(tpl, { hidden: JSON.stringify(c.hidden, null, 2), questions: q }));
  console.log(path.join(d, id, 'person.md'));
} else if (cmd === 'judges') {
  const round = args[0];
  const { d, meta } = roundMeta(round);
  const tpl = fs.readFileSync(path.join(here, 'judge-plan.md'), 'utf8');
  const plans = [];
  for (const { id, file } of meta.cases) {
    const c = readJSON(file);
    const cd = path.join(d, id);
    const plan = fs.readFileSync(path.join(cd, 'plan.json'), 'utf8');
    const qp = path.join(cd, 'questions.json');
    const ap = path.join(cd, 'answers.md');
    const dialogue = fs.existsSync(qp)
      ? `The builder asked:\n${fs.readFileSync(qp, 'utf8')}\n\nThe person answered:\n${fs.existsSync(ap) ? fs.readFileSync(ap, 'utf8') : '(no answer recorded)'}`
      : 'The builder asked nothing.';
    fs.writeFileSync(path.join(cd, 'judge.md'), fill(tpl, { ask: c.ask, materials: c.materials, hidden: JSON.stringify(c.hidden, null, 2), plan, dialogue }));
    plans.push(`## Plan ${plans.length + 1}: ${id}\n\nThe ask: ${c.ask}\n\n${plan}`);
  }
  const setTpl = fs.readFileSync(path.join(here, 'judge-set.md'), 'utf8');
  fs.writeFileSync(path.join(d, 'judge-set.md'), fill(setTpl, { plans: plans.join('\n\n') }));
  console.log('ok');
} else if (cmd === 'score') {
  const round = args[0];
  const { d, meta } = roundMeta(round);
  const perCase = {};
  let lowest = null;
  for (const { id } of meta.cases) {
    const runsFor = [1, 2].map((k) => path.join(d, id, `score-${k}.json`)).filter(fs.existsSync).map(readJSON);
    if (!runsFor.length) { perCase[id] = null; continue; }
    const all = []; const ground = [];
    for (const r of runsFor) {
      for (const [line, v] of Object.entries(r.lines)) {
        all.push(Number(v));
        if (/ground/i.test(line)) ground.push(Number(v));
        if (!lowest || Number(v) < lowest.v) lowest = { v: Number(v), id, line, why: (r.reasons || {})[line] || '' };
      }
    }
    let s = all.reduce((x, y) => x + y, 0) / all.length;
    const g = ground.length ? ground.reduce((x, y) => x + y, 0) / ground.length : 5;
    if (g < 3) s = Math.min(s, 2);
    perCase[id] = { score: +s.toFixed(3), judges: runsFor.length, grounded: +g.toFixed(2), lines: runsFor.map((r) => r.lines) };
  }
  const vals = Object.values(perCase).filter(Boolean).map((x) => x.score);
  const caseMean = vals.reduce((x, y) => x + y, 0) / vals.length;
  const setP = path.join(d, 'set-score.json');
  const set = fs.existsSync(setP) ? readJSON(setP) : null;
  const dist = set ? Number(set.distinctness) : NaN;
  const score = 0.75 * caseMean + 0.25 * dist;
  const out = { round, score: +score.toFixed(3), caseMean: +caseMean.toFixed(3), distinctness: dist, swappable: set?.swappable ?? null, words: meta.words, perCase: Object.fromEntries(Object.entries(perCase).map(([k, v]) => [k, v && v.score])), lowest };
  fs.writeFileSync(path.join(d, 'result.json'), JSON.stringify({ ...out, detail: perCase }, null, 2));
  console.log(JSON.stringify(out));
} else if (cmd === 'film') {
  const [round, id, from] = args;
  const holdout = args.includes('--holdout');
  const c = readJSON(path.join(caseDir(holdout), `${id}.json`));
  const src = path.join(runs, from, id);
  const qp = path.join(src, 'questions.json');
  const ap = path.join(src, 'answers.md');
  let plan = fs.readFileSync(path.join(src, 'plan.json'), 'utf8');
  if (fs.existsSync(qp)) plan += `\n\nBefore planning, the builder asked:\n${fs.readFileSync(qp, 'utf8')}\n\nThe person answered:\n${fs.existsSync(ap) ? fs.readFileSync(ap, 'utf8') : '(no answer recorded)'}`;
  const cd = path.join(runs, round, id);
  fs.mkdirSync(cd, { recursive: true });
  const tpl = fs.readFileSync(path.join(here, 'builder-film.md'), 'utf8');
  fs.writeFileSync(path.join(cd, 'builder-film.md'), fill(tpl, { ask: c.ask, materials: c.materials, plan, out: cd }));
  const metaPath = path.join(runs, round, 'film.json');
  const meta = fs.existsSync(metaPath) ? readJSON(metaPath) : { round, cases: [] };
  meta.cases = meta.cases.filter((x) => x.id !== id).concat([{ id, from, file: path.join(caseDir(holdout), `${id}.json`) }]);
  fs.writeFileSync(metaPath, JSON.stringify(meta, null, 2));
  console.log(path.join(cd, 'builder-film.md'));
} else if (cmd === 'viewer') {
  const [round, id] = args;
  const cd = path.join(runs, round, id);
  const film = path.join(cd, 'reel.mp4');
  if (!fs.existsSync(film)) throw new Error(`no reel at ${film}`);
  const tpl = fs.readFileSync(path.join(here, 'viewer.md'), 'utf8');
  fs.writeFileSync(path.join(cd, 'viewer.md'), fill(tpl, { film }));
  console.log(path.join(cd, 'viewer.md'));
} else if (cmd === 'message') {
  const [round, id] = args;
  const cd = path.join(runs, round, id);
  const meta = readJSON(path.join(runs, round, 'film.json'));
  const c = readJSON(meta.cases.find((x) => x.id === id).file);
  const viewer = fs.readFileSync(path.join(cd, 'viewer-notes.md'), 'utf8');
  const tpl = fs.readFileSync(path.join(here, 'judge-message.md'), 'utf8');
  fs.writeFileSync(path.join(cd, 'judge-message.md'), fill(tpl, { hidden: JSON.stringify(c.hidden, null, 2), viewer }));
  console.log(path.join(cd, 'judge-message.md'));
} else if (cmd === 'film-score') {
  const round = args[0];
  const meta = readJSON(path.join(runs, round, 'film.json'));
  const out = {};
  for (const { id, from } of meta.cases) {
    const p = path.join(runs, round, id, 'message-score.json');
    out[id] = fs.existsSync(p) ? { from, score: readJSON(p).score, reason: readJSON(p).reason } : null;
  }
  fs.writeFileSync(path.join(runs, round, 'film-result.json'), JSON.stringify(out, null, 2));
  console.log(JSON.stringify(out));
} else {
  console.error('usage: see the top of climb.mjs');
  process.exit(2);
}
