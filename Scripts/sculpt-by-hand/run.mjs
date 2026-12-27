#!/usr/bin/env node
// Somebody who has never seen the app sculpts from reference pictures, with
// the pointer and keys alone, and writes down every place they got stuck.
//
//   node Scripts/sculpt-by-hand/run.mjs --brief FILE.md --refs DIR --out DIR \
//        [--minutes 45] [--usd 20] [--build]
//
// DIR of references holds PNGs, named as the brief names them. The sculptor is
// an agent with no shell, no files, no memory and no sight of this repository.
// The answer is OUT/look.json (stages, stuck, finished), OUT/pictures (what it
// saw) and OUT/frames (the window after each action, for a film).
import { spawn, spawnSync } from 'node:child_process';
import { mkdirSync, writeFileSync, readFileSync, openSync, existsSync } from 'node:fs';
import { join, dirname, resolve } from 'node:path';
import { fileURLToPath } from 'node:url';
import { startTheApp, quitTheApp, appIsReady, readTranscript, cameBack } from '../../queue/bin/second-look.mjs';

const HERE = dirname(fileURLToPath(import.meta.url)), REPO = join(HERE, '..', '..');
const args = process.argv.slice(2);
const flag = (n, or = '') => { const i = args.indexOf(n); return i < 0 ? or : args[i + 1]; };
const out = resolve(flag('--out')), refs = resolve(flag('--refs')), minutes = Number(flag('--minutes', 45));
if (!flag('--out') || !flag('--refs') || !flag('--brief')) { console.error('usage: run.mjs --brief FILE --refs DIR --out DIR [--minutes N] [--usd N] [--build]'); process.exit(2); }
for (const d of ['live', 'out', 'pictures', 'frames', 'empty']) mkdirSync(join(out, d), { recursive: true });
if (args.includes('--build')) {
  const b = spawnSync(join(REPO, 'Scripts', 'build-app.sh'), ['--probe'], { cwd: REPO, stdio: 'inherit' });
  if (b.status !== 0) process.exit(1);
}
// The app is the one in front throughout, as it is for a person: a popover
// closes the moment its app is not. That takes the Mac's keys, so it is only
// for a Mac nobody is at, and startTheApp has it quit when somebody comes back
// (exit 6).
const person = (...a) => spawnSync(join(REPO, 'queue', 'bin', 'person-at-mac.sh'), a).status === 0;
if (!person('away', '60')) { console.log('Verdict: DEFERRED. Somebody is using this Mac.'); process.exit(6); }
if (!startTheApp(out, REPO, { front: true }) || !(await appIsReady(out))) { console.error('the app would not start'); process.exit(1); }
const pid = (spawnSync('pgrep', ['-f', 'Photonz Probe.app/Contents/MacOS'], { encoding: 'utf8' }).stdout || '').trim().split('\n')[0];
const env = { SECOND_LOOK_SESSION: out, SECOND_LOOK_MINUTES: String(minutes), SECOND_LOOK_REPO: REPO, SECOND_LOOK_APP_PID: pid, SECOND_LOOK_REFS: refs };
const mcp = { mcpServers: { app: { type: 'stdio', command: process.execPath, args: [join(HERE, 'hand.mjs')], env } } };
const prompt = readFileSync(flag('--brief'), 'utf8').replaceAll('{{MINUTES}}', String(minutes));
const child = spawn('claude', ['-p', prompt, '--model', process.env.PHOTONZ_RUNNER_MODEL || 'claude-opus-5-6', '--effort', 'medium',
  '--setting-sources', '', '--strict-mcp-config', '--mcp-config', JSON.stringify(mcp), '--tools', '', '--allowedTools', 'mcp__app',
  '--disable-slash-commands', '--no-session-persistence', '--max-budget-usd', flag('--usd', '20'), '--output-format', 'stream-json', '--verbose'],
{ cwd: join(out, 'empty'), stdio: ['ignore', openSync(join(out, 'transcript.jsonl'), 'w'), openSync(join(out, 'sculptor.err'), 'w')], detached: true });
const stop = () => { try { process.kill(-child.pid, 'SIGKILL'); } catch { /* gone */ } };
const timer = setTimeout(stop, (minutes + 4) * 60_000);
for (const s of ['SIGINT', 'SIGTERM']) process.on(s, () => { stop(); quitTheApp(REPO); process.exit(1); });
let back = false;
const watch = setInterval(() => { if (cameBack(out)) { back = true; stop(); } }, 500);
await new Promise((r) => child.on('close', r));
clearInterval(watch);
clearTimeout(timer); stop();
if (back || cameBack(out)) { console.log('Verdict: DEFERRED. Somebody came back to this Mac.'); process.exit(6); }
writeFileSync(join(out, 'live', 'end'), '');
quitTheApp(REPO);
const used = readTranscript(join(out, 'transcript.jsonl'), join(out, 'sculptor.err'));
const look = existsSync(join(out, 'look.json')) ? JSON.parse(readFileSync(join(out, 'look.json'), 'utf8')) : {};
const done = { ...used, actions: look.actions, stages: (look.stages || []).length, stuck: (look.stuck || []).length, stuckActions: (look.stuck || []).reduce((n, s) => n + (s.cost || 0), 0), says: look.finished?.says || '' };
writeFileSync(join(out, 'result.json'), JSON.stringify(done, null, 2));
console.log(JSON.stringify(done, null, 2));
