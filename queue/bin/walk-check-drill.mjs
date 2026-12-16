#!/usr/bin/env node
// Drill for the walk check (queue/bin/walk-check.sh, walk-check-record.mjs):
// when it is due, what it records, and WHERE its broken walks land.
//
// The promise is that a walk the check between tasks finds broken reaches a
// task somebody will pick up, the same day:
//
//   - with no task open, the check opens the standing walk task, ONE of it,
//     naming only the walks it saw fail;
//   - the next check writes onto that task rather than opening a second;
//   - a walk another open task owns is written onto that task and not onto the
//     standing one, whether the owner declared it or only names it;
//   - unless every task that owns it is blocked on a card: then the standing
//     task takes it too, naming the owner, because nobody claims a blocked task;
//   - a clean check files nothing, and walks that waited for the person are
//     recorded as not run, never as failing;
//   - the check is due when code landed since the commit it last ran on, and
//     not when only the queue's own files did.
//
// Took over from slice-owner-drill.mjs on 2026-12-16 with the lean set.
//
//   node queue/bin/walk-check-drill.mjs
import { mkdtempSync, readFileSync, writeFileSync, readdirSync, rmSync, mkdirSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { execFileSync, spawnSync } from 'node:child_process';

let failures = 0;
const check = (label, ok, got) => {
  if (ok) { console.log('  ok   ' + label); return; }
  failures++; console.log('  FAIL ' + label + (got === undefined ? '' : '  got: ' + JSON.stringify(got)));
};

const qdir = mkdtempSync(join(tmpdir(), 'photonz-walk-check-'));
for (const p of ['p0-critical', 'p1-high', 'p2-normal', 'p3-low']) mkdirSync(join(qdir, 'tasks', p), { recursive: true });
const env = { ...process.env, PHOTONZ_QUEUE_DIR: qdir };

const tasks = () => readdirSync(join(qdir, 'tasks')).flatMap((p) =>
  readdirSync(join(qdir, 'tasks', p)).filter((f) => f.endsWith('.json'))
    .map((f) => JSON.parse(readFileSync(join(qdir, 'tasks', p, f), 'utf8'))));
const task = (id) => tasks().find((t) => t.id === id);
const standing = () => tasks().filter((t) => t.standing === 'walk-check' && t.status !== 'done');
const logText = (t) => (t.log || []).map((l) => l.note).join('\n');
const fileOf = (id) => readdirSync(join(qdir, 'tasks')).map((p) => join(qdir, 'tasks', p, id + '.json'))
  .find((f) => { try { readFileSync(f); return true; } catch { return false; } });
const close = (id) => writeFileSync(fileOf(id), JSON.stringify({ ...task(id), status: 'done' }, null, 2) + '\n');

function put(id, fields) {
  writeFileSync(join(qdir, 'tasks', 'p1-high', id + '.json'), JSON.stringify({
    id, title: id, goal: '', epic: 'x', priority: 'p1-high', seq: 10, status: 'pending',
    created: '2026-12-16T00:00:00Z', updated: '2026-12-16T00:00:00Z', deps: [], blockedBy: [],
    notes: '', acceptance: [], log: [{ t: '2026-12-16T00:00:00Z', note: 'created' }], ...fields,
  }, null, 2) + '\n');
}

// One check as playtest-all.sh prints it: `ok` walks passing, the named ones
// failing, and any that waited for the person.
let n = 0;
function runCheck(failing, { ok = 5, deferred = [] } = {}) {
  n++;
  const pad = (s) => s.padEnd(40, ' ');
  const lines = [];
  for (let i = 0; i < ok; i++) lines.push(`${pad('good-walk-' + i)}   9s  ok`);
  for (const d of deferred) lines.push(`${pad(d)}   0s  DEFERRED  somebody is using the Mac, and this walk photographs an open menu`);
  for (const f of failing) lines.push(`${pad(f)}   8s  FAILED  step 3 (press): no control called "Blur"`);
  lines.push('', `==> ${ok} passed, ${failing.length} failed`);
  if (deferred.length) lines.push(`==> ${deferred.length} waited for the person at the Mac and did not run: ${deferred.join(' ')}`);
  if (failing.length) lines.push(...failing.map((f) => '    ' + f));
  lines.push(`==> ${ok + failing.length} walks in 1m 0s`, '');
  const runlog = join(qdir, `check-${n}.log`);
  writeFileSync(runlog, lines.join('\n'));
  const all = ok + failing.length + deferred.length;
  return execFileSync('node', ['queue/bin/walk-check-record.mjs',
    runlog, join(qdir, 'last.json'), '2026-12-16T10:00:00Z', `2026-12-16T1${n % 10}:10:00Z`, '300', String(all), 'abc123def', '0',
  ], { env, encoding: 'utf8' });
}

// ---- 1. nothing open, two walks broken --------------------------------------
console.log('a check that finds broken walks nobody owns, with no standing task open');
let out = runCheck(['alpha-walk', 'beta-walk']);
check('it opens exactly one task', tasks().length === 1, tasks().map((t) => t.id));
const s1 = standing()[0];
check('and that task is the standing walk task', Boolean(s1), tasks());
check('it names both walks', /alpha-walk, beta-walk/.test(s1?.notes || ''), s1?.notes);
check('its log carries the check line', /walk check .*alpha-walk, beta-walk failing/.test(logText(s1 || {})), s1?.log);
check('it has a goal and a checklist', Boolean(s1?.goal) && (s1?.acceptance || []).length >= 2, s1);
check('the check says where they went', /opened the standing walk task/.test(out), out);
const rec = JSON.parse(readFileSync(join(qdir, 'last.json'), 'utf8'));
check('the record has the counts, the commit and the walking time',
  rec.walks === 7 && rec.passed === 5 && rec.failed.length === 2 && rec.head === 'abc123def' && rec.walkSeconds === 61, rec);

// ---- 2. the next check, same walks ------------------------------------------
console.log('the next check finds them still broken');
runCheck(['alpha-walk', 'beta-walk']);
check('no second task is opened', tasks().length === 1, tasks().map((t) => t.id));
check('the standing task is told again',
  logText(standing()[0]).split('\n').filter((l) => /^walk check/.test(l)).length === 2, standing()[0].log);

// ---- 3. an owner declared, an owner guessed, and nobody ---------------------
console.log('walks another open task owns');
put('fix-alpha', { walks: ['alpha-walk'] });
put('about-gamma', { notes: 'gamma-walk fails because the popover moved' });
const before = logText(standing()[0]);
runCheck(['alpha-walk', 'gamma-walk', 'beta-walk']);
check('still no new task', tasks().length === 3, tasks().map((t) => t.id));
check('the declared owner is told about its walk', /alpha-walk failing/.test(logText(task('fix-alpha'))), task('fix-alpha').log);
check('  ...and is not told about walks it does not own',
  !/beta-walk|gamma-walk/.test(logText(task('fix-alpha'))), task('fix-alpha').log);
check('the task that names a walk is told, with how to disown it',
  /gamma-walk failing/.test(logText(task('about-gamma'))) && /walks about-gamma --none/.test(logText(task('about-gamma'))), task('about-gamma').log);
const added = logText(standing()[0]).slice(before.length);
check('only the walk nobody owns goes onto the standing task',
  /beta-walk/.test(added) && !/alpha-walk|gamma-walk/.test(added), added);

// ---- 4. a clean check, with walks that waited for the person ----------------
console.log('a clean check, two walks waiting for the person');
const count = tasks().length;
out = runCheck([], { deferred: ['menu-shot-walk', 'drag-walk'] });
check('files nothing', tasks().length === count, tasks().map((t) => t.id));
check('says nothing failed and that two waited', /nothing failing; 2 waited for the person/.test(out), out);
const rec2 = JSON.parse(readFileSync(join(qdir, 'last.json'), 'utf8'));
check('records them as not run, not failing',
  rec2.deferred.join() === 'menu-shot-walk,drag-walk' && rec2.failed.length === 0, rec2);

// ---- 5. the owner is waiting on a card --------------------------------------
console.log('a walk whose owner is blocked on a card, with no standing task open');
for (const t of standing()) close(t.id);
put('fix-zeta', { walks: ['zeta-walk'], status: 'blocked' });
out = runCheck(['zeta-walk', 'alpha-walk']);
const parked = standing();
check('it opens the standing walk task, because nobody could pick the walk up otherwise',
  parked.length === 1 && parked[0].status === 'pending', tasks().map((t) => [t.id, t.status]));
check('its log names the owner and that it is waiting on a card',
  /zeta-walk \(owned by fix-zeta, which is waiting on a card\)/.test(logText(parked[0] || {})), parked[0]?.log);
check('a walk whose owner is free still goes only to that owner',
  !/alpha-walk/.test(logText(parked[0] || {})), parked[0]?.log);

// ---- 6. when the check is due ------------------------------------------------
console.log('when the check is due');
const due = (last) => {
  if (last === null) rmSync(join(qdir, 'walk-check', 'last.json'), { force: true });
  else { mkdirSync(join(qdir, 'walk-check'), { recursive: true }); writeFileSync(join(qdir, 'walk-check', 'last.json'), JSON.stringify({ head: last })); }
  return spawnSync('queue/bin/walk-check.sh', ['due'], { env }).status;
};
const sh = (...a) => execFileSync('git', a, { encoding: 'utf8' }).trim();
const head = sh('rev-parse', 'HEAD');
check('with no check ever run, it is due', due(null) === 0);
check('on the commit it last ran on, it is not', due(head) === 1);
check('after a commit git does not know, it is due', due('0000000000000000000000000000000000000001') === 0);
// The newest commit before HEAD that changed code, and the newest that changed
// only the queue's own files (the loop's task records), if the history has them.
const codeCommit = sh('log', '-1', '--format=%H', '--', 'Sources', 'Scripts');
check('code landed since the commit it last ran on: due', codeCommit && due(`${codeCommit}~1`) === 0, codeCommit);
const queueOnly = sh('log', '-200', '--format=%H', '--', 'queue').split('\n')
  .find((c) => c && !sh('diff', '--name-only', `${c}~1`, c).split('\n').some((f) => /^(Sources|Scripts|Resources|Vendor|Package\.)/.test(f)));
if (queueOnly) {
  // A check last run just before a commit of only the queue's own files is not
  // made due by it: the same path filter the script uses finds no code there.
  const codeBetween = sh('diff', '--name-only', `${queueOnly}~1`, queueOnly, '--', 'Sources', 'Scripts', 'Resources', 'Vendor', 'Package.swift', 'Package.resolved');
  check('a commit of only the queue\'s own files has no code in it for the check to see', codeBetween === '', codeBetween);
}

rmSync(qdir, { recursive: true, force: true });
console.log(failures ? '\n' + failures + ' FAILED' : '\nall good');
process.exit(failures ? 1 : 0);
