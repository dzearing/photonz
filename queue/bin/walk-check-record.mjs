#!/usr/bin/env node
// Records one walk check (queue/bin/walk-check.sh run) and puts every walk that
// failed in it onto a task the same day: onto the open task that owns the walk
// (it said so with `queue.mjs walks`, or its words name the walk), otherwise
// onto the standing walk task, which it opens if none is open. An owner blocked
// on a card does not count, since no runner claims it until the card is
// answered: the standing task takes that walk as well.
//
//   walk-check-record.mjs <log> <out.json> <began> <ended> <seconds> <of> <head> <timedOut>
//
// Replaced sweep-slice-record.mjs and sweep-record.mjs on 2026-12-16 along with
// the whole-set run and the rotating check (task
// walk-testing-takes-minutes-not-hours-a-lean-set).
import { readFileSync, writeFileSync, existsSync } from 'node:fs';
import { parseSweepLog } from './sweep-parse.mjs';
import * as q from './queue-lib.mjs';
import { ownersOfWalks, isWaiting, waitingNote } from './walk-owners.mjs';

const [runlog, out, began, ended, seconds, of, head, timedOut] = process.argv.slice(2);
const cutShort = timedOut === '1';
const logText = existsSync(runlog) ? readFileSync(runlog, 'utf8') : '';
const r = parseSweepLog(logText, { total: Number(of) || 0, timedOut: cutShort });

// Walks that waited for the person at the Mac and did not run: playtest-all.sh
// prints them on one line. Unknown, not passing and not failing.
const deferredLine = logText.match(/^==> \d+ waited for the person at the Mac and did not run: (.*)$/m);
const deferred = deferredLine ? deferredLine[1].trim().split(/\s+/) : [];
// Seconds spent inside walks, as against building the probe first: the
// budget the set is held to is about the walking.
let walkSeconds = 0;
for (const m of logText.matchAll(/^[a-z0-9][a-z0-9-]*\s+(\d+)s\s+\S/gm)) walkSeconds += Number(m[1]);

export const record = {
  began, ended, seconds: Number(seconds), walkSeconds,
  head, of: Number(of) || 0,
  walks: r.walks, passed: r.passed, failed: r.failed, crashed: r.crashed,
  deferred, couldNotRun: r.couldNotRun,
  blind: r.blind, blindWalks: r.blindWalks,
  timedOut: cutShort,
  log: runlog,
};
writeFileSync(out, JSON.stringify(record, null, 2) + '\n');

if (r.blind) {
  console.log(`==> Walk check WENT BLIND: the app stopped launching at ${r.blind.from}, `
    + `so the ${r.blind.count} walks from there on never ran at all.`);
  console.log('    They are unknown, not failing. Chase why the probe will not launch: Scripts/probe-app.sh');
}

const broken = [...new Set([...r.failed, ...r.crashed.map((c) => c.name)])];
const scope = `${r.walks} of ${of} walks in ${Math.floor(seconds / 60)}m ${String(seconds % 60).padStart(2, '0')}s`;
if (!broken.length) {
  console.log(`==> Walk check${cutShort ? ' STOPPED ON ITS CAP' : ''}: ${scope}, nothing failing`
    + (deferred.length ? `; ${deferred.length} waited for the person and did not run` : '') + '.');
  process.exit(0);
}
console.log(`==> Walk check${cutShort ? ' STOPPED ON ITS CAP' : ''}: ${scope}, ${broken.length} failing: ${broken.join(', ')}`);
if (r.crashed.length) console.log(`    ${r.crashed.length} of them CRASHED: the app was gone before the walk finished.`);

const STANDING = 'walk-check';
const TITLE = 'Walks that fail in the walk check';
const all = q.readAllTasks();
const live = all.filter((t) => !['done', 'dropped'].includes(t.status));
const byAge = (a, b) => String(a.created || '').localeCompare(String(b.created || ''));
// The standing task from before the lean set (standing "walk-sweep") is still
// the one to write on while it is open.
const standing = live.filter((t) => t.standing === STANDING || t.standing === 'walk-sweep').sort(byAge)[0]
  || live.filter((t) => t.title === TITLE).sort(byAge)[0];
const owners = ownersOfWalks(broken, all, standing?.id);
const how = `walk check ${ended} on ${String(head).slice(0, 9)}, ${r.walks} of ${of} walks`
  + (cutShort ? ', STOPPED ON ITS CAP so a late failure may be a casualty of the stop' : '');

const byOwner = new Map();
for (const w of broken) {
  for (const id of owners[w]?.ids || []) {
    if (!byOwner.has(id)) byOwner.set(id, { walks: [], guessed: false });
    const o = byOwner.get(id);
    o.walks.push(w);
    if (!owners[w].declared) o.guessed = true;
  }
}
for (const [id, o] of byOwner) {
  const guess = o.guessed
    ? ` This task was picked because its words name the walk; if it is not yours, say so with node queue/bin/queue.mjs walks ${id} --none and the next check writes it onto the standing walk task instead.`
    : '';
  q.noteTask(id, `${how}: ${o.walks.join(', ')} failing.${guess}`);
  console.log(`    ${o.walks.join(', ')}: written onto ${id}, which ${o.guessed ? 'names' : 'owns'} ${o.walks.length > 1 ? 'them' : 'it'}.`);
}

const unowned = broken.filter((w) => !owners[w]?.ids?.length || isWaiting(owners[w]));
if (!unowned.length) process.exit(0);
const said = unowned.map((w) => (isWaiting(owners[w]) ? waitingNote(w, owners[w]) : w)).join(', ');
const line = `${how}: ${said} failing.`;
if (standing) {
  q.noteTask(standing.id, line);
  console.log(`    ${unowned.join(', ')}: written onto the standing walk task ${standing.id}.`);
} else {
  const task = q.addTask({
    title: TITLE,
    goal:
      'The walk check between tasks drives the app through its main journeys, and some of those walks no longer get through. '
      + 'Find out what each failing walk is looking for, then fix the app if the walk is right, or update the walk if the app moved on on purpose.',
    epic: 'unmanned-loop',
    priority: 'p1-high',
    area: 'queue',
    acceptance: [
      'Every walk this task names passes when run on its own, twice in a row',
      'A walk that was wrong rather than the app says so in this task log, with what changed in the app',
      'Anything a failing walk caught that a unit or render test could catch gets that test as well',
    ],
    notes: `Opened by the walk check at ${ended} on ${head}: ${unowned.join(', ')}.\n\n`
      + `Full output: ${runlog}. Re-run one with Scripts/playtest.sh Scripts/playtest/<name>.json --no-build `
      + '(seconds), or the whole check with Scripts/playtest-all.sh (minutes).',
    source: 'walk check',
  });
  q.appendLog(task, line);
  q.saveTask({ ...task, standing: STANDING });
  console.log(`    ${unowned.join(', ')}: no open task a runner can claim names ${unowned.length > 1 ? 'them' : 'it'}, so opened the standing walk task ${task.id}.`);
}
