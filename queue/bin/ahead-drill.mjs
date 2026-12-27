#!/usr/bin/env node
// Drill for "a report the person files does not wait behind a day-long task"
// (queue-lib whatIsAhead and setDown; queue.mjs ahead and set-down).
//
// On 2026-12-22 the loop held the dragon (seq 10.5) for 22 h 40 min. The person
// filed "EXTREMLY laggy" at 19:56 and it was put at seq 1; nobody looked at it
// for 11 h 13 min, and the 5am digest waited until 07:10. This replays that
// evening, the answers that must stay no, and the real go loop handing over.
//
//   node queue/bin/ahead-drill.mjs        (about 15 seconds; no app, no agent)
import { mkdtempSync, mkdirSync, writeFileSync, readFileSync, existsSync, rmSync, chmodSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join, dirname } from 'node:path';
import { spawnSync } from 'node:child_process';
import { fileURLToPath } from 'node:url';

const HERE = dirname(fileURLToPath(import.meta.url)), REPO = join(HERE, '..', '..');
const root = mkdtempSync(join(tmpdir(), 'photonz-ahead-drill-'));
const dir = join(root, 'queue');
process.env.PHOTONZ_QUEUE_DIR = dir;
process.env.PHOTONZ_SCREEN_LOCKED = '0';
delete process.env.PHOTONZ_DIGEST_HOUR;
delete process.env.GO_LOOP_PID;
const PRIOS = ['p0-critical', 'p1-high', 'p2-normal', 'p3-low'];
const reset = () => { rmSync(dir, { recursive: true, force: true }); for (const p of PRIOS) mkdirSync(join(dir, 'tasks', p), { recursive: true }); mkdirSync(join(dir, 'digests')); };
const fileOf = (id) => PRIOS.map((p) => join(dir, 'tasks', p, id + '.json')).find(existsSync);
const read = (id) => JSON.parse(readFileSync(fileOf(id), 'utf8'));
const events = () => (existsSync(join(dir, 'history.jsonl')) ? readFileSync(join(dir, 'history.jsonl'), 'utf8').trim().split('\n').map((l) => JSON.parse(l)) : []);
// Local clock times, so the drill reads the same in any time zone.
const local = (day, h, m = 0) => new Date(2026, 11, day, h, m);
const put = (id, seq, { p = 'p1-high', by = 'user', at = local(22, 19, 56), log = [], ...rest } = {}) => writeFileSync(join(dir, 'tasks', p, id + '.json'), JSON.stringify({
  id, title: `Task ${id}`, seq, status: 'pending', deps: [], created: at.toISOString(),
  log: [{ t: at.toISOString(), note: `created (${by})` }, ...log], ...rest }));
const holdDragon = (log = [], extra = {}) => {
  reset();
  put('dragon', 10.5, { at: local(21, 9), status: 'in_progress', started: local(22, 8, 30).toISOString(),
    log: [{ t: local(22, 8, 30).toISOString(), note: 'claimed by go loop' }, ...log], ...extra });
  writeFileSync(join(dir, 'status.json'), JSON.stringify({ state: 'running', task: { id: 'dragon' } }));
  writeFileSync(join(dir, 'digests', '2026-12-22.md'), 'x');
};

const q = await import('./queue-lib.mjs');
let failures = 0;
const check = (what, ok, got) => { if (ok) return console.log('  ok    ' + what); failures++; console.log('  FAIL  ' + what + (got === undefined ? '' : '\n        got ' + JSON.stringify(got))); };
const ask = (at) => q.whatIsAhead('dragon', at);
const cli = (args, env = {}) => spawnSync(process.execPath, [join(HERE, 'queue.mjs'), ...args], { encoding: 'utf8', env: { ...process.env, ...env } });

try {
  console.log('2026-12-22, 19:56');
  holdDragon();
  check('nothing filed: no', !ask(local(22, 19, 55)).ahead, ask(local(22, 19, 55)));
  put('laggy', 1);
  const yes = ask(local(22, 19, 57));
  check('the person files one at seq 1 while seq 10.5 is held: yes, and it is named', yes.ahead && yes.by === 'laggy', yes);

  console.log('what does not turn it');
  const stillNo = (what, setUp, at = local(22, 20)) => { holdDragon(); setUp(); const r = ask(at); check(what, !r.ahead, r); };
  for (const by of ['runner', 'manual', 'manager', 'digest', 'crash-watch', 'second look']) stillNo(`a task filed by: ${by}`, () => put('other', 1, { by }));
  stillNo('a p0 the loop filed for itself', () => put('other', 1, { p: 'p0-critical', by: 'crash-watch' }));
  stillNo('the person\'s task behind it in line', () => put('later', 20));
  stillNo('the person\'s task at a lower priority', () => put('later', 1, { p: 'p2-normal' }));
  stillNo('one that waits on another task', () => put('waits', 1, { deps: ['nope'] }));
  stillNo('one the intake window is holding', () => put('held', 1, { status: 'in_progress', heldBy: 'intake' }));
  const passes = [1, 2, 3].map((h) => ({ t: local(22, h).toISOString(), note: 'claimed by go loop' }));
  stillNo('one that only waited out its three passes when midnight came', () => put('capped', 1, { at: local(20, 9), log: passes }), local(23, 0, 30));
  holdDragon(); put('fb', 5, { by: 'audit feedback' });
  check('a reaction left on an audit is the person\'s too', ask(local(22, 20)).ahead);
  holdDragon(); put('urgent', 900, { p: 'p0-critical' });
  check('their p0 is ahead of any p1', ask(local(22, 20)).ahead);

  console.log('a task the person is steering');
  const steer = (note, h, m) => { holdDragon([{ t: local(22, h, m).toISOString(), note }]); put('laggy', 1); return ask(local(22, 20)); };
  for (const note of ['USER NOTE on Reel "x": slower', 'USER, 2026-12-22: "keep the horns"', 'User, 2026-12-22, on study A: "the jaw"', 'USER 2026-12-22: stop'])
    check(`their note 20 minutes ago leaves it alone: ${note.slice(0, 26)}`, !steer(note, 19, 40).ahead);
  check('and it says that is why', /steering/.test(steer('USER NOTE: slower', 19, 40).line), steer('USER NOTE: slower', 19, 40));
  check('a note over an hour old does not', steer('USER NOTE: slower', 18, 50).ahead);
  for (const note of ['The user\'s 0:09 note is fixed: the camera glides', 'USER NOTE answered: slower now', 'User-visible lag is gone'])
    check(`the runner's own line is not the person's: ${note.slice(0, 26)}`, steer(note, 19, 40).ahead);

  console.log('the digest');
  holdDragon();
  check('due at 5, not yet late at 6:30: no', !ask(local(23, 6, 30)).ahead);
  const late = ask(local(23, 7, 5));
  check('two hours late with the task held since yesterday: yes', late.ahead && late.by === 'digest', late);
  writeFileSync(join(dir, 'digests', '2026-12-23.md'), 'x');
  check('written: no', !ask(local(23, 7, 5)).ahead);
  holdDragon([], { started: local(23, 5, 30).toISOString() });
  check('a task claimed after it was due is not stopped for it', !ask(local(23, 9)).ahead);

  console.log('setting it down');
  holdDragon();
  check('refused when nothing is ahead, and the task stays held', (() => { try { q.setDown('dragon', 'horns done', local(22, 20)); return false; } catch (e) { return /nothing/i.test(e.message) && read('dragon').status === 'in_progress'; } })());
  put('laggy', 1);
  check('refused without saying where it stopped', (() => { try { q.setDown('dragon', ' ', local(22, 20)); return false; } catch { return read('dragon').status === 'in_progress'; } })());
  q.setDown('dragon', 'horns done, jaw next', local(22, 20));
  const down = read('dragon');
  check('it is pending, with where it stopped and what for', down.status === 'pending' && /^Set down for laggy: horns done, jaw next/.test(down.log.at(-1).note), down.log.at(-1));
  check('the history says so', events().some((e) => e.ev === 'task_set_down' && e.id === 'dragon' && e.for === 'laggy'));
  check('it does not spend one of the three passes a day', q.passesToday(down, local(22, 21)) === 0, q.passesToday(down, local(22, 21)));
  check('no failure is counted', !down.failures && q.recordRunnerExit({ taskId: 'dragon', exit: 0, error: 'Set down.', reason: '' }).outcome === 'ok');
  check('the person\'s task is claimed next', q.claimNext().id === 'laggy');

  console.log('the command, as a runner types it');
  const now = new Date(), ago = (min) => new Date(now - min * 60000);
  const fresh = () => {
    holdDragon([], { started: ago(30).toISOString(), log: [{ t: ago(90).toISOString(), note: 'created (manual)' }, { t: ago(30).toISOString(), note: 'claimed by go loop' }] });
    const d = `${now.getFullYear()}-${String(now.getMonth() + 1).padStart(2, '0')}-${String(now.getDate()).padStart(2, '0')}`;
    writeFileSync(join(dir, 'digests', d + '.md'), 'x');
  };
  fresh();
  let r = cli(['ahead']);
  check('ahead, with no id, reads the task the loop is on: no', r.status === 0 && /^no\b/.test(r.stdout), r.stdout + r.stderr);
  check('a live note says nothing extra', cli(['note', 'x'], { GO_LOOP_PID: '1' }).stderr === '');
  put('laggy', 1, { at: ago(5) });
  r = cli(['ahead']);
  check('yes, naming the task and the command that hands back', r.status === 0 && /^yes\b/.test(r.stdout) && r.stdout.includes('laggy') && r.stdout.includes('set-down dragon'), r.stdout);
  check('a runner that never asks is told by its own note and log', ['note', 'log'].every((c) => cli(c === 'log' ? ['log', 'dragon', 'x'] : ['note', 'x'], { GO_LOOP_PID: '1' }).stderr.includes('set-down dragon')));
  check('the intake window, outside the loop, is not', cli(['log', 'dragon', 'x']).stderr === '');
  r = cli(['set-down', 'dragon', 'jaw', 'next']);
  check('set-down works from the command line', r.status === 0 && read('dragon').status === 'pending', r.stderr);

  console.log('the real loop, with a stand-in for the runner');
  reset();
  // The folder the queue sits in is the repository files are put away in, so a
  // throwaway one is made there. The stand-in and its notes stay outside it.
  const side = join(root, 'side'), bin = join(side, 'bin'), repo = root; mkdirSync(bin, { recursive: true });
  writeFileSync(join(repo, '.gitignore'), 'side/\n');
  const git = (...a) => spawnSync('git', ['-c', 'user.name=drill', '-c', 'user.email=drill@localhost', ...a], { cwd: repo, encoding: 'utf8' });
  writeFileSync(join(repo, 'horns.txt'), 'before\n');
  git('init', '-q'); git('add', '-A'); git('commit', '-qm', 'start');
  const queue = `'${process.execPath}' '${join(HERE, 'queue.mjs')}'`;
  // The first runner is on the long task when the person files theirs; it asks,
  // is told yes and sets its task down. The second finishes what it is given.
  writeFileSync(join(bin, 'claude'), `#!/bin/zsh
f=$(printf '%s' "\${@: -1}" | sed -n 's/^TASK FILE: //p' | tail -1)
id=\${\${f:t}%.json}
print -r -- "$id $(<'${root}/horns.txt')" >> '${side}/ran'
if [[ $id == long-* ]]; then
  echo 'half a jaw' > '${root}/horns.txt'
  ${queue} addjson '{"title":"The brush lags badly","priority":"p1-high","source":"user","seq":1}' >/dev/null
  ${queue} ahead | grep -q '^yes' && ${queue} set-down "$id" "horns done, jaw next" >/dev/null
else
  ${queue} status "$id" done "fixed" >/dev/null
fi
echo '{"type":"result","is_error":false,"result":"ok"}'
`);
  chmodSync(join(bin, 'claude'), 0o755);
  const today = new Date();
  writeFileSync(join(dir, 'digests', `${today.getFullYear()}-${String(today.getMonth() + 1).padStart(2, '0')}-${String(today.getDate()).padStart(2, '0')}.md`), 'x');
  cli(['addjson', '{"title":"Long running dragon task","priority":"p1-high","seq":10.5}']);
  const loop = spawnSync(join(HERE, 'go-loop.sh'), [], { cwd: REPO, encoding: 'utf8', timeout: 90000, env: { ...process.env,
    PATH: `${bin}:${process.env.PATH}`, PHOTONZ_MAX_ITERS: '2', PHOTONZ_MANAGER_LOW_WATER: '0', PHOTONZ_LOOP_RELOAD: '0', PHOTONZ_SECOND_LOOK: '0',
    GIT_AUTHOR_NAME: 'drill', GIT_AUTHOR_EMAIL: 'drill@localhost', GIT_COMMITTER_NAME: 'drill', GIT_COMMITTER_EMAIL: 'drill@localhost' } });
  const ran = existsSync(join(side, 'ran')) ? readFileSync(join(side, 'ran'), 'utf8').trim().split('\n') : [];
  check('the person\'s task runs next', ran.length === 2 && /^long-/.test(ran[0]) && /^the-brush/.test(ran[1]), { ran, out: (loop.stdout || '').slice(-600), err: (loop.stderr || '').slice(-300) });
  check('and starts without the half-written file of the long one', / before$/.test(ran[1] || ''), ran);
  const restore = (q.claimNext()?.log || []).map((l) => (/a previous attempt at this task left.*`git stash apply (\w+)`/.exec(l.note) || [])[1]).find(Boolean);
  if (restore) git('stash', 'apply', restore);
  check('claimed again, the long one is told how to get that file back, and it is whole', !!restore && readFileSync(join(repo, 'horns.txt'), 'utf8') === 'half a jaw\n', read('long-running-dragon-task').log);
  q.setStatus('long-running-dragon-task', 'pending');
  check('the long one is back in line, uncharged', read('long-running-dragon-task').status === 'pending' && !read('long-running-dragon-task').failures);
  check('the loop never called it a failure', !events().some((e) => e.ev === 'runner_failed'));

  console.log('the person asks it to wrap up and pause (2026-12-27)');
  fresh();
  cli(['pause']);
  r = cli(['ahead']);
  check('the task in hand is told, though nothing is filed ahead of it', /^yes\b/.test(r.stdout) && /pause/.test(r.stdout) && r.stdout.includes('set-down dragon'), r.stdout + r.stderr);
  holdDragon([{ t: ago(5).toISOString(), note: 'USER NOTE: slower' }]); cli(['pause']);
  check('and though they steered it a moment ago', q.whatIsAhead('dragon').ahead);
  check('it can be set down for that', cli(['set-down', 'dragon', 'jaw', 'next']).status === 0 && read('dragon').status === 'pending');
  holdDragon(); cli(['pause']); cli(['unpause']);
  check('taken back: no', !ask(local(22, 20)).ahead);
  reset(); rmSync(join(side, 'ran'), { force: true });
  writeFileSync(join(bin, 'claude'), `#!/bin/zsh
f=$(printf '%s' "\${@: -1}" | sed -n 's/^TASK FILE: //p' | tail -1)
id=\${\${f:t}%.json}
print -r -- "$id" >> '${side}/ran'
${queue} pause >/dev/null
${queue} status "$id" done "fixed" >/dev/null
echo '{"type":"result","is_error":false,"result":"ok"}'
`);
  writeFileSync(join(dir, 'digests', `${today.getFullYear()}-${String(today.getMonth() + 1).padStart(2, '0')}-${String(today.getDate()).padStart(2, '0')}.md`), 'x');
  cli(['addjson', '{"title":"The first small task","priority":"p1-high","seq":1}']);
  cli(['addjson', '{"title":"The second small task","priority":"p1-high","seq":2}']);
  cli(['pause']);   // left over from an earlier run: this start is not stopped by it
  const paused = spawnSync(join(HERE, 'go-loop.sh'), [], { cwd: REPO, encoding: 'utf8', timeout: 40000, env: { ...process.env,
    PATH: `${bin}:${process.env.PATH}`, PHOTONZ_MAX_ITERS: '2', PHOTONZ_MANAGER_LOW_WATER: '0', PHOTONZ_LOOP_RELOAD: '0', PHOTONZ_SECOND_LOOK: '0',
    GIT_AUTHOR_NAME: 'drill', GIT_AUTHOR_EMAIL: 'drill@localhost', GIT_COMMITTER_NAME: 'drill', GIT_COMMITTER_EMAIL: 'drill@localhost' } });
  const did = existsSync(join(side, 'ran')) ? readFileSync(join(side, 'ran'), 'utf8').trim().split('\n') : [];
  check('the real loop finishes the task in hand, claims no other and stops', did.length === 1 && did[0] === 'the-first-small-task' && read('the-second-small-task').status === 'pending' && /paused as asked/.test(paused.stdout) && paused.status === 0, { did, out: (paused.stdout || '').slice(-600), err: (paused.stderr || '').slice(-300) });
  check('it reads as stopped, and the request is gone', q.readStatus().state === 'stopped' && !q.pauseRequested(), q.readStatus());
} finally { rmSync(root, { recursive: true, force: true }); }
console.log(failures ? `\n${failures} failing` : '\nall passing');
process.exit(failures ? 1 : 0);
