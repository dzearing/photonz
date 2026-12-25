#!/usr/bin/env node
// Names the slowest tests of a run from its event stream (what
// Scripts/test.sh keeps with PHOTONZ_TEST_EVENTS=<folder>), a run stopped half
// way included:
//
//   node Scripts/test-slowest.mjs <folder or .jsonl> --width 2 [--top 25]
//
// A test's own "passed after N seconds" says nothing on a runner with three
// cores: every test is started at once and waits its turn inside that number,
// so a tiny one reads ten minutes. With W tests at a time, though, a test can
// only have begun once the W-th finish before its own had made room, so it took
// at most the time since then. That is the number printed: an upper bound,
// close for a slow test, which is what is being looked for.
//
// --weights prints Scripts/test-weights-github.tsv from a CI run's event
// files, every slice's:
//
//   gh run download <run id> -p 'test-events-slice-*' -D /tmp/events
//   node Scripts/test-slowest.mjs /tmp/events/*/all.jsonl --weights > Scripts/test-weights-github.tsv
//
// Give it more than one run's files and each suite takes its lowest reading.
import { readFileSync, readdirSync, statSync } from 'node:fs';
import { join } from 'node:path';

const args = process.argv.slice(2);
const option = (name, or) => {
  const at = args.indexOf(name);
  return at < 0 ? or : Number(args.splice(at, 2)[1]);
};
const width = Math.max(1, option('--width', 2)), top = option('--top', 25);
const forTable = args.includes('--weights');
if (forTable) args.splice(args.indexOf('--weights'), 1);
const path = args[0];
if (!path) { console.error('usage: test-slowest.mjs <folder or .jsonl> [--width 2] [--top 25] [--weights]'); process.exit(2); }
const files = args.flatMap((p) => statSync(p).isDirectory()
  ? readdirSync(p).filter((f) => f.endsWith('.jsonl')).map((f) => join(p, f)) : [p]);
// Suite to seconds, for --weights. Each reading is an upper bound, so with
// several runs' files the lowest is the closest.
const table = new Map();

for (const file of files) {
  const began = new Map(), suites = new Map(), tests = [], ends = [];
  let first = Infinity, last = 0;
  for (const line of readFileSync(file, 'utf8').split('\n')) {
    let entry; try { entry = JSON.parse(line); } catch { continue; }
    const { kind, testID, instant } = entry.payload || {};
    if (entry.kind !== 'event' || !instant) continue;
    const t = instant.since1970;
    first = Math.min(first, t); last = Math.max(last, t);
    // A test, not a suite: its id goes on past the suite's own name.
    if (!testID || !testID.includes('/')) continue;
    if (kind === 'testStarted') began.set(testID, t);
    if (kind === 'testEnded' && began.has(testID)) {
      const room = ends.length >= width ? ends[ends.length - width] : first;
      const took = t - Math.max(began.get(testID), room);
      began.delete(testID); ends.push(t);
      tests.push([took, testID]);
      const suite = testID.split('/')[0];
      suites.set(suite, (suites.get(suite) || 0) + took);
    }
  }
  if (!tests.length) { console.log(`${file}: no finished tests in it.`); continue; }
  if (forTable) {
    // A suite the run was stopped in the middle of has not said what it takes.
    const cut = new Set([...began.keys()].map((id) => id.split('/')[0]));
    for (const [name, w] of suites) if (!cut.has(name)) table.set(name, Math.min(w, table.get(name) ?? Infinity));
    continue;
  }
  const show = (rows) => rows.sort((a, b) => b[0] - a[0]).slice(0, top)
    .forEach(([s, name]) => console.log(`  ${s.toFixed(1).padStart(7)} s  ${name}`));
  console.log(`==> ${file}: ${tests.length} tests finished in ${(last - first).toFixed(0)} s, ${began.size} started and not finished.`);
  console.log('The slowest tests, at most:');
  show(tests);
  console.log('The slowest suites, at most:');
  show([...suites].map(([name, s]) => [s, name]));
}
if (forTable) {
  console.log(`# Suite<TAB>weight in seconds on a GitHub runner, whose graphics chip traces
# light some 27 times slower than this Mac's. Read by Scripts/test.sh there in
# place of test-weights.tsv. Made by Scripts/test-slowest.mjs --weights.`);
  [...table].filter(([, w]) => w >= 0.5).sort((a, b) => b[1] - a[1] || (a[0] < b[0] ? -1 : 1))
    .forEach(([name, w]) => console.log(`${name}\t${w.toFixed(1)}`));
}
