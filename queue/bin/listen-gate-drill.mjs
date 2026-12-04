#!/usr/bin/env node
// The Listen gate (listen.mjs): a round for a task is refused while a Listen
// note on that task has no measured answer that improved. Run: node queue/bin/listen-gate-drill.mjs
import assert from 'node:assert/strict';
import { openNotes, checkAnswers } from './listen.mjs';

const notes = [
  { where: 'listen', task: 't1', t: 'a', text: 'key is off' },
  { where: 'listen', task: 't1', t: 'b', text: 'not low drones' },
  { where: 'reel', task: 't1', t: 'c', text: 'a reel note is not this gate' },
  { where: 'listen', task: 't2', t: 'd', text: 'another task' },
];
const open = openNotes('t1', notes, [{ note: 'b' }]);
assert.deepEqual(open.map((n) => n.t), ['a'], 'answered and other-task notes are not open');
assert.equal(openNotes(null, notes, []).length, 0, 'no task, no gate');
assert.equal(checkAnswers(open, undefined).length, 1, 'no answers: refused');
assert.equal(checkAnswers(open, [{ note: 'a', measure: 'key fit', before: 0.4, after: 0.8, better: false }]).length, 1, 'not better: refused');
assert.equal(checkAnswers(open, [{ note: 'a', measure: '', before: 0.4, after: 0.8, better: true }]).length, 1, 'no measure: refused');
assert.equal(checkAnswers(open, [{ note: 'a', measure: 'key fit', before: 0.4, after: 0.8, better: true }]).length, 0, 'measured and better: allowed');
console.log('listen gate drill: ok');
