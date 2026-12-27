#!/usr/bin/env node
// A second pair of eyes: when a task that changes the app says it is done, an
// agent that never saw the builder's work uses the feature by hand for a few
// minutes and can send it back. Until 2026-12-25 the builder judged its own
// work, and the user found four faults in the modelling view within minutes
// that every check had passed (2026-12-24: "I'm wondering how this could hve
// been caught without me testing things").
//
//   node queue/bin/second-look.mjs after <taskId> <rev>   the go loop, after a
//        runner: notes that the task landed app code since <rev>, so it is owed
//        a look once it is done
//   node queue/bin/second-look.mjs due                    the task to look at, or none
//   node queue/bin/second-look.mjs run                    look at it and act on the
//        answer: works leaves it done, sent back returns it to the queue with
//        the findings, and after two rounds what is left is filed as p1 tasks
//   node queue/bin/second-look.mjs try --title T --goal G [--app DIR] --out DIR
//        one look that touches no task (DIR: a checkout whose probe is built)
//   node queue/bin/second-look.mjs line                   what the dashboard says
//
// The tester gets the task's title and goal, a window, and four tools
// (second-look-hand.mjs). No shell, no files, no memory, no CLAUDE.md: it cannot
// read the builder's log however hard it tries. A second round is also told
// what the FIRST TESTER found, never what the builder answered.
//
// Bounded: PHOTONZ_SECOND_LOOK_MINUTES of use (default 10, killed two minutes
// after) and PHOTONZ_SECOND_LOOK_USD of spend (default 4) a look, two looks a
// feature. It runs no walks. PHOTONZ_SECOND_LOOK=0 turns it off.
import { spawn, spawnSync, execFileSync } from 'node:child_process';
import { mkdirSync, mkdtempSync, writeFileSync, readFileSync, existsSync, copyFileSync, openSync, rmSync } from 'node:fs';
import { join, dirname } from 'node:path';
import { tmpdir } from 'node:os';
import { fileURLToPath } from 'node:url';
import * as q from './queue-lib.mjs';

const HERE = dirname(fileURLToPath(import.meta.url));
const REPO = join(HERE, '..', '..');
const MINUTES = Number(process.env.PHOTONZ_SECOND_LOOK_MINUTES) || 10;
const GRACE = process.env.PHOTONZ_SECOND_LOOK_GRACE ? Number(process.env.PHOTONZ_SECOND_LOOK_GRACE) : 2;
const USD = Number(process.env.PHOTONZ_SECOND_LOOK_USD) || 4;
const MODEL = process.env.PHOTONZ_RUNNER_MODEL || 'claude-opus-5-6';
const EFFORT = process.env.PHOTONZ_SECOND_LOOK_EFFORT || 'medium';
const STAND_IN = process.env.PHOTONZ_SECOND_LOOK_TESTER || '';   // drills only: a script in the tester's place, and no app
const say = (s) => console.log(`[second-look] ${s}`);
const sleep = (ms) => new Promise((r) => setTimeout(r, ms));
const readJSON = (f, or = null) => { try { return JSON.parse(readFileSync(f, 'utf8')); } catch { return or; } };

// What a person can see change. The harness is compiled out of the app they get.
export const isAppFile = (f) => /^(Sources|Resources)\//.test(f)
  && !/^Sources\/Photonz\/Playtest\//.test(f) && !/^Sources\/PhotonzCore\/Playtest/.test(f) && !/^Sources\/PhotonzMCP\//.test(f);

export function promptFor({ title, goal, earlier = [], minutes = MINUTES, note = '' }) {
  const before = earlier.length
    ? `\nAn earlier tester sent this back for the following. See first whether each is gone, then try the rest as above.\n\n${earlier.map((f, i) => `${i + 1}. ${f.what} Expected: ${f.expected} To see it: ${f.how}`).join('\n')}\n` : '';
  return readFileSync(join(HERE, 'second-look-prompt.md'), 'utf8')
    .replace('{{MINUTES}}', String(minutes)).replace('{{TITLE}}', () => title).replace('{{GOAL}}', () => goal || '')
    .replace('{{EARLIER}}', () => before).replace('{{NOTE}}', () => (note ? `\n${note}\n` : ''));
}

export function startTheApp(session, app, setup = {}) {
  const walk = join(session, 'walk.json');
  writeFileSync(walk, JSON.stringify({
    out: join(session, 'out'), live: join(session, 'live'), seed: 'a second look', setup: { forget: ['all'], ...setup },
    steps: [{ do: 'blank', canvasWidth: 1600, canvasHeight: 1000, width: 1440, height: 900 }, { do: 'wait', seconds: 1 }],
  }));
  const r = spawnSync(join(app, 'Scripts', 'probe-app.sh'), ['--no-build', '--playtest', walk], { cwd: app, encoding: 'utf8' });
  writeFileSync(join(session, 'launch.txt'), `${r.stdout || ''}${r.stderr || ''}`);
  if (r.status !== 0) return false;
  if (!setup.front) return true;
  // An app that holds the front takes every key on the Mac: it never runs
  // without something watching for the person to come back.
  const pid = (spawnSync('pgrep', ['-f', 'Photonz Probe.app/Contents/MacOS/Photonz Probe --playtest'], { encoding: 'utf8' }).stdout || '').trim().split('\n')[0];
  if (!pid) return false;
  quitWhenBack(pid, session);
  return true;
}
export const cameBack = (session) => existsSync(join(session, 'somebody-came-back'));
export function quitWhenBack(pid, session) {
  rmSync(join(session, 'somebody-came-back'), { force: true });
  spawn(join(HERE, 'quit-when-back.sh'), [String(pid), join(session, 'somebody-came-back')], { detached: true, stdio: 'ignore' }).unref();
}
export const quitTheApp = (app) => spawnSync(join(app, 'Scripts', 'probe-app.sh'), ['--quit'], { cwd: app, stdio: 'ignore' });

export async function appIsReady(session, seconds = 60) {
  for (let i = 0; i < seconds * 5; i++) {
    if (existsSync(join(session, 'out', 'done.json'))) return false;
    if ((readJSON(join(session, 'out', 'log.json'), []) || []).some((l) => l.do === 'live')) return true;
    await sleep(200);
  }
  return false;
}

// One tester, start to finish. Never throws: whatever happens comes back as an
// outcome, because a tester that breaks must not take the loop with it.
//   outcome  answered | timeout | crashed | refused | no-app
export async function look({ title, goal, earlier = [], app = REPO, session = mkdtempSync(join(tmpdir(), 'photonz-second-look-')), build = true, feed = false }) {
  for (const d of ['live', 'out', 'pictures', 'empty']) mkdirSync(join(session, d), { recursive: true });
  const began = Date.now();
  const end = (outcome, why, extra = {}) => {
    const l = readJSON(join(session, 'look.json'), {}) || {};
    return { outcome, why, session, findings: l.findings || [], answer: l.answer || null, pictures: l.batches || 0,
      actions: l.actions || 0, filmed: l.filmed || 0, minutes: Math.round((Date.now() - began) / 6000) / 10, ...extra };
  };
  const env = { ...process.env, SECOND_LOOK_SESSION: session, SECOND_LOOK_MINUTES: String(MINUTES), SECOND_LOOK_REPO: app };
  let note = '';
  try {
    if (!STAND_IN) {
      if (build) {
        const b = spawnSync(join(app, 'Scripts', 'build-app.sh'), ['--probe'], { cwd: app, encoding: 'utf8', maxBuffer: 1 << 28 });
        writeFileSync(join(session, 'build.txt'), `${b.stdout || ''}${b.stderr || ''}`);
        if (b.status !== 0) return end('no-app', 'the app did not build');
      }
      if (!startTheApp(session, app) || !(await appIsReady(session))) return end('no-app', 'the app would not start');
      env.SECOND_LOOK_APP_PID = (spawnSync('pgrep', ['-f', 'Photonz Probe.app/Contents/MacOS'], { encoding: 'utf8' }).stdout || '').trim().split('\n')[0];
      if (/screen locked/.test(readFileSync(join(session, 'launch.txt'), 'utf8'))) note = 'The Mac is locked just now, so menus and tooltips cannot be opened. That is not a fault of the app. Use keys and the pointer.';
    }
    const handsUp = Date.now();
    const result = await tester(session, env, promptFor({ title, goal, earlier, note }), feed);
    const used = { usd: result.usd, tokens: result.tokens, turns: result.turns, useMinutes: Math.round((Date.now() - handsUp) / 6000) / 10 };
    const l = readJSON(join(session, 'look.json'), {}) || {};
    if (l.answer) return end('answered', l.answer.says, used);
    if (result.refused) return end('refused', result.refused, used);
    if (result.timedOut) return end('timeout', `no answer in ${MINUTES + GRACE} minutes`, used);
    return end('crashed', result.error || 'the tester stopped without an answer', used);
  } finally {
    if (!STAND_IN) {
      writeFileSync(join(session, 'live', 'end'), '');
      for (let i = 0; i < 25 && !existsSync(join(session, 'out', 'done.json')); i++) await sleep(200);
      quitTheApp(app);
    }
  }
}

function tester(session, env, prompt, feed) {
  writeFileSync(join(session, 'prompt.md'), prompt);
  const mcp = { mcpServers: { app: { type: 'stdio', command: process.execPath, args: [join(HERE, 'second-look-hand.mjs')], env: Object.fromEntries(Object.entries(env).filter(([k]) => /^SECOND_LOOK_/.test(k))) } } };
  const [cmd, args] = STAND_IN ? [STAND_IN, [prompt]] : ['claude', ['-p', prompt, '--model', MODEL, '--effort', EFFORT,
    '--setting-sources', '', '--strict-mcp-config', '--mcp-config', JSON.stringify(mcp), '--tools', '', '--allowedTools', 'mcp__app',
    '--disable-slash-commands', '--no-session-persistence', '--max-budget-usd', String(USD), '--output-format', 'stream-json', '--verbose']];
  return new Promise((resolve) => {
    const transcript = join(session, 'transcript.jsonl');
    const out = openSync(transcript, 'w'), err = openSync(join(session, 'tester.err'), 'w');
    // Its own process group, so the clock takes the tool server down with it.
    const child = spawn(cmd, args, { cwd: join(session, 'empty'), env, stdio: ['ignore', feed ? 'pipe' : out, err], detached: true });
    if (feed) {
      const show = spawn(process.execPath, [join(HERE, 'stream-format.mjs')], { stdio: ['pipe', 'inherit', 'ignore'] });
      show.stdin.on('error', () => {});
      child.stdout.on('data', (d) => { writeFileSync(out, d); show.stdin.write(d); });
      child.stdout.on('end', () => show.stdin.end());
    }
    let timedOut = false;
    const stop = () => { try { process.kill(-child.pid, 'SIGKILL'); } catch { /* already gone */ } };
    const timer = setTimeout(() => { timedOut = true; stop(); }, (MINUTES + GRACE) * 60 * 1000);
    child.on('error', (e) => { clearTimeout(timer); resolve({ error: e.message }); });
    child.on('close', () => {
      clearTimeout(timer); stop();
      resolve({ timedOut, ...readTranscript(transcript, join(session, 'tester.err')) });
    });
  });
}

// What it cost, and whether the agent itself was refused. Tokens are counted
// from every message when no result line was written (a tester that was killed).
export function readTranscript(file, errFile) {
  let text = ''; try { text = readFileSync(file, 'utf8'); } catch { /* none */ }
  let err = ''; try { err = readFileSync(errFile, 'utf8').trim(); } catch { /* none */ }
  const events = text.split('\n').map((l) => { try { return JSON.parse(l); } catch { return null; } }).filter(Boolean);
  const total = (u = {}) => (u.input_tokens || 0) + (u.cache_read_input_tokens || 0) + (u.cache_creation_input_tokens || 0) + (u.output_tokens || 0);
  const r = events.filter((e) => e.type === 'result').pop();
  const byMessage = new Map(events.filter((e) => e.type === 'assistant' && e.message?.usage).map((e) => [e.message.id, e.message.usage]));
  const tokens = r?.usage ? total(r.usage) : [...byMessage.values()].reduce((n, u) => n + total(u), 0);
  const last = r?.is_error ? String(r.result || r.subtype || '') : r ? '' : err.split('\n').pop();
  const refusal = q.environmentSignature([last, err].join('\n'));
  return { usd: r?.total_cost_usd != null ? Math.round(r.total_cost_usd * 100) / 100 : null, tokens, turns: byMessage.size,
    error: last || '', refused: refusal ? (last || err).slice(0, 200) : '' };
}

function keepPictures(id, round, result) {
  const day = new Date().toLocaleDateString('sv-SE');
  return result.findings.map((f, i) => {
    const from = join(result.session, 'pictures', `${f.picture}.jpg`);
    const name = `${day}-second-look-${id.slice(0, 40)}-${round}-${i + 1}.jpg`;
    if (!existsSync(from)) return { ...f, picture: '' };
    mkdirSync(join(q.QUEUE, 'audits'), { recursive: true });
    copyFileSync(from, join(q.QUEUE, 'audits', name));
    return { ...f, picture: name };
  });
}

async function run() {
  const t = q.nextSecondLook();
  if (!t) return say('nothing to look at');
  const earlier = q.lastFindings(t);
  const round = q.secondLookRound(t);
  say(`${t.id}: a fresh tester is trying it (round ${round} of ${q.SECOND_LOOK_ROUNDS}, at most ${MINUTES} minutes)`);
  q.writeStatus({ state: 'running', task: null, note: `a second pair of eyes is trying: ${t.title}` });
  let result = await look({ title: t.title, goal: t.goal, earlier, feed: !STAND_IN });
  if (result.outcome === 'crashed') {
    say(`the tester stopped without an answer (${result.why}); once more`);
    const first = result;
    result = await look({ title: t.title, goal: t.goal, earlier, feed: !STAND_IN, build: false });
    result.minutes = Math.round((result.minutes + first.minutes) * 10) / 10;
    result.tokens = (result.tokens || 0) + (first.tokens || 0);
    if (result.usd != null || first.usd != null) result.usd = Math.round(((result.usd || 0) + (first.usd || 0)) * 100) / 100;
  }
  // Nobody could run at all (sign-in, spend limit): it stays owed, and the
  // loop's own next claim is what tells the person.
  if (result.outcome === 'refused') return say(`the agent was refused (${result.why}); ${t.id} is still owed its look`);
  const findings = keepPictures(t.id, round, result);
  const done = q.recordSecondLook(t.id, { ...result, findings });
  say(done.line);
  say(`cost: ${result.minutes} minutes, ${Math.round((result.tokens || 0) / 1000)}k tokens${result.usd != null ? `, $${result.usd}` : ''}, ${result.actions} actions`);
  if (!process.env.PHOTONZ_SECOND_LOOK_KEEP) rmSync(result.session, { recursive: true, force: true });
}

const flag = (args, name) => { const i = args.indexOf(name); return i < 0 ? '' : args[i + 1] || ''; };

if (import.meta.url === `file://${process.argv[1]}`) {
  const [cmd, ...args] = process.argv.slice(2);
  if (cmd === 'after') {
    let files = [];
    try { files = execFileSync('git', ['diff', '--name-only', args[1], 'HEAD'], { cwd: REPO, encoding: 'utf8', maxBuffer: 64 * 1024 * 1024 }).split('\n').filter(isAppFile); } catch { /* no such rev */ }
    if (files.length) q.oweSecondLook(args[0], files.length);
  } else if (cmd === 'due') console.log(q.nextSecondLook()?.id || 'none');
  else if (cmd === 'run') await run();
  else if (cmd === 'line') console.log(q.secondLookState().line || 'no feature has been tried yet');
  else if (cmd === 'try') {
    const out = flag(args, '--out');
    if (!out || !flag(args, '--title')) { console.error('usage: second-look.mjs try --title T --goal G [--app DIR] --out DIR'); process.exit(2); }
    mkdirSync(out, { recursive: true });
    const r = await look({ title: flag(args, '--title'), goal: flag(args, '--goal'), app: flag(args, '--app') || REPO, session: out, build: args.includes('--build') });
    writeFileSync(join(out, 'result.json'), JSON.stringify(r, null, 2));
    console.log(JSON.stringify(r, null, 2));
  } else { console.error('usage: second-look.mjs after <taskId> <rev> | due | run | line | try ...'); process.exit(2); }
}
