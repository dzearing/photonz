#!/usr/bin/env node
// Drill for a second pair of eyes (queue/bin/second-look.mjs): the loop's side
// of it, with stand-ins for the tester, in a throwaway queue. No app, no agent.
//
//   - code in the app makes a task owed a look, code in the harness does not;
//   - works leaves it done; sent back returns it to the queue with the findings
//     and their pictures, and the next tester is told them and nothing else;
//   - twice sent back, what is left is filed as p1 tasks, the task closes, and
//     a task filed that way never files more;
//   - a tester that dies is tried once more, then the task says nobody tried
//     it; one that hangs is stopped with everything it started, and what it had
//     already written down still counts; one refused for spend leaves it owed;
//   - the hand refuses a verdict its own notes contradict;
//   - the go loop runs it, and commits nothing in a sandbox.
//
//   node queue/bin/second-look-drill.mjs        (about ten seconds)
import { mkdtempSync, mkdirSync, writeFileSync, readFileSync, readdirSync, existsSync, rmSync, chmodSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join, dirname } from 'node:path';
import { execFileSync, spawnSync, spawn } from 'node:child_process';
import { fileURLToPath } from 'node:url';
import { stepsFor, commandAt, gapsIn } from './second-look-hand.mjs';
import { isAppFile, promptFor, readTranscript, quitWhenBack, cameBack } from './second-look.mjs';

const HERE = dirname(fileURLToPath(import.meta.url)), REPO = join(HERE, '..', '..');
let failures = 0;
const check = (label, ok, got) => { if (ok) return console.log('  ok   ' + label); failures++; console.log('  FAIL ' + label + (got === undefined ? '' : '  got: ' + JSON.stringify(got))); };

const qdir = mkdtempSync(join(tmpdir(), 'photonz-second-look-drill-'));
for (const p of ['p0-critical', 'p1-high', 'p2-normal', 'p3-low']) mkdirSync(join(qdir, 'tasks', p), { recursive: true });
const all = () => readdirSync(join(qdir, 'tasks')).flatMap((p) => readdirSync(join(qdir, 'tasks', p)).map((f) => JSON.parse(readFileSync(join(qdir, 'tasks', p, f), 'utf8'))));
const task = (id) => all().find((t) => t.id === id);
const log = (id) => task(id).log.map((l) => l.note).join('\n');
let clock = 0;
const put = (id, fields = {}) => writeFileSync(join(qdir, 'tasks', 'p1-high', id + '.json'), JSON.stringify({
  id, title: `The ${id} feature works`, goal: `Goal of ${id}.`, epic: 'x', priority: 'p1-high', seq: 10, status: 'done', release: 'next', area: 'app',
  created: '2026-12-25T00:00:00Z', updated: '2026-12-25T00:00:00Z', completed: `2026-12-25T00:00:0${clock++}Z`, deps: [], blockedBy: [], notes: 'BUILDER SECRET', acceptance: ['BUILDER ITEM'],
  log: [{ t: '2026-12-25T00:00:00Z', note: 'BUILDER SAYS IT IS FINE' }], secondLook: { owed: true, looks: [], sentBack: 0 }, ...fields }, null, 2));

// A tester's stand-in: a script that writes what the hand would have written.
const bin = join(qdir, 'bin'); mkdirSync(bin);
const standIn = (name, body) => { const f = join(bin, name); writeFileSync(f, `#!/bin/bash\nS="$SECOND_LOOK_SESSION"\nprintf '%s' "$1" > '${qdir}/last-prompt'\necho x >> '${qdir}/runs-${name}'\n${body}\n`); chmodSync(f, 0o755); return f; };
const looks = (o) => `echo jpg > "$S/pictures/1.jpg"\ncat > "$S/look.json" <<'J'\n${JSON.stringify({ findings: [], answer: null, batches: 3, actions: 9, filmed: 1, ...o })}\nJ`;
const fault = (n = 1, kind = 'wrong') => ({ what: `The copy sits too high ${n}.`, expected: `The copy keeps an even gap ${n}.`, how: 'Round an edge, offset the face.', picture: 1, kind });
const works = standIn('works', looks({ answer: { verdict: 'works', says: 'It does what it says.', workedOn: 'a rounded box', moves: 'turned', filmed: 1 } }));
const back = standIn('back', looks({ findings: [fault(1), fault(2), fault(3, 'rough')], answer: { verdict: 'sent_back', says: 'The gap is uneven.', workedOn: 'a rounded box', moves: '', filmed: 1 } }));
const crash = standIn('crash', 'echo "segmentation fault" >&2; exit 139');
const hang = standIn('hang', `sleep 300 &\necho $! > '${qdir}/hang-child'\nwait`);
const hangFound = standIn('hang-found', `${looks({ findings: [fault(1)] })}\nsleep 300`);
const spend = standIn('spend', `echo '{"type":"result","is_error":true,"result":"Credit balance is too low"}'`);
const runs = (n) => { try { return readFileSync(join(qdir, 'runs-' + n), 'utf8').trim().split('\n').length; } catch { return 0; } };

const env = (tester, extra = {}) => ({ ...process.env, PHOTONZ_QUEUE_DIR: qdir, PHOTONZ_SECOND_LOOK_TESTER: tester, ...extra });
const cli = (args, e) => spawnSync(process.execPath, [join(HERE, 'second-look.mjs'), ...args], { env: e, encoding: 'utf8' });
const quick = { PHOTONZ_SECOND_LOOK_MINUTES: '0.02', PHOTONZ_SECOND_LOOK_GRACE: '0' };

try {
  console.log('what is owed a look');
  check('app code counts', isAppFile('Sources/Photonz/Modeler/ModelingView.swift') && isAppFile('Resources/x.png'));
  check('the harness, the agent channel, tests, scripts and the queue do not', !['Sources/Photonz/Playtest/A.swift', 'Sources/PhotonzCore/PlaytestLive.swift', 'Sources/PhotonzMCP/main.swift', 'Tests/a.swift', 'Scripts/test.sh', 'queue/bin/x.mjs'].some(isAppFile));
  put('plain', { secondLook: undefined });
  put('open', { status: 'pending' });
  check('a done task that owes nothing, and an owed one still open, are left alone', cli(['due'], env(works)).stdout.trim() === 'none');

  console.log('works');
  put('good');
  check('a done task that is owed a look is due', cli(['due'], env(works)).stdout.trim() === 'good');
  cli(['run'], env(works));
  check('it stays done and says who tried it', task('good').status === 'done' && /Tried by a second pair of eyes, and it works/.test(log('good')), log('good'));
  check('it is owed nothing more', cli(['due'], env(works)).stdout.trim() === 'none');
  const prompt = readFileSync(join(qdir, 'last-prompt'), 'utf8');
  check('the tester was given the title and the goal', prompt.includes('Goal of good.') && prompt.includes('The good feature works'));
  check('and nothing the builder wrote', !/BUILDER/.test(prompt) && !/\{\{/.test(prompt));

  console.log('sent back');
  put('bad');
  cli(['run'], env(back));
  let t = task('bad');
  check('it is back in the queue', t.status === 'pending', t.status);
  check('with each fault, what was expected, and how to see it', /SENT BACK.*round 1 of 2.*The copy sits too high 1\. Expected: The copy keeps an even gap 1\. To see it: Round an edge/.test(log('bad')), log('bad'));
  const pics = readdirSync(join(qdir, 'audits'));
  check('and its pictures kept beside the audits', pics.length === 3 && t.secondLook.looks[0].findings.every((f) => pics.includes(f.picture)), pics);
  check('a rough edge is written down and is not a reason', /not worth sending back: 1\. The copy sits too high 3/.test(log('bad')));
  check('nothing is filed yet', all().length === 4, all().length);
  t.status = 'done'; t.secondLook.owed = true; writeFileSync(join(qdir, 'tasks', 'p1-high', 'bad.json'), JSON.stringify(t));
  cli(['run'], env(back));
  t = task('bad');
  const second = readFileSync(join(qdir, 'last-prompt'), 'utf8');
  check('the second tester is told what the first found', second.includes('The copy sits too high 1.') && !second.includes('The copy sits too high 3.') && !/BUILDER/.test(second));
  const filed = all().filter((x) => x.fromSecondLook === 'bad');
  check('twice sent back, it closes', t.status === 'done' && t.secondLook.owed === false, t.status);
  check('and what is left is filed at p1, titled by the outcome', filed.length === 2 && filed.every((x) => x.priority === 'p1-high' && x.status === 'pending' && x.acceptance.length === 3) && filed[0].title === 'The copy keeps an even gap 1', filed.map((x) => x.title));
  for (let i = 0; i < 2; i++) { const f = task(filed[0].id); writeFileSync(join(qdir, 'tasks', 'p1-high', f.id + '.json'), JSON.stringify({ ...f, status: 'done', completed: '2026-12-25T01:00:00Z', secondLook: { looks: [], sentBack: 0, ...(f.secondLook || {}), owed: true } })); cli(['run'], env(back)); }
  check('a task filed that way closes too, and files nothing more', task(filed[0].id).status === 'done' && all().filter((x) => x.fromSecondLook).length === 2 && /Not filed: 1\./.test(log(filed[0].id)));

  console.log('a tester that breaks');
  put('crashy');
  cli(['run'], env(crash));
  check('one that dies is tried once more', runs('crash') === 2, runs('crash'));
  check('then the task says nobody tried it, and stays done', task('crashy').status === 'done' && /NOT tried by a second pair of eyes/.test(log('crashy')) && !task('crashy').secondLook.owed);
  put('slow');
  const at = Date.now();
  cli(['run'], env(hang, quick));
  check('one that hangs is stopped on the clock, once', Date.now() - at < 10000 && runs('hang') === 1 && /NOT tried.*no answer in/.test(log('slow')), log('slow'));
  let alive = true; try { process.kill(Number(readFileSync(join(qdir, 'hang-child'), 'utf8')), 0); } catch { alive = false; }
  check('with everything it had started', !alive);
  put('slow-found');
  cli(['run'], env(hangFound, quick));
  check('what it had already written down still sends it back', task('slow-found').status === 'pending' && /The copy sits too high 1/.test(log('slow-found')));
  put('broke');
  cli(['run'], env(spend));
  check('one refused for spend leaves the look owed', task('broke').secondLook.owed === true && task('broke').log.length === 1 && cli(['due'], env(works)).stdout.trim() === 'broke');

  console.log('what is said');
  const line = cli(['line'], env(works)).stdout.trim();
  check('one line: how many went back, how many nobody tried, and why', /^\d+ of \d+ features sent back this week, 2 not tried\. Latest: /.test(line), line);

  console.log('the go loop');
  const loop = spawnSync('zsh', ['-c', `PHOTONZ_GO_LOOP_DEFS_ONLY=1 source queue/bin/go-loop.sh; second_look_pass; owe_second_look plain 4b825dc642cb6eb9a060e54bf8d69288fbee4904`],
    { cwd: REPO, env: env(works), encoding: 'utf8' });
  check('runs the look that is owed', /broke says it is done/.test(loop.stdout) && /it works/.test(log('broke')), loop.stdout + loop.stderr);
  check('and owes one for app code that landed', task('plain').secondLook?.owed === true);
  const off = spawnSync('zsh', ['-c', 'PHOTONZ_GO_LOOP_DEFS_ONLY=1 source queue/bin/go-loop.sh; second_look_pass'], { cwd: REPO, env: env(works, { PHOTONZ_SECOND_LOOK: '0' }), encoding: 'utf8' });
  check('and does nothing when it is switched off', !/says it is done/.test(off.stdout) && task('plain').secondLook.owed === true);

  console.log('the hand');
  const j = (l) => JSON.stringify(stepsFor(l, { repo: '/r', nth: 1 }));
  check('a click goes where the picture shows it', /"do":"click","at":\[10,20\],"space":"window","count":2,"modifiers":\["shift"\]/.test(j('click 10 20 double shift')), j('click 10 20 double shift'));
  check('a chord is the menu bar\'s, a bare key the window\'s', /"shortcut","key":"z","modifiers":\["command"\]/.test(j('key command+z')) && /"key","key":"f"/.test(j('key f')));
  check('typing is one key after another', stepsFor('type 2.5m').length === 4);
  check('in a bigger window a place is still where the picture shows it', JSON.stringify(stepsFor('move 100 200', { scale: 1.2 })[0].at) === '[120,240]');
  const list = [{ title: 'Grid', menu: 'View > Show', name: 'model_grid' }, { title: 'Grid', menu: 'View', name: 'grid' }, { title: 'Undo', menu: 'Edit', name: 'undo' }];
  check('a menu row is the app\'s own command, and a guess is nobody\'s', commandAt(list, ['View', 'Show', 'Grid']).name === 'model_grid' && commandAt(list, ['Edit', 'Undo']).name === 'undo'
    && commandAt([...list, list[1]], ['View', 'Grid']) === null && commandAt(list, ['Edit', 'Redo']) === null);
  check('what it cannot do is said', (() => { try { stepsFor('teleport 3'); return false; } catch { return true; } })());
  const session = join(qdir, 'hand'); mkdirSync(join(session, 'pictures'), { recursive: true }); writeFileSync(join(session, 'pictures', '1.jpg'), 'x');
  const parts = [{ part: 'offset', beside_a_change: 'a rounded box', checked_against: 'its edges', looked_in: 'menu Model, Option', choices: 'none' }];
  const said = await converse(session, [
    ['answer', { verdict: 'sent_back', says: 'x', worked_on: 'y' }],
    ['found', { ...fault(1), picture: 7 }], ['found', fault(1)],
    ['answer', { verdict: 'works', says: 'x', worked_on: 'y' }], ['answer', { verdict: 'sent_back', says: 'x' }],
    ['answer', { verdict: 'sent_back', says: 'x', worked_on: 'y' }], ['answer', { verdict: 'sent_back', says: 'x', worked_on: 'y', parts }], ['found', fault(2)]]);
  check('no sending back without a fault, no fault without its picture', /at least one fault/.test(said[0]) && /no picture 7/.test(said[1]) && /Written down/.test(said[2]));
  check('no works over a fault, no verdict without something worked on', /so the verdict is sent_back/.test(said[3]) && /worked on/.test(said[4]));
  check('time left and a part not accounted for: not yet', /Not yet/.test(said[5]) && /finished/.test(said[6]) && gapsIn(parts).length === 0 && gapsIn([{ part: 'offset' }]).length === 4, said[5]);
  check('a menu or Option left untried is a gap', gapsIn([{ ...parts[0], looked_in: 'Model menu; Option not tapped with it in hand' }]).length === 1);
  check('a choice called hidden is a fault to write down', gapsIn([{ ...parts[0], choices: 'corners, hidden' }]).length === 1 && gapsIn([{ ...parts[0], choices: 'corners, hidden' }], [{ what: 'No choice of corners is shown', expected: '' }]).length === 0);
  check('one answer, and it is kept', /already answered/.test(said[7]) && JSON.parse(readFileSync(join(session, 'look.json'), 'utf8')).answer.verdict === 'sent_back');

  console.log('an app that holds the front');
  const here = join(qdir, 'person-is-here'), person = join(bin, 'person'), was = process.env.PHOTONZ_PERSON_AT_MAC;
  writeFileSync(person, `#!/bin/bash\n[[ "$1" == here && -f '${here}' ]]\n`); chmodSync(person, 0o755);
  process.env.PHOTONZ_PERSON_AT_MAC = person;
  const held = spawn('sleep', ['60'], { stdio: 'ignore' }), front = mkdtempSync(join(qdir, 'front-'));
  let gone = false; held.on('exit', () => { gone = true; });
  const pause = (ms) => new Promise((r) => setTimeout(r, ms));
  quitWhenBack(held.pid, front);
  await pause(1500);
  check('it is left alone while nobody is at the Mac', !gone && !cameBack(front));
  writeFileSync(here, '');
  for (let i = 0; i < 30 && !gone; i++) await pause(100);
  check('it is quit when somebody comes back, and its driver can tell why', gone && cameBack(front));
  held.kill();
  if (was === undefined) delete process.env.PHOTONZ_PERSON_AT_MAC; else process.env.PHOTONZ_PERSON_AT_MAC = was;

  console.log('what it cost');
  const tr = join(qdir, 't.jsonl');
  const u = { input_tokens: 10, cache_read_input_tokens: 100, output_tokens: 5 };
  writeFileSync(tr, [{ type: 'assistant', message: { id: 'a', usage: u } }, { type: 'assistant', message: { id: 'a', usage: u } }, { type: 'assistant', message: { id: 'b', usage: u } }].map((e) => JSON.stringify(e)).join('\n'));
  check('a tester that was killed is still counted, each message once', readTranscript(tr, '/none').tokens === 230 && readTranscript(tr, '/none').turns === 2);
  check('the clock is in the prompt', promptFor({ title: 'a', goal: 'b' }).includes('You have 10 minutes'));
} finally { rmSync(qdir, { recursive: true, force: true }); }
console.log(failures ? `${failures} FAILED` : 'all ok');
process.exit(failures ? 1 : 0);

function converse(session, calls) {
  return new Promise((resolve) => {
    const p = spawn(process.execPath, [join(HERE, 'second-look-hand.mjs')], { env: { ...process.env, SECOND_LOOK_SESSION: session }, stdio: ['pipe', 'pipe', 'inherit'] });
    let buf = ''; const got = [];
    p.stdout.on('data', (d) => { buf += d; const lines = buf.split('\n'); buf = lines.pop(); for (const l of lines) got.push(JSON.parse(l).result.content.map((c) => c.text || '').join(' ')); if (got.length === calls.length) { p.kill(); resolve(got); } });
    calls.forEach(([name, args], i) => p.stdin.write(JSON.stringify({ jsonrpc: '2.0', id: i, method: 'tools/call', params: { name, arguments: args } }) + '\n'));
  });
}
