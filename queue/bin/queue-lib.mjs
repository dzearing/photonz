// Photonz task queue - shared library.
// Used by the queue CLI (queue.mjs), the go loop, and the mock dev server's
// /api endpoints. Pure node stdlib, no deps. The queue is plain files so it
// survives reboots, is git-diffable, and every writer (loop, server, human,
// agent) goes through these helpers.
import { readFileSync, writeFileSync, readdirSync, existsSync, mkdirSync, appendFileSync, renameSync, rmSync, statSync } from 'node:fs';
import { join, dirname, basename, resolve } from 'node:path';
import { fileURLToPath } from 'node:url';
import { createHash } from 'node:crypto';
import { execFileSync } from 'node:child_process';
import { readCatalog, flagDefaults, forcedOn } from './flag-defaults.mjs';
import { readCiMain, ciLine, failingWhere } from './ci-main.mjs';
import { mockDifferences, auditNamesIn } from './mock-differences.mjs';

// The queue lives at <repo>/queue. PHOTONZ_QUEUE_DIR points every writer at a
// throwaway copy instead, which is how the runner-failure drill
// (queue/bin/failure-drill.sh) exercises the real loop without touching the
// real queue.
export const QUEUE = process.env.PHOTONZ_QUEUE_DIR
  ? resolve(process.env.PHOTONZ_QUEUE_DIR)
  : dirname(dirname(fileURLToPath(import.meta.url))); // queue/
export const REPO = dirname(QUEUE);
export const PRIORITIES = ['p0-critical', 'p1-high', 'p2-normal', 'p3-low'];
const TASKS = join(QUEUE, 'tasks');
const DECISIONS = join(QUEUE, 'decisions');
const DIGESTS = join(QUEUE, 'digests');
const MANAGER = join(QUEUE, 'manager');
const HISTORY = join(QUEUE, 'history.jsonl');
const STATUS = join(QUEUE, 'status.json');

// Two writes in the same millisecond used to carry the same ISO stamp, and every
// ordering built on these timestamps then fell back to whatever order the files
// happened to be read in. That is how "the history quotes the answer that came
// last" picked the earlier answer roughly half the time (2026-09-07). Clock
// resolution is not an ordering, so this hands out a strictly increasing one:
// same-millisecond calls step forward 1ms each. Drift is bounded by the number
// of calls made inside one millisecond, so it stays a few ms at worst, and it
// never sleeps.
let lastNow = 0;
const now = () => {
  const t = Math.max(Date.now(), lastNow + 1);
  lastNow = t;
  return new Date(t).toISOString();
};
const day = (iso) => (iso || now()).slice(0, 10);

function ensureDirs() {
  for (const p of PRIORITIES) mkdirSync(join(TASKS, p), { recursive: true });
  mkdirSync(DECISIONS, { recursive: true });
  mkdirSync(DIGESTS, { recursive: true });
  mkdirSync(MANAGER, { recursive: true });
}

function readJSON(file, fallback = null) {
  try { return JSON.parse(readFileSync(file, 'utf8')); } catch { return fallback; }
}
function writeJSON(file, obj) {
  writeFileSync(file, JSON.stringify(obj, null, 2) + '\n');
}

// ---- history ----------------------------------------------------------------
// history.jsonl is append-only and the dashboard parses ALL of it on every poll
// (aggregateState reads it whole to build the charts). A loop stuck in a
// claim/reset cycle writes two events every few seconds, and on 2026-08-23 that
// left 7,949 churn events buried under 165 real ones in a 1.3MB file. So the
// file self-compacts: churn beyond the retention window collapses to one
// counted entry per task per day, while anything that describes a real change
// to the queue is kept forever and the charts stay exact.
export const HISTORY_MAX_BYTES = 512 * 1024;
export const HISTORY_GROW_BYTES = 64 * 1024;  // re-compact only after this much new growth
export const CHURN_EVENTS = new Set(['task_started', 'task_reset', 'runner_failed']);
// Churn stays entry-per-attempt while it is recent AND recent-enough to matter.
// The age window keeps yesterday debuggable; the count keeps a storm that
// happened an hour ago from filling the file on its own.
const CHURN_KEEP_MS = 48 * 3600 * 1000;
const CHURN_KEEP_MAX = 200;

export function appendEvent(ev, data = {}) {
  ensureDirs();
  appendFileSync(HISTORY, JSON.stringify({ t: now(), ev, ...data }) + '\n');
  maybeCompactHistory();
}

// Collapse runs of churn events (same day, same event, same task) into a single
// entry carrying `repeats` and `until`. Order is preserved: a rolled-up entry sits
// where its first occurrence was. Everything else passes through untouched.
export function compactHistory() {
  const events = readHistory();
  const cutoff = new Date(Date.now() - CHURN_KEEP_MS).toISOString();
  const churnTotal = events.filter((e) => CHURN_EVENTS.has(e.ev)).length;
  let churnSeen = 0;
  const out = [];
  const rolled = new Map();
  for (const e of events) {
    if (!CHURN_EVENTS.has(e.ev)) { out.push(e); continue; }
    churnSeen++;
    const verbatim = (e.t || '') >= cutoff && churnSeen > churnTotal - CHURN_KEEP_MAX;
    if (verbatim) { out.push(e); continue; }
    const key = `${day(e.t)}|${e.ev}|${e.id || '-'}`;
    const seen = rolled.get(key);
    if (seen) { seen.repeats += (e.repeats || 1); seen.until = e.until || e.t; continue; }
    // `repeats`, not `count`: some real events (objectives_updated) already
    // carry a `count` that means something else entirely.
    const entry = { ...e, repeats: e.repeats || 1, until: e.until || e.t, rolledUp: true };
    rolled.set(key, entry);
    out.push(entry);
  }
  const changed = out.length !== events.length;
  if (changed) writeFileSync(HISTORY, out.map((o) => JSON.stringify(o)).join('\n') + '\n');
  return { before: events.length, after: out.length, changed };
}

// Compact when the file is over budget, but only once per HISTORY_GROW_BYTES of
// new growth: a file that is legitimately large (all real events) must not
// re-scan itself on every single append.
function maybeCompactHistory() {
  let size = 0;
  try { size = statSync(HISTORY).size; } catch { return; }
  if (size <= HISTORY_MAX_BYTES) return;
  const last = readStatus().historyCompact;
  if (last && typeof last.size === 'number' && size < last.size + HISTORY_GROW_BYTES) return;
  compactHistory();
  try { writeStatus({ historyCompact: { at: now(), size: statSync(HISTORY).size } }); } catch { /* status is advisory */ }
}

export function readHistory() {
  try {
    return readFileSync(HISTORY, 'utf8').split('\n').filter(Boolean).map((l) => {
      try { return JSON.parse(l); } catch { return null; }
    }).filter(Boolean);
  } catch { return []; }
}

// ---- tasks ------------------------------------------------------------------
export function readAllTasks() {
  ensureDirs();
  const out = [];
  for (const p of PRIORITIES) {
    const dir = join(TASKS, p);
    for (const f of readdirSync(dir).filter((f) => f.endsWith('.json'))) {
      const file = join(dir, f);
      const t = readJSON(file);
      if (t) out.push({ ...t, priority: p, file });
    }
  }
  return out;
}
export function findTask(id) {
  return readAllTasks().find((t) => t.id === id) || null;
}

// A task's file is named after its id, so one task is four stat attempts rather
// than a read of the whole queue. The dashboard's detail dialog calls this on
// every open, and readAllTasks() there was 500 file reads for one task.
export function readTaskDetail(id) {
  if (!/^[a-z0-9][a-z0-9._-]*$/i.test(String(id || ''))) return null;
  ensureDirs();
  for (const p of PRIORITIES) {
    const file = join(TASKS, p, id + '.json');
    const t = readJSON(file);
    if (t) return { ...t, priority: p };
  }
  return null;
}

// ---- the list row -----------------------------------------------------------
// The dashboard polls for state every four seconds, so a task on that poll
// carries only what a LIST draws: the row, the Up next card, the Completed
// card. The heavy fields (log, notes, goal, acceptance) are four fifths of the
// queue on disk and are read on demand from readTaskDetail instead.
export function taskRow(t) {
  const log = Array.isArray(t.log) ? t.log : [];
  const last = log.length ? log[log.length - 1] : null;
  const row = { id: t.id, title: t.title || '', status: t.status, priority: t.priority };
  if (t.seq != null) row.seq = t.seq;
  if (t.created) row.created = t.created;
  if (t.updated) row.updated = t.updated;
  if (t.completed) row.completed = t.completed;
  if (t.parked) row.parked = true;
  // says WHY a pending task is not being claimed, so it does not read as stuck
  const screen = waitingForScreen(t);
  if (screen) row.waitingForScreen = screen;
  const capped = cappedForToday(t);
  if (capped) row.cappedForToday = capped;
  // an in-progress row otherwise reads as the loop working on it
  if (t.heldBy) { row.heldBy = t.heldBy; if (t.heldSince) row.heldSince = t.heldSince; }
  // the dialog header names the release, and it opens from the row, so this
  // rides along rather than arriving a beat later and changing under the eye
  if (t.release) row.release = t.release;
  // one line of history under the title. Capped, because a runner that wrote a
  // paragraph must not put a paragraph on every row of a four-second poll.
  if (last && last.note) row.lastNote = String(last.note).slice(0, 120);
  return row;
}

// Search runs here rather than in the page, because the fields worth searching
// (the working detail, the goal, the checklist, the whole activity log) are
// exactly the ones the poll no longer ships. This looks at more than the old
// client-side filter did: it reads the log too.
export function searchTasks(q) {
  return searchTasksMode(q).ids;
}

// Search, and say HOW it matched, because the two modes deserve different
// trust. `exact` is the phrase as typed, which is what the dashboard's search
// box has always done. `widened` is every word present anywhere in the record
// in any order, which only happens when the phrase matched nothing: it finds
// the task that says "the colour popover never opens in the corner radius row"
// when you searched "corner radius popover", and it also finds thirteen tasks
// when you search two words as common as "queue size". A caller that shows
// widened results without saying so is lying by omission, so the mode rides
// along with the ids.
export function searchTasksMode(q) {
  const query = String(q || '').trim().toLowerCase();
  if (!query) return { ids: [], mode: 'none', terms: [] };
  const hays = readAllTasks().map((t) => [t.id, [t.title, t.id, t.status, t.goal, t.notes, t.epic, t.area]
    .concat(t.acceptance || [])
    .concat((t.log || []).map((e) => e && e.note))
    .filter(Boolean).join(' ').toLowerCase()]);
  const exact = hays.filter(([, hay]) => hay.includes(query)).map(([id]) => id);
  if (exact.length) return { ids: exact, mode: 'exact', terms: [query] };
  const terms = query.split(/\s+/).filter(Boolean);
  if (terms.length < 2) return { ids: [], mode: 'none', terms };
  const ids = hays.filter(([, hay]) => terms.every((term) => hay.includes(term))).map(([id]) => id);
  return { ids, mode: ids.length ? 'widened' : 'none', terms };
}

// The statuses a follow-up could be folded into. A done or dropped task matches
// too when asked for, because a finding that matches a finished task is usually
// a regression and belongs in that history.
export const STATUSES = ['pending', 'in_progress', 'blocked', 'done', 'dropped'];
export const OPEN_STATUSES = new Set(['pending', 'in_progress', 'blocked']);

// The rows behind `queue.mjs search`: the same match as the dashboard, resolved
// to enough of each task to decide whether it already covers your finding.
export function searchTaskRows(q, { all = false } = {}) {
  const { ids: matched, mode, terms } = searchTasksMode(q);
  const ids = new Set(matched);
  const rows = !ids.size ? [] : readAllTasks()
    .filter((t) => ids.has(t.id) && (all || OPEN_STATUSES.has(t.status)))
    .sort((a, b) => PRIORITIES.indexOf(a.priority) - PRIORITIES.indexOf(b.priority)
      || (a.seq ?? 1e9) - (b.seq ?? 1e9)
      || a.id.localeCompare(b.id))
    .map((t) => ({ id: t.id, title: t.title || '', status: t.status, priority: t.priority, epic: t.epic || '', goal: t.goal || '' }));
  return { rows, mode, terms };
}

export function saveTask(task) {
  const { file, ...body } = task;
  body.updated = now();
  if (Array.isArray(body.log)) body.log = trimLog(body.log);
  writeJSON(file, body);
  return { ...body, file };
}

// ---- task logs --------------------------------------------------------------
// A task log is a story a human reads on the dashboard, so it has to stay
// readable no matter how badly the loop misbehaves. On 2026-08-23 one task was
// claimed and reset 2,757 times and its log grew to 5,515 entries / 556KB,
// which the dashboard then had to fetch and render on every poll. Two guards:
// identical consecutive notes collapse into one counted entry, and the array is
// capped with the middle elided (the opening entries and the recent ones are
// the parts anyone actually reads).
export const LOG_MAX = 120;       // entries kept in a task's log
export const LOG_KEEP_HEAD = 20;  // oldest entries kept when the middle is elided

export function trimLog(log) {
  if (!Array.isArray(log) || log.length <= LOG_MAX) return log;
  const tailCount = LOG_MAX - LOG_KEEP_HEAD - 1;
  const head = log.slice(0, LOG_KEEP_HEAD);
  const tail = log.slice(log.length - tailCount);
  // Count a previous elision marker as the entries it stood for, so the number
  // stays truthful across repeated trims instead of resetting each time.
  const dropped = log.slice(LOG_KEEP_HEAD, log.length - tailCount)
    .reduce((n, e) => n + (e && e.elided ? e.elided : 1), 0);
  return [...head, { t: now(), note: `... ${dropped} earlier entries elided`, elided: dropped }, ...tail];
}

// Append a note, coalescing an immediate repeat into `count` + `since` rather
// than a new line. Every writer in this file goes through here.
export function appendLog(task, note) {
  const log = [...(task.log || [])];
  const last = log[log.length - 1];
  if (last && last.note === note) {
    log[log.length - 1] = { ...last, t: now(), since: last.since || last.t, count: (last.count || 1) + 1 };
  } else {
    log.push({ t: now(), note });
  }
  task.log = trimLog(log);
  return task;
}

const slug = (s) => s.toLowerCase().replace(/[^a-z0-9]+/g, '-').slice(0, 48).replace(/^-+|-+$/g, '') || 'task';

// A task carries THREE kinds of writing, and they are not interchangeable:
//   goal       one or two plain sentences a human reads first: what changes,
//              and for whom. No file names, no class names, no jargon.
//   acceptance the checklist that decides done. One verifiable item per line.
//   notes      the runner's working detail. May be as technical as it likes,
//              because it is read last and by an agent.
// The dashboard renders them in that order, so a task is legible before it is
// implementable.
export function addTask(fields) {
  const task = draftTask(fields);
  saveTask(task);
  appendEvent('task_created', { id: task.id, priority: task.priority, title: task.title });
  return task;
}

// The task addTask WOULD write, with its id and seq worked out, and nothing
// saved. `queue.mjs add --dry-run` prints this, so trying the command out never
// files a real task (nine stray tasks titled "x" in three days, 2026-09-23/26).
export function draftTask({ title, goal = '', epic = '', priority = 'p2-normal', notes = '', release = 'next', area = 'app', acceptance = [], source = 'manual', seq = null, walks = null }) {
  ensureDirs();
  if (!PRIORITIES.includes(priority)) priority = 'p2-normal';
  const all = readAllTasks();
  let id = slug(title);
  const existing = new Set(all.map((t) => t.id));
  let n = 2;
  while (existing.has(id)) id = `${slug(title)}-${n++}`;
  // seq is the sort order within a priority: decimal, stepped by 10 so a task
  // can be slotted between two others (15 goes between 10 and 20) without
  // touching every file. Triage renumbers back to clean steps. A task for the
  // focus joins the line ahead of other epics' work (see focusSeq); anything
  // else goes to the end.
  if (typeof seq !== 'number' || !isFinite(seq)) {
    const peers = all.filter((t) => t.priority === priority);
    seq = servesFocus(epic)
      ? focusSeq(peers, (t) => servesFocus(t.epic) || userAskedFor(t))
      : endSeq(peers);
  }
  const task = {
    // `epic` is the objective this serves. A task that cannot name one is work
    // for its own sake, which is the thing the objectives exist to prevent.
    id, title, goal, epic, priority, seq, status: 'pending', release, area,
    created: now(), updated: now(), deps: [], blockedBy: [],
    notes, acceptance, log: [{ t: now(), note: `created (${source})` }],
    file: join(TASKS, priority, `${id}.json`),
  };
  // `walks` is the scripted walks this task owns, and it is absent unless the
  // task says. Absent and empty mean different things to the sweep (see
  // declaredWalks in walk-owners.mjs): absent is "nobody has said", empty is
  // "I mention walks and own none of them", so an empty array is NOT dropped.
  if (Array.isArray(walks)) task.walks = normalizeWalks(walks);
  return task;
}

// Whether an epic is the focus or sits anywhere under it in objectives.json.
export function servesFocus(epic, doc = readObjectives()) {
  if (!epic || !doc.focus) return false;
  const focus = flatEpics(doc.epics).find(({ epic: e }) => e.id === doc.focus)?.epic;
  return !!focus && flatEpics([focus]).some(({ epic: e }) => e.id === epic);
}

// Where a new task joins its priority's line. The head of the line is the open
// tasks `head` says belong there (focus work and the user's own asks) up to the
// first open task that does not; the new task goes halfway between the last of
// that head and that first other task, so focus work is claimed ahead of other
// epics' work in the order it was filed. With nothing open outside the head it
// goes to the end, which is where every other task goes (endSeq). Until
// 2026-10-15 every task went to the end, and overnight the loop built five icon
// and redline tasks while four video follow-ups filed the day before waited.
const numbered = (peers) => peers.filter((t) => typeof t.seq === 'number' && isFinite(t.seq));
export function endSeq(peers) {
  const seqs = numbered(peers).map((t) => t.seq);
  return seqs.length ? Math.max(...seqs) + 10 : 10;
}
export function focusSeq(peers, head) {
  const open = numbered(peers).filter((t) => OPEN_STATUSES.has(t.status));
  const others = open.filter((t) => !head(t));
  if (!others.length) return endSeq(peers);
  const first = Math.min(...others.map((t) => t.seq));
  const before = open.filter((t) => t.seq < first).map((t) => t.seq);
  const lower = before.length ? Math.max(...before) : first - 10;
  return (lower + first) / 2;
}

// Words that carry no signal about what a task is about. A near-twin check that
// counts these matches everything.
const STOPWORDS = new Set(('a an and are as at be before but by can does for from has have in into is it its make makes not of on once one only or so than that the their them then there they this to too under until up was what when where which who why with without you your' +
  ' task tasks app photonz next should would could still every any all more most new now').split(' '));

// The near-twin check behind the follow-up bar. A brand-new title almost never
// shares a PHRASE with the task that already covers the same ground ("the
// colour popover never opens in the corner-radius-rounds walk" against "corner
// radius popover"), so this scores on distinctive words instead and reports
// anything that overlaps by half or better. It is a prompt to go read those
// tasks, never a block: it runs after the task is written and the answer is for
// a human or an agent to act on.
export function similarTasks(text, { limit = 5, exclude = '' } = {}) {
  const terms = [...new Set(String(text || '').toLowerCase().split(/[^a-z0-9]+/)
    .filter((w) => w.length > 2 && !STOPWORDS.has(w)))];
  if (terms.length < 2) return [];
  const need = Math.max(2, Math.ceil(terms.length / 2));
  return readAllTasks()
    .filter((t) => t.id !== exclude && OPEN_STATUSES.has(t.status))
    .map((t) => {
      const hay = [t.title, t.goal, t.notes, (t.acceptance || []).join(' ')].filter(Boolean).join(' ').toLowerCase();
      return { id: t.id, title: t.title || '', priority: t.priority, status: t.status, score: terms.filter((w) => hay.includes(w)).length };
    })
    .filter((r) => r.score >= need)
    .sort((a, b) => b.score - a.score || PRIORITIES.indexOf(a.priority) - PRIORITIES.indexOf(b.priority))
    .slice(0, limit);
}

// Fold a finding into a task that already covers it, or record a rough edge on
// the task you are finishing, without touching its status. This is the other
// half of the follow-up bar (queue/bin/follow-up-bar.md): a finding that does
// not earn its own task still has to land somewhere search can read it, and
// every log note is searchable.
export function noteTask(id, note) {
  const t = findTask(id);
  if (!t) throw new Error(`no task ${id}`);
  if (!String(note || '').trim()) throw new Error('a log note cannot be empty');
  appendLog(t, String(note).trim());
  saveTask(t);
  appendEvent('task_note', { id });
  return t;
}

// Move a task file when priority changes; folder is the source of truth.
export function setPriority(id, priority) {
  if (!PRIORITIES.includes(priority)) throw new Error(`bad priority ${priority}`);
  const t = findTask(id);
  if (!t) throw new Error(`no task ${id}`);
  if (t.priority === priority) return t;
  const dest = join(TASKS, priority, basename(t.file));
  renameSync(t.file, dest);
  const moved = { ...t, priority, file: dest };
  appendLog(moved, `priority ${t.priority} -> ${priority}`);
  saveTask(moved);
  appendEvent('task_reprioritized', { id, from: t.priority, to: priority });
  return moved;
}

// The walk names a task owns, cleaned up the way the sweep reads them: a bare
// name, so a path or a .json pasted from the command just run means the same
// walk. Duplicates collapse and order is kept.
export function normalizeWalks(walks) {
  const list = (Array.isArray(walks) ? walks : String(walks || '').split(','))
    .map((w) => String(w || '').trim().replace(/^.*\//, '').replace(/\.json$/i, '').trim())
    .filter(Boolean);
  return [...new Set(list)];
}

// A task saying which failing walks are its own, so the sweep stops guessing it
// from the words in the task. Passing an empty list is a real answer, not a
// clearing: it says "I talk about walks and own none of them", which is what a
// task about the walk machinery needs in order to stop claiming its examples.
export function setWalks(id, walks) {
  const t = findTask(id);
  if (!t) throw new Error(`no task ${id}`);
  const from = Array.isArray(t.walks) ? t.walks : null;
  const to = normalizeWalks(walks);
  t.walks = to;
  appendLog(t, from === null
    ? (to.length ? `owns these walks: ${to.join(', ')}` : 'owns no walks; the ones it names are examples')
    : `walks ${from.length ? from.join(', ') : 'none'} -> ${to.length ? to.join(', ') : 'none'}`);
  saveTask(t);
  appendEvent('task_walks', { id, walks: to });
  return t;
}

// Say that this task can only be answered with somebody logged in at the Mac.
// It stays pending and visible; it simply is not claimed while the screen is
// locked, and it returns to the queue by itself once it is unlocked.
export function setNeedsUnlockedScreen(id, needs, why = '') {
  const t = findTask(id);
  if (!t) throw new Error(`no task ${id}`);
  const was = t.waitsForUnlockedScreen === true;
  if (needs) t.waitsForUnlockedScreen = true; else delete t.waitsForUnlockedScreen;
  if (was !== !!needs) {
    appendLog(t, needs
      ? `needs somebody at the Mac: held out of the queue while the screen is locked, and back in it the moment somebody logs in${why ? `. ${why}` : ''}`
      : 'no longer needs somebody at the Mac; claimable whether or not the screen is locked');
  }
  saveTask(t);
  appendEvent('task_needs_screen', { id, needs: !!needs });
  return t;
}

// ---- held tasks -------------------------------------------------------------
// The person sometimes asks the intake window to take a task itself. Marking it
// in_progress was not enough: guard resets EVERY in_progress task after every
// runner, so on 2026-10-01 the segmented chip task the intake window had just
// taken was put back to pending one second later and sat first in line for the
// loop to claim, with two hands about to change the same code at once.
//
// So a task can be HELD by a named holder that is not a loop runner. A held
// task is in_progress, guard leaves it alone without counting a failure, the
// loop never claims it, and it is handed back with one command (release, or any
// terminal status, which ends the hold on its own).
const LOOP_NAMES = /^(the\s+)?(go[\s-]*)?(loop|runner)s?$/i;

export function holdTask(id, holder = 'intake', why = '') {
  const t = findTask(id);
  if (!t) throw new Error(`no task ${id}`);
  holder = String(holder || '').trim();
  if (!holder) throw new Error('say who holds it: hold <id> --by <holder>');
  if (LOOP_NAMES.test(holder)) throw new Error(`"${holder}" is the loop. A hold is for a holder other than a loop runner; the loop claims tasks with next.`);
  if (t.status === 'done' || t.status === 'dropped') throw new Error(`${id} is already ${t.status}; there is nothing left to hold`);
  if (t.heldBy) {
    if (t.heldBy === holder) return t;
    throw new Error(`${id} is already held by ${t.heldBy}. It hands it back first: release ${id}`);
  }
  // A runner on it right now is exactly the collision this exists to stop.
  const s = readStatus();
  if (t.status === 'in_progress' && s.task && s.task.id === id && loopAlive(s)) {
    throw new Error(`a loop runner is working on ${id} right now. Let it finish, or stop the loop, before holding it.`);
  }
  const prev = t.status;
  t.status = 'in_progress';
  t.heldBy = holder;
  t.heldSince = now();
  t.started = t.heldSince;
  if (t.parked) { t.parked = false; t.parkReason = ''; t.failures = 0; }
  appendLog(t, `held by ${holder}${why ? `: ${why}` : ''}. The loop leaves it alone until it is handed back.`);
  saveTask(t);
  appendEvent('task_held', { id, by: holder, from: prev });
  return t;
}

// Hand a held task back to the queue. It goes back to pending (the loop may
// claim it next) unless the holder is retiring it, which `status` does.
export function releaseTask(id, note = '') {
  const t = findTask(id);
  if (!t) throw new Error(`no task ${id}`);
  if (!t.heldBy) throw new Error(`${id} is not held by anyone`);
  const by = t.heldBy;
  endHold(t);
  t.status = 'pending';
  appendLog(t, `${by} handed it back to the queue${note ? `: ${note}` : ''}`);
  saveTask(t);
  appendEvent('task_released', { id, by });
  return t;
}

function endHold(t) {
  delete t.heldBy;
  delete t.heldSince;
}

export function setSeq(id, seq) {
  if (typeof seq !== 'number' || !isFinite(seq)) throw new Error(`bad seq ${seq}`);
  const t = findTask(id);
  if (!t) throw new Error(`no task ${id}`);
  const from = t.seq;
  t.seq = seq;
  appendLog(t, `seq ${from ?? 'none'} -> ${seq}`);
  saveTask(t);
  appendEvent('task_resequenced', { id, from, to: seq });
  return t;
}

// ---- reachable at defaults ---------------------------------------------------
// For five days in September 2026 the loop built about twenty video features,
// audited them and called them ready to try while every one sat behind a
// switch that was off by default, so the user opening a recording saw none of
// it. Walks switch features on in their setup, so every walk passed. Prose in
// the runner prompt did not stop it; this does: an app task is not done while
// every walk it names has to switch something on that a person running the
// release does not have on. The defaults come from the app's own list of
// switches (flag-defaults.mjs), never from what an audit or a runner says.

// The switch list the check reads: the repo's own, or for a queue pointed at a
// copy (a drill), the copy's when it carries one.
function catalogDefaults(release) {
  const local = join(REPO, 'Sources', 'PhotonzCore', 'FeatureCatalog.swift');
  return flagDefaults(release, existsSync(local) ? readCatalog(local) : readCatalog());
}

// The `flags` a walk's setup sets, or null when there is no such walk.
export function walkSetupFlags(name) {
  const file = join(REPO, 'Scripts', 'playtest', `${name}.json`);
  if (!existsSync(file)) return null;
  const walk = readJSON(file, {});
  return (walk && walk.setup && walk.setup.flags) || {};
}

// Whether `t` may be called done as far as reachability goes.
//   { refused, why, walks: [{ walk, forced: [...] }], release }
// Only an app task that names its walks is judged; a walk file that does not
// exist is left out rather than counted either way. One walk reaching the
// feature at defaults is enough, since the others may be about the old way.
export function reachCheck(t, { defaults = null } = {}) {
  const release = t.release === 'current' ? 'current' : 'next';
  const pass = (why = '') => ({ refused: false, why, walks: [], release });
  if ((t.area || 'app') !== 'app') return pass();
  if (typeof t.offByDefault === 'string' && t.offByDefault.trim()) return pass(`deliberately off by default: ${t.offByDefault.trim()}`);
  const names = Array.isArray(t.walks) ? t.walks : [];
  const flagsOn = defaults || catalogDefaults(release);
  const walks = names
    .map((walk) => ({ walk, setup: walkSetupFlags(walk) }))
    .filter((w) => w.setup !== null)
    .map(({ walk, setup }) => ({ walk, forced: forcedOn(setup, flagsOn) }));
  if (!walks.length || walks.some((w) => w.forced.length === 0)) return pass();
  const label = release === 'current' ? 'Photonz' : 'Next';
  const each = walks.map((w) => `${w.walk} turns on ${w.forced.join(', ')}`).join('; ');
  return {
    refused: true,
    why: `every walk this task names turns on a switch that is off for a person running ${label}: ${each}`,
    walks,
    release,
  };
}

// Say in so many words that a task's feature is meant to be off by default, so
// the reachability check lets it through. An empty reason takes it back.
export function setOffByDefault(id, why = '') {
  const t = findTask(id);
  if (!t) throw new Error(`no task ${id}`);
  const reason = String(why || '').trim();
  if (reason) t.offByDefault = reason; else delete t.offByDefault;
  appendLog(t, reason ? `deliberately off by default: ${reason}` : 'no longer said to be off by default');
  saveTask(t);
  appendEvent('task_off_by_default', { id, ...(reason ? { why: reason } : {}) });
  return t;
}

// ---- every difference from the mock names what settles it -------------------
// The runner prompt has said for weeks that a difference from the user's mock
// is fixed, filed or put on a card, never just written down. On 2026-10-02 and
// 10-03 four audits in a row listed differences in `rough` with a reason and
// nothing else, and the user's mocks were undercut quietly. So an app task is
// not done while an audit it wrote lists a difference from a mock that names
// no decision card (open or answered), no other task, no dated answer from the
// user and no written rule. The reading of the lines is mock-differences.mjs.

// The audits a task wrote: any written between its claim and now (or its
// finish, for a task already done), and the ones named in the note it is being
// closed with. Its notes and older log lines are left out on purpose: a task
// about an old audit quotes it as evidence, and must not be judged on it.
//   withLog: also the audits its own log names since it was claimed, for
//            reading a finished task back (mock-check), whose closing note is
//            in its log by then
export function auditsOfTask(t, note = '', { withLog = false } = {}) {
  const since = Date.parse(t.started || '');
  const until = t.status === 'done' && t.completed ? Date.parse(t.completed) + 60_000 : Infinity;
  const own = withLog && Number.isFinite(since)
    ? (t.log || []).filter((e) => e && Date.parse(e.t) >= since).map((e) => e.note)
    : [];
  const names = new Set(auditNamesIn([note, ...own].join('\n')).filter((n) => existsSync(join(AUDITS, n))));
  if (Number.isFinite(since)) {
    for (const n of listAudits()) {
      try {
        const at = statSync(join(AUDITS, n)).mtimeMs;
        if (at >= since && at <= until) names.add(n);
      } catch { /* raced with a write */ }
    }
  }
  return [...names].sort();
}

function isLiveCard(id) {
  const d = readJSON(join(DECISIONS, `${id}.json`));
  return !!d && d.status !== 'withdrawn';
}
function userAskedFor(t) {
  return t.source === 'user' || t.source === 'audit feedback'
    || /^created \((user|audit feedback)\)/.test(((t.log || [])[0] || {}).note || '');
}

// Every difference line in the given audits, judged for task `t` (or for no
// task at all when t is null).
//   [{ audit, index, line, settledBy }]
export function mockDifferencesIn(names, t = null) {
  const ctx = {
    card: isLiveCard,
    task: (id) => !!readTaskDetail(id),
    ownId: t ? t.id : '',
    userAsked: t ? userAskedFor(t) : false,
  };
  const out = [];
  for (const audit of names) {
    const a = readAudit(audit);
    if (!a) continue;
    for (const d of mockDifferences(a, ctx)) out.push({ audit, ...d });
  }
  return out;
}

// Whether `t` may be called done as far as the mock goes.
//   { refused, why, unsettled: [{ audit, index, line }], audits }
export function mockCheck(t, note = '') {
  const pass = (audits = []) => ({ refused: false, why: '', unsettled: [], audits });
  if ((t.area || 'app') !== 'app') return pass();
  const audits = auditsOfTask(t, note);
  const unsettled = mockDifferencesIn(audits, t).filter((d) => !d.settledBy);
  if (!unsettled.length) return pass(audits);
  return {
    refused: true,
    why: unsettled.map((d) => `${d.audit} rough line ${d.index + 1} ("${clip(d.line, 90)}") differs from the mock and names nothing that settles it`).join('; '),
    unsettled,
    audits,
  };
}
function clip(s, n) {
  const one = String(s).replace(/\s+/g, ' ').trim();
  return one.length > n ? one.slice(0, n - 1).trimEnd() + '…' : one;
}

// `checkReach` is the runner's path (queue.mjs status). The dashboard, where
// the user marks things by hand, and the sweep closing its own standing task
// do not go through it.
export function setStatus(id, status, note = '', { checkReach = false } = {}) {
  const t = findTask(id);
  if (!t) throw new Error(`no task ${id}`);
  // A status the queue does not know is refused before anything is written.
  // On 2026-09-23 `queue.mjs status <id>` (meant as "show me this task") wrote
  // `undefined` here: the task lost its status key, the history gained a
  // task_undefined event, and the task vanished from the dashboard.
  if (!STATUSES.includes(status)) {
    throw new Error(`"${status}" is not a task status. Use one of: ${STATUSES.join(', ')}`);
  }
  if (status === 'done' && checkReach && t.status !== 'done') {
    const reach = reachCheck(t);
    if (reach.refused) {
      appendLog(t, `not done yet: ${reach.why}`);
      saveTask(t);
      appendEvent('task_done_refused', { id, walks: reach.walks });
      throw new Error(`Not done: ${reach.why}.\n`
        + `A feature exists only if a person running ${reach.release === 'current' ? 'Photonz' : 'Next'} with default settings can reach it. Do one of these:\n`
        + `  - switch it on by default in Sources/PhotonzCore/FeatureCatalog.swift\n`
        + `  - name a walk that reaches it without switching anything on: node queue/bin/queue.mjs walks ${id} <walk> ...\n`
        + `  - if it is meant to stay off, say why: node queue/bin/queue.mjs off-by-default ${id} "<why>"`);
    }
  }
  if (status === 'done' && checkReach && t.status !== 'done') {
    const mock = mockCheck(t, note);
    if (mock.refused) {
      appendLog(t, `not done yet: ${mock.why}`);
      saveTask(t);
      appendEvent('task_done_refused', { id, mockDifferences: mock.unsettled.map((d) => ({ audit: d.audit, line: d.index + 1 })) });
      throw new Error(`Not done: an audit lists a difference from the mock that nobody has been asked about.\n`
        + mock.unsettled.map((d) => `  - ${d.audit}, rough line ${d.index + 1} ("${clip(d.line, 100)}"): name the decision card or task that settles this difference in the line itself, or fix it and take the line out.`).join('\n') + '\n'
        + `A difference from the user's mock is fixed in this task, filed as its own task, or put to the user on a card (queue.mjs decision). Name the one that covers it in the line itself:\n`
        + `  - a card: its decision id; a task: its id (queue.mjs search to find one, addjson to file one)\n`
        + `  - the user's own answer: "your call on <YYYY-MM-DD>"; a written rule: "UX-PATTERNS §<n>"\n`
        + `Check before trying again: node queue/bin/queue.mjs mock-check ${id}`);
    }
  }
  // Blocking is only ever the answer to a question that is still open. If the
  // question has already been answered, blocking strands the task: nothing
  // returns a task to the queue except an answer, so it waits forever on
  // something that already happened.
  if (status === 'blocked') {
    // Work that already ended stays ended. A runner that marks a task waiting
    // after the task was retired (or finished) is reporting a world that moved
    // on without it, and honouring that write would resurrect a task the user
    // turned down.
    if (t.status === 'done' || t.status === 'dropped') {
      const was = t.status;
      appendLog(t, `a late "waiting" note arrived after this task was already ${was}${note ? `: ${note}` : ''}. It stays ${was}.`);
      saveTask(t);
      appendEvent('task_block_ignored', { id, status: was, ...(note ? { note } : {}) });
      return t;
    }
    const settled = settleAnsweredBlock(t, note);
    if (settled) return settled;
  }
  const prev = t.status;
  // The same status again with nothing to say changes nothing, so nothing is
  // written and the history does not pretend something happened.
  if (prev === status && !note) return t;
  t.status = status;
  // Any status but in_progress is the holder handing the task back.
  if (t.heldBy && status !== 'in_progress') {
    appendLog(t, `${t.heldBy} handed it back as ${status}`);
    endHold(t);
  }
  // Moving a parked task anywhere else un-parks it and gives it a clean slate,
  // so the dashboard's "put it back in the queue" really is a fresh start.
  if (t.parked && status !== 'blocked') { t.parked = false; t.parkReason = ''; t.failures = 0; }
  if (note) appendLog(t, note);
  if (status === 'done') t.completed = now();
  // Blocked with no card at all is the other way a task goes quiet. It is not
  // safe to auto-unblock (there is no answer to act on), so say it out loud in
  // the history where the dashboard and the next reader will see it. A card
  // that was taken down is not a question either, so it lands here too, and
  // the line says which of the two happened rather than claiming nobody asked.
  const cards = status === 'blocked' ? decisionsFor(t.id) : [];
  const noQuestion = status === 'blocked' && !cards.some(isOpenQuestion);
  if (noQuestion) {
    appendLog(t, cards.length
      ? 'waiting, but every question on this task was taken down without an answer. Nothing returns a task to the queue except an answer, so this will sit here until someone opens a new question.'
      : 'waiting, but no decision card was opened against this task. Nothing returns a task to the queue except an answer, so this will sit here until someone opens one.');
  }
  saveTask(t);
  appendEvent(`task_${status}`, { id, from: prev, ...(note ? { note } : {}), ...(noQuestion ? { noQuestion: true } : {}) });
  return t;
}

// ---- answered-while-working -------------------------------------------------
// A runner works from a copy of the world that goes stale the moment it starts.
// On 2026-09-02 the user answered the tool bar card at 15:24:11 and the runner,
// still finishing up, wrote its `blocked` status at 15:24:36. That left a task
// with no open question, an empty blockedBy, and an answer nobody ever read: the
// dashboard showed it waiting, and readyTasks would never hand it back. The two
// helpers below are the repair, used both when the late write arrives
// (setStatus) and as a sweep for anything already in that state (guardStuck).
// `all` lets a caller with many tasks to check read the decision files once.
function decisionsFor(taskId, all = null) {
  return (all || readDecisions()).filter((d) => d.taskId === taskId);
}
// A card that was taken down is not a question any more. Nobody answered it, so
// there is nothing to act on, and it must never hold a task open the way a
// pending one does: leaving it in this test would freeze a task forever once
// its OTHER question was answered. Everything that asks "is a question still
// open on this task" reads through here.
const isOpenQuestion = (d) => d.status !== 'withdrawn';
const openDecisionsFor = (taskId, all = null) => decisionsFor(taskId, all).filter(isOpenQuestion);
const chosenOption = (d) => (d && d.status === 'resolved' && d.answer)
  ? ((d.options || []).find((o) => o && o.id === d.answer.choice) || null) : null;
const labelOf = (d) => (chosenOption(d) || {}).label || (d.answer || {}).choice || 'the answer';

// If every question on this task is already answered, apply the answer instead
// of leaving the task waiting. Returns the settled task, or null when there is
// a real open question (or no question at all) and blocking is correct.
function settleAnsweredBlock(t, note = '', reason = 'answered while this was still being worked on', allDecisions = null) {
  if (t.status === 'done' || t.status === 'dropped') return null;
  // A parked task is blocked because runners keep dying on it, not because a
  // question is open. Answering some old card on it must not put it back in
  // front of the loop that could not finish it.
  if (t.parked) return null;
  const mine = openDecisionsFor(t.id, allDecisions);
  if (!mine.length || mine.some((d) => d.status !== 'resolved')) return null;
  const declined = mine.find((d) => (chosenOption(d) || {}).declines);
  const prev = t.status;
  endHold(t);
  if (note) appendLog(t, note);
  t.blockedBy = (t.blockedBy || []).filter((b) => !mine.some((d) => d.id === b));
  if (declined) {
    // The answer was "do not build this". Blocking (or unblocking) now would
    // resurrect work the user turned down.
    t.status = 'dropped';
    t.parked = false;
    t.parkReason = '';
    appendLog(t, `${reason}: "${labelOf(declined)}" means this should not be built, so the task is retired rather than left waiting.`);
    saveTask(t);
    appendEvent('task_dropped', { id: t.id, from: prev, decision: declined.id, note: `declined: ${labelOf(declined)}` });
    return t;
  }
  // readDecisions sorts newest card first; what matters here is which ANSWER came
  // last. Sorting on the resolved stamp alone left that to chance: two answers
  // landing in the same millisecond compared equal, the stable sort kept
  // readDecisions' newest-first order, and .pop() then quoted the OLDER answer.
  // Within one process the monotonic `now` above already rules a tie out, and
  // that is what actually fixes this. The fallbacks are for the one case it
  // cannot cover, two separate writers sharing a clock tick: card-opened order
  // is the best remaining signal, and the id after it only guarantees the answer
  // is the SAME on every run rather than a coin flip on file read order.
  const lastAnswerFirst = (a, b) =>
    ((a.answer || {}).resolved || '').localeCompare((b.answer || {}).resolved || '')
    || (a.created || '').localeCompare(b.created || '')
    || String(a.id).localeCompare(String(b.id));
  const answered = [...mine].sort(lastAnswerFirst).pop();
  t.status = 'pending';
  appendLog(t, `${reason}: the answer was "${labelOf(answered)}", so this goes back in the queue with it rather than waiting on a question that is settled.`);
  saveTask(t);
  appendEvent('task_unblocked', { id: t.id, decision: answered.id, reconciled: true });
  return t;
}

// Every pending task whose deps are all done, in claim order.
// ---- tasks that need somebody at the Mac ------------------------------------
// A few tasks can only be answered with the screen unlocked. Confirming that
// File ▸ Save is not greyed out after a trim is the one that forced this: a
// locked Mac gives the app no key window, SwiftUI then leaves every
// window-scoped command dimmed and empty whatever the document says, and the
// walk that reads the menu is refused rather than believed
// (Sources/PhotonzCore/PlaytestLockSafety.swift).
//
// Before this, such a task had two endings and both were bad. Marked `blocked`
// with no decision card it stranded: nothing but an answer returns a task to
// the queue, and witness-the-capture-dim-in-another-tool-on-an-un sat that way
// from 2026-09-03 to 2026-09-05 until a triage pass noticed by hand. Left
// `pending` it spun: the loop re-claimed it every pass and burned a runner
// cycle re-discovering the same lock.
//
// So a task may say `"waitsForUnlockedScreen": true`. It stays pending, it
// stays visible, and it is simply not READY while the screen is locked, which
// means it comes back by itself the moment somebody logs in.
const SCREEN_CACHE_MS = 5000;
let screenCache = { at: 0, locked: false };

// Whether the Mac's screen is locked right now, the same reading
// queue/bin/sweep.sh takes. FAIL-OPEN on purpose: anything unexpected reads as
// unlocked, so a broken lock check can only ever let a task run, never hide one
// forever. PHOTONZ_SCREEN_LOCKED overrides it for drills.
export function screenIsLocked() {
  const forced = process.env.PHOTONZ_SCREEN_LOCKED;
  if (forced != null && forced !== '') return forced === '1' || forced === 'true';
  const t = Date.now();
  if (t - screenCache.at < SCREEN_CACHE_MS) return screenCache.locked;
  let locked = false;
  try {
    const out = execFileSync('ioreg', ['-n', 'Root', '-d1', '-a'], { encoding: 'utf8', timeout: 4000 });
    const at = out.indexOf('CGSSessionScreenIsLocked');
    locked = at >= 0 && /^\s*<true\/>/.test(out.slice(at + 'CGSSessionScreenIsLocked</key>'.length));
  } catch {
    locked = false;
  }
  screenCache = { at: t, locked };
  return locked;
}

// Throws away the cached reading so a drill can watch the real one happen twice.
export function forgetScreenReading() { screenCache = { at: 0, locked: false }; }

// Why this task is pending and not ready, or null when nothing is holding it.
export function waitingForScreen(t) {
  // Only ever true of a task that is WAITING. One being worked on, or finished,
  // is not being held back by anything, and saying so on its row would read as
  // the loop refusing to touch it.
  return t && t.status === 'pending' && t.waitsForUnlockedScreen && screenIsLocked()
    ? 'waiting for somebody at the Mac: this one can only be answered with the screen unlocked'
    : null;
}

// ---- at most three passes a day --------------------------------------------
// The user, 2026-11-02: one task (Ask's component sheet) was claimed five times
// and worked for about seven hours in a day, each runner putting it back to
// pending because a judged bar was not quite reached. A task the loop has
// claimed MAX_PASSES_A_DAY times since local midnight is not ready again until
// tomorrow; the user can still hand it over by hand (`status <id> pending` does
// not reset the count, `hold` and working it in a window are unaffected).
export const MAX_PASSES_A_DAY = Math.max(1, Number(process.env.PHOTONZ_MAX_PASSES_A_DAY) || 3);
// A claim whose runner was refused within two minutes (a usage limit, a lost
// sign-in) did no work and is not a pass. On 2026-11-18 the weekly limit spent
// every focus task's three passes in seconds each, so when the limit lifted
// that evening the loop skipped all of them and worked six hours further down
// the queue. A task that keeps dying fast is parked by its failure count.
export const REFUSED_WITHIN_MS = 120 * 1000;
export function passesToday(t, at = new Date()) {
  const midnight = new Date(at); midnight.setHours(0, 0, 0, 0);
  const log = Array.isArray(t.log) ? t.log : [];
  return log.filter((e, i) => {
    if (!(e && e.note === 'claimed by go loop' && e.t && new Date(e.t) >= midnight)) return false;
    const next = log[i + 1];
    const refused = next && next.t && /^runner (failed|could not sign in)/.test(next.note || '')
      && new Date(next.t) - new Date(e.t) <= REFUSED_WITHIN_MS;
    // A runner a person stopped (queue/bin/stop-runner.sh logs it) is not a
    // pass either: on 2026-11-29 the intake window stopped the music task on
    // the user's word to put the reels first, and the cap then kept that task
    // waiting for tomorrow while lower tasks ran.
    const end = log.findIndex((x, j) => j > i && x && x.note === 'claimed by go loop');
    // Nor is one its runner set down for something of the person's (setDown).
    const stopped = log.slice(i + 1, end === -1 ? undefined : end)
      .some((x) => x && (/^Runner stopped by a person/.test(x.note || '') || SET_DOWN.test(x.note || '')));
    return !refused && !stopped;
  }).length;
}
export function cappedForToday(t, at = new Date()) {
  return t && t.status === 'pending' && passesToday(t, at) >= MAX_PASSES_A_DAY
    ? `worked ${MAX_PASSES_A_DAY} times today: waits until tomorrow, or for you`
    : null;
}

// The order the loop claims in: priority, then seq, then oldest first.
const inLine = (a, b) => PRIORITIES.indexOf(a.priority) - PRIORITIES.indexOf(b.priority)
  || (a.seq ?? Infinity) - (b.seq ?? Infinity) || (a.created || '').localeCompare(b.created || '');

export function readyTasks(tasks = readAllTasks()) {
  const doneIds = new Set(tasks.filter((t) => t.status === 'done').map((t) => t.id));
  // `!t.heldBy` is belt and braces: a held task is in_progress, but a hand edit
  // to pending that kept the holder must still not hand it to the loop.
  const ready = tasks.filter((t) => t.status === 'pending' && !t.heldBy && (t.deps || []).every((d) => doneIds.has(d))
    && !waitingForScreen(t) && !cappedForToday(t));
  ready.sort(inLine);
  return ready;
}

// Pick the highest-priority pending task whose deps are all done and claim it.
export function claimNext(pid = null) {
  const ready = readyTasks();
  if (!ready.length) return null;
  const t = ready[0];
  t.status = 'in_progress';
  t.started = now();
  appendLog(t, 'claimed by go loop');
  // Files a previous attempt at THIS task left behind are handed back here, in
  // its own log, rather than being found by accident in the working tree by
  // whoever came next.
  handLeftovers(t);
  saveTask(t);
  appendEvent('task_started', { id: t.id, title: t.title, priority: t.priority });
  writeStatus({ state: 'running', task: { id: t.id, title: t.title, priority: t.priority, file: t.file }, note: 'working', pid });
  return t;
}

// ---- something the person filed is ahead -------------------------------------
// The loop looks at the queue only between tasks, and on 2026-12-22 one task
// ran for 22 h 40 min: the person's "EXTREMLY laggy", put at the head of the
// line at 19:56, waited 11 hours with nobody on it, and so did the 5am digest.
// So a runner asks (queue.mjs ahead, after every commit and at least hourly;
// its own notes tell it too), and when the answer is yes it lands or leaves what
// it has and sets its task down (queue.mjs set-down). The loop puts uncommitted
// files away under the task's name and gives them back when it is claimed again.
export const STEERING_MS = 3600 * 1000;
export const DIGEST_LATE_HOURS = 2;   // a task about to end is not stopped for the digest
// The person's words on a task, as the intake window and the notes box write
// them. A runner's own "The user's note is fixed" or "USER NOTE answered" is not.
const PERSON_NOTE = /^(?:THE )?USER\b(?!['’-])(?! NOTES? (?:answer|fixed|met|done|carried))|^(?:The )?[Uu]ser,? \d{4}-/;
const SET_DOWN = /^Set down for /;

// Today's digest, when it is late and only because this task has been held
// since before it was due. A task claimed after that is not what it waits on.
function digestWaitsOn(held, at) {
  const due = new Date(at);
  due.setHours(Number(process.env.PHOTONZ_DIGEST_HOUR || 5), 0, 0, 0);
  const pad = (n) => String(n).padStart(2, '0');
  const file = `${due.getFullYear()}-${pad(due.getMonth() + 1)}-${pad(due.getDate())}.md`;
  return new Date(held.started || at) < due && at - due >= DIGEST_LATE_HOURS * 3600 * 1000 && !existsSync(join(DIGESTS, file));
}

// Whether the task a runner holds should be set down now, and for what.
// { ahead, by: <task id> | 'digest' | null, line } with line for the runner.
export function whatIsAhead(id = null, at = new Date()) {
  const no = (line) => ({ ahead: false, by: null, line });
  const heldId = id || (readStatus().task || {}).id;
  if (!heldId) return no('no task is held by the loop');
  const tasks = readAllTasks();
  const held = tasks.find((t) => t.id === heldId);
  if (!held) throw new Error(`no task ${heldId}`);
  if (held.status !== 'in_progress' || held.heldBy) return no(`${held.id} is not in a loop runner's hands`);
  // A task whose three passes were spent when this one was claimed came back by
  // the clock at midnight, not by anything the person did.
  // The person asked the loop to wrap up and pause (requestPause). It outranks
  // their steering: a pause is the later word.
  if (pauseRequested()) {
    return { ahead: true, by: 'pause',
      line: `the person asked the loop to wrap up and pause. Start nothing new. If ${held.id} is within a few minutes of done, finish it. Otherwise: commit what is finished and green, leave the rest uncommitted (the loop keeps it for this task), then run: node queue/bin/queue.mjs set-down ${held.id} "<where it stopped, what is next>" and end your turn.` };
  }
  const theirs = readyTasks(tasks).find((t) => inLine(t, held) < 0 && userAskedFor(t)
    && !(held.started && cappedForToday(t, new Date(held.started))));
  const digest = !theirs && digestWaitsOn(held, at);
  if (!theirs && !digest) return no(`nothing the person filed is ahead of ${held.id}; carry on`);
  const steered = (held.log || []).some((e) => e && PERSON_NOTE.test(e.note || '') && at - new Date(e.t) < STEERING_MS && new Date(e.t) <= at);
  if (steered) return no(`${theirs ? theirs.id : 'the daily digest'} is waiting, but the person is steering ${held.id} (their note in its log is under an hour old); carry on`);
  const what = theirs ? `the person filed "${theirs.title}" (${theirs.id}) and it is ahead of ${held.id}`
    : `today's digest is late, waiting on ${held.id}`;
  return { ahead: true, by: theirs ? theirs.id : 'digest',
    line: `${what}. Within the hour: commit what is finished and green, leave the rest uncommitted (the loop keeps it for this task), then run: node queue/bin/queue.mjs set-down ${held.id} "<where it stopped, what is next>" and end your turn.` };
}

// The person's "wrap up and pause": the task in hand is told to reach a clean
// stop (whatIsAhead), and go-loop.sh stops before it claims another. The loop
// takes the request down as it stops, and a fresh start clears a stale one.
const PAUSE_FILE = join(QUEUE, 'pause-requested');
export const pauseRequested = () => existsSync(PAUSE_FILE);
export function requestPause(at = new Date()) {
  writeFileSync(PAUSE_FILE, `${at.toISOString()}\n`);
  appendEvent('pause_requested', {});
}
export function clearPause() { rmSync(PAUSE_FILE, { force: true }); }

// Hand a held task back because something of the person's is ahead of it. Only
// then: anywhere else it would be a way round the three passes a day, which a
// pass that ends here does not spend.
export function setDown(id, where = '', at = new Date()) {
  if (!id || !String(where).trim()) throw new Error('usage: queue.mjs set-down <id> "<where it stopped, what is next>"');
  const { ahead, by, line } = whatIsAhead(id, at);
  if (!ahead) throw new Error(`Not set down: ${line}`);
  const t = findTask(id);
  t.status = 'pending';
  appendLog(t, `Set down for ${by === 'digest' ? 'the daily digest' : by === 'pause' ? 'the pause the person asked for' : by}: ${String(where).trim()}`);
  saveTask(t);
  appendEvent('task_set_down', { id, for: by });
  return t;
}

// ---- a second pair of eyes --------------------------------------------------
// A task that changed the app is tried by an agent that did not build it
// before it counts as done (queue/bin/second-look.mjs). The state is on the
// task: `secondLook.owed` from the moment its code lands, so a loop that is
// stopped, reloaded or killed between a runner and its look still owes it, and
// `secondLook.looks`, what each tester answered.
export const SECOND_LOOK_ROUNDS = 2;
const LOOKS_KEPT = 6, MOST_FILED = 3;

export function oweSecondLook(id, files = 0) {
  const t = findTask(id);
  if (!t) return null;
  t.secondLook = { looks: [], sentBack: 0, ...(t.secondLook || {}), owed: true, files };
  saveTask(t);
  return t;
}
export function nextSecondLook(tasks = readAllTasks()) {
  const row = tasks.filter((t) => t.status === 'done' && t.secondLook && t.secondLook.owed)
    .sort((a, b) => (a.completed || '').localeCompare(b.completed || ''))[0];
  return row ? findTask(row.id) : null;
}
export const secondLookRound = (t) => ((t.secondLook || {}).sentBack || 0) + 1;
// What the round before this one found, for the next tester to look at first.
export function lastFindings(t) {
  const L = t.secondLook || {};
  if (!L.sentBack) return [];
  const last = (L.looks || []).filter((l) => l.verdict === 'sent_back').pop();
  return ((last || {}).findings || []).filter((f) => f.kind !== 'rough');
}

const firstSentence = (s, n = 110) => clip(String(s || '').split(/(?<=[.!?])\s/)[0].replace(/[.!?]+$/, ''), n);
const findingLine = (f, i) => `${i + 1}. ${f.what} Expected: ${f.expected} To see it: ${f.how}${f.picture ? ` Picture: queue/audits/${f.picture}` : ''}`;

// Act on what a tester answered. A tester that ran out of time after writing
// down something wrong still sent it back: each fault was seen twice and kept
// with its picture as it was found. One that said nothing leaves the task done
// and says, where the dashboard counts it, that nobody tried it.
export function recordSecondLook(id, result) {
  const t = findTask(id);
  if (!t) throw new Error(`no task ${id}`);
  const L = t.secondLook = { looks: [], sentBack: 0, ...(t.secondLook || {}), owed: false };
  const wrong = (result.findings || []).filter((f) => f.kind !== 'rough');
  const rough = (result.findings || []).filter((f) => f.kind === 'rough');
  const answered = result.answer && result.answer.verdict;
  const verdict = answered === 'sent_back' || (!answered && wrong.length) ? 'sent_back' : answered || 'untried';
  const says = (result.answer && result.answer.says) || (verdict === 'sent_back' ? firstSentence(wrong[0].what) : result.why || '');
  const round = L.sentBack + 1;
  L.looks = [...L.looks, {
    at: now(), round, verdict, says, findings: result.findings || [],
    ...(result.answer ? { workedOn: result.answer.workedOn, moves: result.answer.moves } : { outcome: result.outcome }),
    minutes: result.minutes ?? null, tokens: result.tokens ?? null, usd: result.usd ?? null, actions: result.actions ?? 0,
  }].slice(-LOOKS_KEPT);
  if (rough.length) appendLog(t, `A second pair of eyes also noticed, not worth sending back: ${rough.map(findingLine).join(' ')}`);

  let line;
  const filed = [];
  if (verdict !== 'sent_back') {
    L.sentBack = 0;
    line = verdict === 'works' ? `Tried by a second pair of eyes, and it works: ${says}`
      : verdict === 'nothing_to_try' ? `A second pair of eyes found nothing to try by hand here: ${says}`
        : `NOT tried by a second pair of eyes: ${says}. It stays done on the builder's word.`;
    appendLog(t, line);
    saveTask(t);
  } else if (round < SECOND_LOOK_ROUNDS) {
    L.sentBack = round;
    line = `SENT BACK by a second pair of eyes (round ${round} of ${SECOND_LOOK_ROUNDS}): ${says} ${wrong.map(findingLine).join(' ')}`;
    saveTask(t);
    setStatus(id, 'pending', `${line} See each one yourself first. One that is not a fault gets a line here saying why, with a picture.`);
  } else {
    // Twice is enough. What is left becomes work of its own, unless this task
    // was itself filed that way: then it is written down here and stops.
    L.sentBack = 0;
    if (!t.fromSecondLook) {
      for (const f of wrong.slice(0, MOST_FILED)) {
        const title = firstSentence(f.expected).split(/\s+/).length >= 3 ? firstSentence(f.expected) : firstSentence(f.what);
        const n = draftTask({
          title, goal: `${f.what} ${f.expected}`, epic: t.epic, priority: 'p1-high', release: t.release, area: t.area, source: 'second look',
          acceptance: [`Seen first as it is: ${f.how}`, `Then done again the same way: ${f.expected}`, 'A test fails on today\'s app and passes after'],
          notes: `Left after two rounds of a second pair of eyes on ${t.id}. Picture: queue/audits/${f.picture || '(none)'}`,
        });
        n.fromSecondLook = t.id;
        saveTask(n);
        appendEvent('task_created', { id: n.id, priority: n.priority, title: n.title });
        filed.push(n.id);
      }
    }
    const over = t.fromSecondLook ? wrong : wrong.slice(MOST_FILED);
    line = `Sent back twice, so it closes with what is left ${filed.length ? `filed as ${filed.join(', ')}` : 'written here'}: ${says}`
      + (over.length ? ` Not filed: ${over.map(findingLine).join(' ')}` : '');
    appendLog(t, line);
    saveTask(t);
  }
  appendEvent('second_look', { id, verdict, round, says, minutes: result.minutes ?? null, tokens: result.tokens ?? null, usd: result.usd ?? null, ...(filed.length ? { filed } : {}) });
  return { verdict, line, filed };
}

// The dashboard's one line: of the features tried in a week, how many went
// back, and why.
export function secondLookState(tasks = readAllTasks(), days = 7) {
  const since = new Date(Date.now() - days * 86400 * 1000).toISOString();
  const rows = tasks.map((t) => ({ t, looks: ((t.secondLook || {}).looks || []).filter((l) => l.at >= since) })).filter((r) => r.looks.length);
  const tried = rows.filter((r) => r.looks.some((l) => l.verdict === 'works' || l.verdict === 'sent_back'));
  const back = tried.filter((r) => r.looks.some((l) => l.verdict === 'sent_back'));
  const untried = rows.filter((r) => r.looks[r.looks.length - 1].verdict === 'untried');
  const reasons = back.map((r) => ({ id: r.t.id, title: r.t.title, ...r.looks.filter((l) => l.verdict === 'sent_back').pop() }))
    .sort((a, b) => b.at.localeCompare(a.at)).map((l) => ({ id: l.id, title: l.title, at: l.at, says: l.says }));
  const all = rows.flatMap((r) => r.looks);
  const sum = (k) => all.reduce((n, l) => n + (l[k] || 0), 0);
  const waiting = tasks.filter((t) => t.status === 'done' && t.secondLook && t.secondLook.owed).length;
  const line = !rows.length ? '' : `${back.length} of ${tried.length} feature${tried.length === 1 ? '' : 's'} sent back this week`
    + (untried.length ? `, ${untried.length} not tried` : '') + (reasons.length ? `. Latest: ${firstSentence(reasons[0].says, 140)}` : '');
  return { days, tried: tried.length, sentBack: back.length, untried: untried.length, waiting, reasons: reasons.slice(0, 8), line,
    looks: all.length, minutes: Math.round(sum('minutes')), tokens: sum('tokens'), usd: Math.round(sum('usd') * 100) / 100 };
}

// ---- runner failures --------------------------------------------------------
// On 2026-08-23 the monthly spend limit killed every runner the instant it
// started. The loop treated "runner exited" as "task finished", reset the task
// to pending, re-claimed it, and did that 3,959 times in 13 hours while the
// dashboard read Running the whole way. The rules below make a dead runner a
// first-class failure: it gets recorded, retried more slowly each time, and
// eventually stops being retried at all.
export const MAX_TASK_FAILURES = 3;   // consecutive failures of ONE task before it is parked
export const UNHEALTHY_AT = 2;        // consecutive failures before the loop reports unhealthy
const DEFAULT_BACKOFF = [30, 120, 300, 900, 1800]; // seconds before the next claim, per failure
// Split first, drop blanks, THEN parse: an unset var splits to [''] and Number('')
// is 0, which would silently mean "no backoff at all" — the exact bug this file exists to fix.
const ENV_BACKOFF = (process.env.PHOTONZ_BACKOFF_STEPS || '')
  .split(',').map((n) => n.trim()).filter(Boolean)
  .map(Number).filter((n) => isFinite(n) && n >= 0);
export const BACKOFF_STEPS = ENV_BACKOFF.length ? ENV_BACKOFF : DEFAULT_BACKOFF;

const cleanError = (s) => String(s || '').replace(/\s+/g, ' ').trim().slice(0, 400);

// The agent CLI's own words for the refusals it reports as a success: the
// message on stderr (and in the stream), a "success" result, exit 0. Each is
// an environment failure, not the work's: the run did nothing, whichever task
// it was for, and only something outside the loop cures it.
//
//   signin  2026-08-26 to 2026-09-01 every runner printed this; the exit-code
//           rule said ok, nine digests were stubbed as failed, and nothing on
//           the dashboard said why. Cure: a person signs in.
//   spend   2026-08-26 05:38 the digest run printed this, exited 0, and the
//           day was written up as a failed digest while the loop read
//           healthy. Cure: the limit resets (the message says when) or someone
//           raises it.
//
// `note` is the status.json wording while it lasts; `fix` is what the
// dashboard and the loop window tell the person to do.
export const SIGN_IN_PATTERN = /failed to authenticate|oauth session expired|not logged in|please run \/login|invalid api key|authentication[_ ]error/i;
// 2026-12-04 19:59 to 2026-12-05 08:26 the CLI printed "You've hit your weekly
// limit · resets 12am (America/Los_Angeles)", which none of these words
// matched: 28 refusals read as a plain unhealthy loop, nobody was told, and
// each retry left a task-records commit behind. "weekly limit" and "hit your
// ... limit" cover that wording and its daily or session cousins.
export const SPEND_LIMIT_PATTERN = /spend limit|credit balance is too low|usage limit (?:reached|exceeded|hit)|(?:weekly|daily|session|5-hour) limit|hit your (?:\w+ )?limit/i;
export const ENVIRONMENT_SIGNATURES = [
  {
    id: 'signin',
    pattern: SIGN_IN_PATTERN,
    label: 'Sign-in needed',
    note: 'sign-in needed: the agent could not authenticate',
    fix: 'Run `claude` in a terminal and log in. The loop retries on its own.',
  },
  {
    id: 'spend',
    pattern: SPEND_LIMIT_PATTERN,
    label: 'Spend limit hit',
    note: 'spend limit hit: the agent refused to run',
    fix: 'Wait for the reset the message names, or raise the limit. The loop retries on its own.',
  },
];
const stripAnsi = (s) => String(s || '').replace(/\x1b\[[0-9;]*m/g, '');
// Lines stream-format.mjs writes, not the CLI: a tool call, the result banner,
// the session line. They are the runner talking, and a runner is free to quote
// a refusal word for word — filing a task called "A loop stalled on the spend
// limit reaches the person" is what set this trap off on 2026-09-12. The phrase
// patterns above stay broad on purpose (a wording we have not seen yet should
// still be caught); precision comes from WHO wrote the line, not from how the
// sentence is worded.
const TOOL_LINE = /^▸/;
const isFormatterLine = (line) => TOOL_LINE.test(line) || /^■/.test(line) || /^session .+ started$/.test(line);
export const environmentSignature = (text) => {
  const line = stripAnsi(text).trim();
  if (isFormatterLine(line)) return null;
  return ENVIRONMENT_SIGNATURES.find((sig) => sig.pattern.test(line)) || null;
};
export const isSignInFailure = (text) => environmentSignature(text)?.id === 'signin';
export const isSpendLimitFailure = (text) => environmentSignature(text)?.id === 'spend';
export const isEnvironmentFailure = (text) => !!environmentSignature(text);
export const SIGN_IN_HINT = 'Sign-in needed: run `claude` in a terminal and log in. The loop retries on its own.';

// ---- telling the person who can clear a stall -------------------------------
// A refusal only a person can cure (the spend limit, a sign-in) is handled
// perfectly by the loop except for one thing: reach. It says so in its own
// terminal window and in the dashboard hero, and if nobody is looking at
// either, the build stops for days. It did: the last task finished
// 2026-09-09T17:37Z and the next 2026-09-12T08:26Z, sixty two hours later,
// with 128 consecutive refusals recorded thirty minutes apart and two daily
// digests never written.
//
// This decides WHEN to leave the window, and the whole answer is "rarely":
// once when the stall starts, and once more for each day it survives. One
// notification per retry would have been a hundred and twenty eight of them,
// which is a worse silence than no notification at all.
export const STALL_RENOTICE_SECONDS = Number(process.env.PHOTONZ_STALL_RENOTICE || 86400);
// prev = the stall record on status.json, reason = signin|spend|null for this run.
// Returns the record to store, whether to tell the person now, and how long the
// stall has been going, in whole hours.
export function advanceStall(prev, reason, at = now()) {
  const record = (prev && typeof prev === 'object' && prev.reason) ? prev : null;
  if (!reason) return { stall: null, notify: false, hours: 0 };
  const t = Date.parse(at);
  // A different refusal is a different stall: the person is told again because
  // what they have to do has changed (raise a limit, versus log in).
  if (!record || record.reason !== reason) {
    return { stall: { reason, since: at, notifiedAt: at, notices: 1, attempts: 1 }, notify: true, hours: 0 };
  }
  const since = Date.parse(record.since) || t;
  const last = Date.parse(record.notifiedAt) || since;
  const due = (t - last) / 1000 >= STALL_RENOTICE_SECONDS;
  return {
    stall: {
      // the presence fields ride along untouched: a retry says nothing about
      // whether the person is at the Mac (see advancePresence)
      ...record,
      reason,
      since: record.since,
      notifiedAt: due ? at : record.notifiedAt,
      notices: (record.notices || 0) + (due ? 1 : 0),
      attempts: (record.attempts || 0) + 1,
    },
    notify: due,
    hours: Math.max(0, Math.floor((t - since) / 3600000)),
  };
}

// The once-a-day rule has one hole, and on 2026-09-30 the loop fell straight
// through it: the stall started at 22:05, its one notice went out to an empty
// room, and the person came back to the Mac the next day with nothing waiting
// to tell them. The loop sat on 39 sign-in refusals for twenty hours until they
// happened to log in that evening. A notice only works if it lands while
// somebody is there, so a stall also tells the person the first time they come
// back to the Mac after being away.
//
// "Away" is the same reading the walks use (HIDIdleTime, via person-at-mac.sh):
// no keyboard, mouse or trackpad input for STALL_AWAY_SECONDS. Fifteen minutes,
// the whole walk set's absence, so somebody reading a long page at the Mac is
// not "back" every time they touch the trackpad. Returning is the first reading
// below that after one at or above it. One notice per return, never one per
// reading, and none at all with no stall on record.
export const STALL_AWAY_SECONDS = Number(process.env.PHOTONZ_STALL_AWAY || 900);
// prev = the stall record on status.json, idle = seconds since the last input
// (null when there was no reading). Returns the record to store, whether it
// changed, whether to tell the person now, and how long the stall has run.
export function advancePresence(prev, idle, at = now()) {
  const record = (prev && typeof prev === 'object' && prev.reason) ? prev : null;
  if (!record) return { stall: null, changed: false, notify: false, hours: 0 };
  const t = Date.parse(at);
  const since = Date.parse(record.since) || t;
  const hours = Math.max(0, Math.floor((t - since) / 3600000));
  const reading = Number(idle);
  if (idle === null || idle === undefined || idle === '' || !Number.isFinite(reading)) {
    return { stall: record, changed: false, notify: false, hours };
  }
  if (reading >= STALL_AWAY_SECONDS) {
    if (record.away) return { stall: record, changed: false, notify: false, hours };
    return { stall: { ...record, away: true, awaySince: new Date(t - reading * 1000).toISOString() }, changed: true, notify: false, hours };
  }
  if (!record.away) return { stall: record, changed: false, notify: false, hours };
  const { awaySince, ...rest } = record;
  return {
    stall: { ...rest, away: false, returnedAt: at, returnNotices: (record.returnNotices || 0) + 1 },
    changed: true, notify: true, hours,
  };
}

// What a finished runner's output meant: the one line worth keeping as its
// error, and whether the CLI itself refused to run (sign-in, spend limit).
//
// The verdict is made HERE, with the whole output in view, and carried forward;
// re-reading a single line later cannot tell the two apart. Two channels, two
// rules:
//
//   stderr  the CLI's own. Nothing a runner does writes to it, so a refusal
//           there is a refusal, wherever in the file it sits.
//   stdout  the runner's formatted stream. It carries a refusal only when the
//           runner never got to work: one tool call anywhere means the CLI let
//           it run, so whatever it said about spend limits it was quoting, not
//           hitting. A real refusal is the whole stream (2026-08-26: session
//           line, the message, done) and it reaches stderr as well.
export function classifyRunnerOutput(stderrText = '', stdoutText = '') {
  const lines = (s) => stripAnsi(s).split('\n').map((l) => l.trim()).filter(Boolean);
  const err = lines(stderrText);
  const out = lines(stdoutText);
  const refusal = err.find(isEnvironmentFailure)
    || (out.some((l) => TOOL_LINE.test(l)) ? null : out.find(isEnvironmentFailure))
    || null;
  if (refusal) return { line: refusal, reason: environmentSignature(refusal).id };
  return { line: (err.length ? err[err.length - 1] : out[out.length - 1]) || '', reason: null };
}
export const pickRunnerError = (stderrText = '', stdoutText = '') => classifyRunnerOutput(stderrText, stdoutText).line;

// ---- a runner that stopped to wait ------------------------------------------
// A runner's turn IS its task: `claude -p` returns when the model stops
// talking, and nothing wakes it when a background job it started finishes. Yet
// eleven runners between 2026-09-02 and 09-24 finished the work, started their
// test run or walks in the background, said they would carry on when it came
// back, and ended the turn (queue/history.jsonl, runner_failed with exit 0).
// Each was recorded as a failure and its work stashed, one of them with its
// audit already written. The runner prompt now forbids it; this is the part
// that does not rely on a runner reading anything: such a runner gets the same
// session back for one more turn, once per claim.
//
// Read against the runner's last words (the line runner-classify keeps). The
// drill in failure-drill.sh scenario 8 holds every recorded case word for word.
const WAITING_PATTERNS = [
  /\bwaiting (?:on|for)\b/,
  /\b(?:i['’]ll|i will|we['’]ll)\b[^.;]*\b(?:continue|pick\b[^.;]*\bup|carry on|resume|commit|close|finish|finalize|wrap)\b[^.;]*\b(?:when|once|after|as soon as)\b/,
  /\bstill (?:running|building|going|in progress)\b/,
  /\b(?:running|runs) in the background\b/,
  /\bwhile (?:it|they|that|those|the [\w-]+(?: [\w-]+)?) (?:runs?|finish(?:es)?|builds?|completes?)\b/,
];
export function runnerIsWaiting(text = '') {
  const s = stripAnsi(String(text || '')).toLowerCase();
  return WAITING_PATTERNS.some((re) => re.test(s));
}

// Whether the loop should hand this runner's session one more turn instead of
// recording its exit. Only a task run, only exit 0 with the task still
// in_progress, only when the CLI refused nothing, only when its last words say
// it is waiting, and only once per claim (`started` is stamped by each claim,
// so a task handed back and claimed again gets its own one chance). Records the
// resume on the task and in the history when it says yes.
export function decideRunnerResume({ taskId = null, exit = 0, error = '', reason = '' } = {}) {
  const task = taskId ? findTask(taskId) : null;
  const no = (why) => ({ resume: false, why });
  if (!task) return no('no task');
  if (task.status !== 'in_progress') return no('task finalized');
  if (exit !== 0) return no(`exit ${exit}`);
  if (reason) return no(`the CLI refused (${reason})`);
  if (!runnerIsWaiting(error)) return no('last words do not say it is waiting');
  const claim = task.started || '';
  if (task.waitResume && task.waitResume.claim === claim) return no('already resumed once on this claim');
  const line = cleanError(error);
  task.waitResume = { at: now(), claim, line };
  appendLog(task, `runner ended its turn waiting for something to finish ("${line}"); ending a turn ends the task, so the loop gave the same session one more turn to finish it`);
  saveTask(task);
  appendEvent('runner_resumed', { id: task.id, line });
  return { resume: true, why: 'waiting' };
}

// Park a task: it has failed on its own often enough that retrying it is just
// burning runners. Blocked keeps it out of claimNext; parked/parkReason say why
// so the dashboard and the next human can tell it from a decision block.
function parkTask(t, reason) {
  t.status = 'blocked';
  t.parked = true;
  t.parkReason = reason;
  appendLog(t, reason);
  saveTask(t);
  appendEvent('task_parked', { id: t.id, reason });
}
function unparkTask(id, reason) {
  const t = findTask(id);
  if (!t || !t.parked) return false;
  t.status = 'pending';
  t.parked = false;
  t.parkReason = '';
  t.failures = 0;
  appendLog(t, reason);
  saveTask(t);
  appendEvent('task_unparked', { id, reason });
  return true;
}

// Called by the go loop after every runner exits. Decides whether that run was
// a success or a failure, updates the task and the loop health, and returns how
// long the loop should wait before claiming again.
//
//   outcome  ok | failed | parked | signin | spend
//   backoff  seconds to sleep before the next claim
//   reason   signin | spend | null: which refusal the runner's words named
//
// `reason` is also an INPUT, and the loop always supplies it: classifyRunnerOutput
// decided it with the whole run in view, and passing '' means "no refusal, and I
// looked". Left out entirely (drills, and anything calling this with a bare line)
// the error text is sniffed as before.
export function recordRunnerExit({ taskId = null, exit = 0, error = '', kind = 'task', reason: givenReason } = {}) {
  const s = readStatus();
  const task = taskId ? findTask(taskId) : null;
  // What counts as failure: for a task run, the runner leaving its task
  // in_progress (it never finalized, whatever it exited with); for a digest run
  // there is no task to inspect, so the exit code is all we have, plus the
  // refusals the CLI reports as a success: it could not sign in, or the spend
  // limit is hit. A runner that finalized its task and then exited non-zero
  // still did the work.
  const unfinalized = !!task && task.status === 'in_progress';
  const signature = givenReason === undefined
    ? environmentSignature(error)
    : (ENVIRONMENT_SIGNATURES.find((sig) => sig.id === givenReason) || null);
  const reason = signature ? signature.id : null;
  const signIn = reason === 'signin';
  const spend = reason === 'spend';
  const failed = task ? unfinalized : (exit !== 0 || !!signature);
  if (!failed) {
    if (task && task.failures) { task.failures = 0; saveTask(task); }
    // A run that worked is the end of any stall, and the end of a stall is
    // silent: the person who raised the limit does not need telling that it
    // worked, and a loop that pings on recovery trains them to ignore it.
    writeStatus({ health: 'ok', consecutiveFailures: 0, lastError: null, failureStreak: null, stall: null });
    return { outcome: 'ok', backoff: 0, consecutiveFailures: 0, parked: false, notify: false, stallHours: 0 };
  }

  const message = cleanError(error) ||
    (unfinalized ? `runner exited ${exit} without finalizing the task` : `runner exited ${exit}`);
  const consecutive = (s.consecutiveFailures || 0) + 1;
  const prev = (s.failureStreak && typeof s.failureStreak === 'object') ? s.failureStreak : {};
  const streak = { taskIds: [...(prev.taskIds || [])], parked: [...(prev.parked || [])] };
  if (taskId && !streak.taskIds.includes(taskId)) streak.taskIds.push(taskId);

  // Failures that span more than one task are the environment's fault (spend
  // limit, no network, bad credentials), not any task's. Parking the whole
  // queue one task at a time would be the worst possible response, so back off
  // instead and hand back anything parked earlier in this same streak. A
  // sign-in failure is the environment's fault on its own: it needs no second
  // task to prove it. A spend-limit line is too, but only on a digest run: on
  // a task run the limit can land mid-work (seen 2026-08-23, after a dozen
  // tool calls), so the per-task rule stays in charge there and the streak
  // across tasks is what blames the environment.
  const environment = signIn || (spend && !task) || streak.taskIds.length > 1;
  const unparked = [];
  if (environment && streak.parked.length) {
    for (const id of streak.parked) {
      if (unparkTask(id, 'unparked: runners are failing regardless of which task runs, so the earlier failures were not this task')) unparked.push(id);
    }
    streak.parked = [];
  }

  let outcome = signIn ? 'signin' : (spend && !task) ? 'spend' : 'failed';
  if (task && unfinalized && signIn) {
    // The runner never got to start, so the task is handed straight back:
    // no failure counted, no lastError, nothing that could ever park it.
    task.status = 'pending';
    appendLog(task, `runner could not sign in; handed back uncharged: ${message}`);
    saveTask(task);
  } else if (task && unfinalized) {
    // A failure the environment owns (every task fails alike) is not charged
    // to the task. Charging it left eleven tasks at three failures through the
    // weekly limit of 2026-11-18, so the first ordinary failure after it would
    // have parked any of them at once.
    // A runner a person stopped (queue/bin/stop-runner.sh logs it) did not
    // fail either: on 2026-12-12 the intake window stopped the glow task three
    // times to redirect it on the user's word, and the third stop parked it as
    // broken while the user waited on its test clip.
    const log = task.log || [];
    const claimed = log.map((x) => x && x.note).lastIndexOf('claimed by go loop');
    const stopped = log.slice(claimed + 1).some((x) => x && /^Runner stopped by a person/.test(x.note || ''));
    if (!environment && !stopped) task.failures = (task.failures || 0) + 1;
    task.lastError = { at: now(), exit, message };
    if (!environment && !stopped && task.failures >= MAX_TASK_FAILURES) {
      parkTask(task, `parked after ${task.failures} runner failures in a row; last error: ${message}`);
      streak.parked.push(task.id);
      outcome = 'parked';
    } else {
      task.status = 'pending';
      appendLog(task, environment
        ? `runner failed (exit ${exit}, not charged: runners are failing whichever task runs): ${message}`
        : `runner failed (exit ${exit}, attempt ${task.failures}): ${message}`);
      saveTask(task);
    }
  }

  const backoff = BACKOFF_STEPS[Math.min(consecutive - 1, BACKOFF_STEPS.length - 1)];
  // Whether this refusal is worth leaving the terminal window for. An ordinary
  // failure passes reason=null, which ends any stall on record: the CLI plainly
  // ran, so whatever a person had to clear is cleared.
  const stalled = advanceStall(s.stall, reason);
  // A refusal the CLI named (sign-in, spend limit) is unambiguous, so the loop
  // reports unhealthy on the first one instead of waiting for a second to be
  // sure, and the note says which it was.
  writeStatus({
    health: (signature || consecutive >= UNHEALTHY_AT) ? 'unhealthy' : 'ok',
    consecutiveFailures: consecutive,
    lastError: { at: now(), taskId: taskId || null, kind, exit, message, environment, signIn, reason },
    failureStreak: streak,
    stall: stalled.stall,
    note: signature
      ? `${signature.note}; retrying in ${backoff}s`
      : `runner failed (exit ${exit}); retrying in ${backoff}s`,
  });
  appendEvent('runner_failed', { id: taskId || null, kind, exit, consecutive, outcome, environment, signIn, reason, error: message });
  return {
    outcome, backoff, consecutiveFailures: consecutive, parked: outcome === 'parked',
    unparked, environment, signIn, reason,
    notify: stalled.notify, stallHours: stalled.hours,
  };
}

// A runner that exits without finalizing leaves the task in_progress forever.
// Reset it to pending so the loop retries, and record what happened. Kept as a
// blunt safety net for anything recordRunnerExit did not cover (a task other
// than the claimed one left running, a loop restarted mid-task).
// A runner that exits without finalizing leaves the task in_progress forever.
// Reset it to pending so the loop retries, and record what happened. Kept as a
// blunt safety net for anything recordRunnerExit did not cover (a task other
// than the claimed one left running, a loop restarted mid-task).
//
// The reset is NOT a free retry: it counts against the same per-task failure
// budget recordRunnerExit uses, so a task nothing can finish gets parked here
// too rather than being handed back to the loop forever.
export function guardStuck() {
  const all = readAllTasks();
  // A held task is in progress on purpose, in somebody else's hands.
  const stuck = all.filter((t) => t.status === 'in_progress' && !t.heldBy);
  const parked = [];
  for (const t of stuck) {
    t.failures = (t.failures || 0) + 1;
    if (t.failures >= MAX_TASK_FAILURES) {
      parkTask(t, `parked after ${t.failures} runner failures in a row; last runner exited without finalizing the task`);
      parked.push(t.id);
      continue;
    }
    t.status = 'pending';
    appendLog(t, `runner exited without finalizing; reset to pending (attempt ${t.failures})`);
    saveTask(t);
    appendEvent('task_reset', { id: t.id, attempt: t.failures });
  }
  // Second sweep: a task left waiting on a question that is already answered.
  // A late `blocked` write is the usual cause and setStatus now catches that
  // one, but this also picks up anything stranded by an older build, a crash
  // between the answer and the save, or a hand-edited status file.
  const unblocked = [], retired = [];
  const decisions = readDecisions();
  for (const t of all.filter((x) => x.status === 'blocked')) {
    const settled = settleAnsweredBlock(t, '', 'the question this was waiting on has been answered', decisions);
    if (settled) (settled.status === 'dropped' ? retired : unblocked).push(settled.id);
  }
  return { reset: stuck.filter((t) => !parked.includes(t.id)).map((t) => t.id), parked, unblocked, retired };
}

// ---- decisions --------------------------------------------------------------
export function readDecisions() {
  ensureDirs();
  return readdirSync(DECISIONS).filter((f) => f.endsWith('.json'))
    .map((f) => readJSON(join(DECISIONS, f))).filter(Boolean)
    .map((d) => ({ ...d, hasBrief: existsSync(join(DECISIONS, `${d.id}.md`)) }))
    .sort((a, b) => (b.created || '').localeCompare(a.created || ''));
}
// The brief: a durable plain-language explainer next to the decision JSON
// (<id>.md). The dashboard's "Explain in more detail" renders it.
export function readDecisionBrief(id) {
  if (!/^[a-z0-9-]+$/.test(id)) return null;
  try { return readFileSync(join(DECISIONS, `${id}.md`), 'utf8'); } catch { return null; }
}

// An option may carry `declines: true`. That marks it as the "do not build
// this" answer: picking it retires the task instead of returning it to the
// queue. It has to be explicit, because the text of an option cannot be trusted
// to say which it is - "Copy as text only, no button" is a no to one control but
// still a yes to the task, while "Skip alignment checks for now" ends the task.
// Only whoever wrote the card knows the difference.
// How many questions may wait on the user at once. On 2026-10-19 there were
// 38, every one with a recommended answer, and the user said it was too much:
// most did not matter and they could not tell what most were about, because
// none showed a picture of the thing it asked about. All 38 were taken as
// recommended that evening. A runner now decides for itself unless one of
// these few places is free, and a card it does open must show the thing.
export const MAX_OPEN_DECISIONS = 3;

// Why a runner may not open this card, or null when it may. `queue.mjs
// decision` asks this; the library call itself stays open for the drills.
export function decisionRefusal({ shot = '', options = [], pending = null, auditsDir = AUDITS } = {}) {
  const open = pending ?? readDecisions().filter((d) => d.status === 'pending').length;
  if (open >= MAX_OPEN_DECISIONS) {
    return `${open} questions are already waiting on the user, and ${MAX_OPEN_DECISIONS} is the most there may be. `
      + 'Decide this one yourself: build the option you would have recommended, and write one line in the task log, '
      + '"Chose <what> over <what> because <why>", so the user can change it later by saying so.';
  }
  const shots = [shot, ...(options || []).map((o) => o && o.shot).filter(Boolean)];
  if (!shot) {
    return 'A card needs a picture: a screenshot of the app with the thing it asks about marked (an arrow or a box drawn on it), '
      + 'saved under queue/audits/ and passed as the card\'s shot. The user cannot answer a question about something they cannot see.';
  }
  for (const name of shots) {
    if (!/^[a-z0-9._-]+\.(png|jpg|jpeg)$/i.test(name)) return `shot "${name}" must be a file name under queue/audits/ (png or jpg)`;
    if (!existsSync(join(auditsDir, name))) return `shot "${name}" is not in queue/audits/`;
  }
  return null;
}

export function addDecision({ taskId, question, context = '', options = [], recommended = '', shot = '' }) {
  ensureDirs();
  const qslug = slug(question).slice(0, 32).replace(/-+$/, '');
  let id = `${taskId}-${qslug}`;
  const existing = new Set(readDecisions().map((d) => d.id));
  let n = 2;
  while (existing.has(id)) id = `${taskId}-${qslug}-${n++}`;
  const opts = (options || []).map((o) => (o && o.declines ? { ...o, declines: true } : o));
  const d = { id, taskId, question, context, options: opts, recommended, status: 'pending', created: now() };
  if (shot) d.shot = shot;
  writeJSON(join(DECISIONS, `${id}.json`), d);
  appendEvent('decision_opened', { id, taskId, question });
  return d;
}

// Resolving a decision unblocks its task and puts it back in the queue - unless
// the answer was the one that means do not build this, in which case the task is
// retired instead. Until 2026-09-02 every answer re-queued its task, so a
// feature the user had turned down came back looking approved and a runner
// picked it up hours later. An answer of no has to stay a no.
export function resolveDecision(id, choice, note = '') {
  const file = join(DECISIONS, `${id}.json`);
  const d = readJSON(file);
  if (!d) throw new Error(`no decision ${id}`);
  d.status = 'resolved';
  d.answer = { choice, note, resolved: now() };
  writeJSON(file, d);
  appendEvent('decision_resolved', { id, taskId: d.taskId, choice });
  const t = d.taskId ? findTask(d.taskId) : null;
  if (t) {
    const chosen = (d.options || []).find((o) => o.id === choice);
    const label = chosen ? chosen.label : choice;
    t.blockedBy = (t.blockedBy || []).filter((b) => b !== id);
    appendLog(t, `decision "${d.question}" resolved: ${label}${note ? ` (${note})` : ''}`);
    // A task already finished or already retired is left where it is: a late
    // answer must not reopen it or overwrite how it ended.
    const settled = t.status === 'done' || t.status === 'dropped';
    if (chosen && chosen.declines && !settled) {
      const prev = t.status;
      t.status = 'dropped';
      t.parked = false;
      t.parkReason = '';
      appendLog(t, `retired by that answer: "${label}" means this should not be built, so it will not be picked up again.`);
      saveTask(t);
      appendEvent('task_dropped', { id: t.id, from: prev, decision: id, note: `declined: ${label}` });
    } else {
      if (!t.blockedBy.length && t.status === 'blocked') {
        t.status = 'pending';
        // Same clean slate setStatus gives a task moved out of park: a task
        // handed back to the loop must not still be carrying a park flag the
        // dashboard reads as "not running this".
        if (t.parked) { t.parked = false; t.parkReason = ''; t.failures = 0; }
      }
      saveTask(t);
      appendEvent('task_unblocked', { id: t.id, decision: id });
    }
  }
  return d;
}

// Taking a card down: the way a question leaves the dashboard without anybody
// answering it. Two runners ask the same thing, or the thing a card was about
// gets settled some other way, and the card then sits there asking for an
// answer that means nothing while the real questions get harder to find. The
// rules that make this safe:
//   - it is its own status, never `resolved`, and no `answer` is ever written,
//     so nothing downstream can mistake tidying up for approval;
//   - the reason is required, because it is the only record of why the question
//     stopped mattering;
//   - the task it was blocking stays exactly as blocked as it was. Taking a
//     question down is not an answer, so it cannot start work (the one thing it
//     does do is let an answer that ALREADY exists on another card apply, which
//     a card with no answer on it was wrongly holding up);
//   - an answered card cannot be taken back, because its answer has already
//     moved its task. If the question changed, open a new card.
export function withdrawDecision(id, reason = '') {
  const file = join(DECISIONS, `${id}.json`);
  const d = readJSON(file);
  if (!d) throw new Error(`no decision ${id}`);
  const why = String(reason || '').trim();
  if (!why) throw new Error('taking a card down needs a reason: it is the only record of why the question stopped mattering');
  if (d.status === 'resolved') throw new Error(`decision ${id} was already answered ("${labelOf(d)}"), and that answer has already moved its task. Open a new card if the question has changed.`);
  if (d.status === 'withdrawn') throw new Error(`decision ${id} was already taken down${(d.withdrawn || {}).at ? ` on ${d.withdrawn.at}` : ''}: ${(d.withdrawn || {}).reason || 'no reason recorded'}`);
  d.status = 'withdrawn';
  d.withdrawn = { reason: why, at: now() };
  writeJSON(file, d);
  appendEvent('decision_withdrawn', { id, taskId: d.taskId, question: d.question, reason: why });
  const t = d.taskId ? findTask(d.taskId) : null;
  if (t) {
    t.blockedBy = (t.blockedBy || []).filter((b) => b !== id);
    appendLog(t, `the question "${d.question}" was taken down without an answer: ${why}. Nobody chose anything, so nothing here was decided.`);
    saveTask(t);
    // A finished or retired task is left exactly where it is, and a parked one
    // is blocked over failing runners rather than over a question, so neither
    // gets a story about questions written into it.
    if (t.status === 'blocked' && !t.parked) {
      const open = openDecisionsFor(t.id);
      if (!open.length) {
        appendLog(t, 'waiting, but every question on this task was taken down without an answer. Nothing returns a task to the queue except an answer, so this will sit here until someone opens a new question.');
        saveTask(t);
      } else if (open.every((x) => x.status === 'resolved')) {
        settleAnsweredBlock(t, '', 'the question this was waiting on has been answered');
      }
    }
  }
  return d;
}

// ---- loop status ------------------------------------------------------------
export function readStatus() {
  return readJSON(STATUS, { state: 'stopped', task: null, note: '', updatedAt: null, pid: null });
}
export function writeStatus(patch) {
  const s = { ...readStatus(), ...patch, updatedAt: now() };
  writeJSON(STATUS, s);
  return s;
}
export function loopAlive(status = readStatus()) {
  if (!status.pid) return false;
  try { process.kill(status.pid, 0); return true; } catch { return false; }
}

// ---- is the loop running the loop we have? ----------------------------------
// A zsh script is parsed once. Everything landed in go-loop.sh after the loop
// started is invisible to the process running it, and until 2026-09-09 nothing
// said so: the loop ran from 5 September, the walk sweep landed on the 8th, and
// seven runners asked for sweeps the running loop had no code to serve.
//
// The loop records which copy it is running (queue.mjs script). Freshness is
// worked out HERE, at read time, by hashing the file now, so the answer can
// never itself be stale. The loop adopts a new copy between tasks on its own;
// this is what covers the rest: the long minutes it spends inside a task, a
// copy it refused because it did not parse, and reloading being turned off.
const LOOP_SCRIPT = join(QUEUE, 'bin', 'go-loop.sh');
export function hashFile(file) {
  try { return createHash('sha256').update(readFileSync(file)).digest('hex'); } catch { return null; }
}
export function loopScript(status = readStatus(), alive = loopAlive(status)) {
  const rec = status.script || null;
  const path = (rec && rec.path) || LOOP_SCRIPT;
  const onDisk = hashFile(path);
  // A live loop that has never said which copy it runs IS an old one: saying so
  // is a thing go-loop.sh only learned to do on 2026-09-09, so a loop that has
  // not said it was started before that and cannot have the code. This is the
  // case that was silent for three days and it must not be silent again.
  let reason = null;
  if (alive && !(rec && rec.hash)) reason = 'unrecorded';
  else if (alive && onDisk && rec.hash !== onDisk) reason = 'changed';
  return {
    running: rec ? rec.hash : null,
    onDisk,
    since: rec ? rec.since : null,
    // "broken" means the loop saw a newer copy and refused it because it does
    // not parse. That is worse than plain staleness and reads differently.
    state: rec ? rec.state || 'running' : null,
    reason,
    stale: reason !== null,
  };
}

// ---- the walk check ---------------------------------------------------------
// The lean set of end-to-end walks the loop runs between tasks after a task
// lands code (queue/bin/walk-check.sh, Scripts/walk-check.json). It replaced on
// 2026-12-16 the whole-set sweep (1,337 walks, about 7.5 hours), its rotating
// check, sittings and resume, and with them this state's requests, floors and
// answer ages. The dashboard shows the last check and whether code has landed
// since, so a check that is owed and not run says so on its own.
const WALK_CHECK = join(QUEUE, 'walk-check');
export function walkCheckState() {
  const last = readJSON(join(WALK_CHECK, 'last.json'), null);
  const set = readJSON(join(REPO, 'Scripts', 'walk-check.json'), { walks: [] });
  return {
    walks: Array.isArray(set.walks) ? set.walks.length : 0,
    ceiling: set.ceiling || null,
    last: last ? {
      ended: last.ended, seconds: last.seconds, walkSeconds: last.walkSeconds || 0,
      head: last.head || null, of: last.of || 0, walks: last.walks || 0, passed: last.passed || 0,
      failed: (last.failed || []).length, failing: last.failed || [],
      crashed: (last.crashed || []).length, deferred: (last.deferred || []).length,
      couldNotRun: last.couldNotRun || 0, timedOut: !!last.timedOut, blind: !!last.blind,
    } : null,
  };
}

// ---- leftovers: a dirty tree a runner walked away from ----------------------
// A runner that runs out of its turn leaves its changed files in the working
// tree, and before 2026-09-16 nothing said so: the next task began on top of
// them and committed them under its own name. queue/bin/leftovers.mjs puts
// them aside in a git stash and records what it did here, one file per
// incident. A record stays open until the task that owns them is claimed again
// (which hands them back, with the restore command, in that task's log) or
// until somebody clears it.
const LEFTOVERS = join(QUEUE, 'leftovers');
const leftoverRestore = (sha) => (sha ? `git stash apply ${sha}` : '');

export function readLeftovers() {
  if (!existsSync(LEFTOVERS)) return [];
  return readdirSync(LEFTOVERS)
    // .before.json is run_runner's picture of the tree, not a record of one.
    .filter((f) => f.endsWith('.json') && !f.startsWith('.'))
    .map((f) => readJSON(join(LEFTOVERS, f), null))
    .filter(Boolean)
    .sort((a, b) => String(b.at || '').localeCompare(String(a.at || '')));
}

export function recordLeftovers({ task = null, kind = 'task', label = '', title = '', outcome = '', files = [], stash = '', why = '' }) {
  mkdirSync(LEFTOVERS, { recursive: true });
  const at = now();
  const id = `${(task || kind).replace(/[^a-z0-9-]/gi, '-')}-${at.replace(/[:.]/g, '-')}`;
  const rec = {
    id, task, kind, label: label || task || kind, title, outcome, at,
    files, count: files.length,
    // stashed: the files are out of the tree and recoverable.
    // left: the stash failed, so they are STILL in the tree and the next task
    // would commit them. That is the loud case and the dashboard says so.
    state: stash ? 'stashed' : 'left',
    stash: stash || null,
    restore: leftoverRestore(stash),
    why: why || '',
    handed: null,
  };
  writeJSON(join(LEFTOVERS, `${id}.json`), rec);
  appendEvent('leftovers', { id: task || kind, task, state: rec.state, count: files.length, stash: stash || null });
  // The owning task carries the whole story, so a runner that picks it up next
  // reads it in the task file before it touches anything.
  if (task) {
    const t = findTask(task);
    if (t) {
      // A task that ENDED FINE and still left files changed is a different
      // story from one that ran out of turn: nobody will claim it again, so
      // nobody is coming back for them. Say which happened.
      const how = outcome === 'ok' && t.status === 'pending'
        ? `was handed back with ${files.length} file(s) still changed`
        : outcome === 'ok'
        ? `finished, but left ${files.length} file(s) changed and uncommitted`
        : `ran out of turn with ${files.length} file(s) still changed`;
      appendLog(t, rec.state === 'stashed'
        ? `${how}: ${files.join(', ')}. Put aside so the next task started clean; restore with \`${rec.restore}\` before carrying on.`
        : `${how} and they could not be put aside (${rec.why}): ${files.join(', ')}. They are still in the working tree.`);
      saveTask(t);
    }
  }
  return rec;
}

// Hand a task its own leftovers back, on purpose, at the moment it is claimed.
// This is the difference the 2026-09-16 task asked for: the next runner either
// starts clean, or is TOLD what is waiting for it and whose it is.
export function handLeftovers(task) {
  const open = readLeftovers().filter((r) => !r.handed && r.task === task.id);
  if (!open.length) return [];
  for (const r of open) {
    r.handed = now();
    writeJSON(join(LEFTOVERS, `${r.id}.json`), r);
    appendLog(task, r.state === 'stashed'
      ? `a previous attempt at this task left ${r.count} file(s) changed; they are set aside. Restore them with \`${r.restore}\` and carry on, or start over and leave the stash alone.`
      : `a previous attempt at this task left ${r.count} file(s) changed and still in the working tree: ${r.files.join(', ')}. They are yours; commit or discard them deliberately.`);
  }
  appendEvent('leftovers_handed', { id: task.id, task: task.id, count: open.length });
  return open;
}

export function clearLeftovers(id, why = '') {
  const file = join(LEFTOVERS, `${id}.json`);
  const rec = readJSON(file, null);
  if (!rec) return null;
  rec.handed = now();
  rec.clearedWhy = why;
  writeJSON(file, rec);
  appendEvent('leftovers_cleared', { id: rec.task || rec.kind, task: rec.task, why });
  return rec;
}

export function leftoversState() {
  const open = readLeftovers().filter((r) => !r.handed);
  return {
    open: open.length,
    stuck: open.filter((r) => r.state === 'left').length,
    latest: open.length ? {
      id: open[0].id, task: open[0].task, label: open[0].label, at: open[0].at,
      count: open[0].count, state: open[0].state, restore: open[0].restore, why: open[0].why,
    } : null,
  };
}

// ---- how far behind is the dev app? -----------------------------------------
// "dist/Photonz Dev.app" is the app the user opens to look at what the loop has
// built. The loop rebuilds it between tasks, and it correctly REFUSES to while
// queue/playtest.lock is held, because overriding that lock once quit the app
// out from under somebody mid-drag (see the top of queue/bin/refresh-dev-app.sh).
//
// What was missing was honesty. On 2026-09-18 a lock was taken and left, the
// refresh bailed thirteen times saying so only in queue/loop.log, and two days
// later the app on disk was twelve commits old with the Save fix the user had
// reported still missing from it. They opened the app, did not find their fix,
// and the app read as broken when it was only old.
//
// So this works out the gap and says it, and it does not fix it: nothing here
// builds, signs, quits, relaunches or clears anything. The lock is what
// protects a person from their own build loop, and only a person takes it off.
const DEV_APP_BIN = join('dist', 'Photonz Dev.app', 'Contents', 'MacOS', 'Photonz Dev');
const PLAYTEST_LOCK = join(QUEUE, 'playtest.lock');
// A lock is somebody in the app; a lock still held a day later is somebody who
// closed their laptop. Both stop the refresh, and only one of them is news.
const LOCK_FORGOTTEN_AFTER = 24 * 3600 * 1000;
// With nothing holding the lock the refresh IS coming: the loop runs it right
// after the task that landed the code, and it spends minutes compiling before
// the bundle's date moves. Saying "1 commit behind" for the length of every
// build would put an amber strip on the page every twenty minutes for a thing
// already fixing itself, and a warning that cries wolf is one nobody reads. So
// an unlocked gap is only news once the refresh has had its chance and the app
// is STILL behind: the loop is stopped, the refresh is off, or it is failing.
// A held lock says it at once, because there the gap is not closing at all.
const REFRESH_GRACE = 30 * 60 * 1000;
const mtimeISO = (file) => { try { return new Date(statSync(file).mtimeMs).toISOString(); } catch { return null; } };

// Commits touching the app's own source since the bundle was built. Kept apart
// from devAppState so the drill can hand it a list instead of needing a repo.
//
// This is the only expensive part, and devAppState runs inside aggregateState,
// which the dashboard polls every four seconds forever. A `git log` subprocess
// fifteen times a minute for the life of the machine is not a price this line
// is worth, so the answer is held for a few seconds and thrown away the moment
// the bundle's date moves. The lock and the bundle's date are plain stats and
// stay live.
const COMMITS_TTL = 15 * 1000;
let commitsCache = { key: null, at: 0, rows: [] };
export function forgetDevAppCommits() { commitsCache = { key: null, at: 0, rows: [] }; }
export function devAppCommitsSince(builtAt, repo = REPO) {
  if (!builtAt) return [];
  const key = `${repo}\u0000${builtAt}`;
  if (commitsCache.key === key && Date.now() - commitsCache.at < COMMITS_TTL) return commitsCache.rows;
  const rows = readCommitsSince(builtAt, repo);
  commitsCache = { key, at: Date.now(), rows };
  return rows;
}
function readCommitsSince(builtAt, repo) {
  try {
    const out = execFileSync('git', ['log', `--since=${builtAt}`, '--format=%H%x00%ct%x00%s',
      // The same paths go-loop.sh refreshes the dev app on: the code, and the
      // scripts and skill build-app.sh copies into the bundle.
      '--', 'Sources', 'Package.swift', 'Package.resolved', 'Resources',
      'Scripts/music-model', 'Scripts/picture-model', 'plugin/skills/photonz'], { cwd: repo, encoding: 'utf8', stdio: ['ignore', 'pipe', 'ignore'] });
    return out.split('\n').filter(Boolean).map((l) => {
      const [sha, ct, subject] = l.split('\0');
      return { sha, at: new Date(Number(ct) * 1000).toISOString(), subject: subject || '' };
    });
  } catch { return []; }
}

// `at` is the clock the whole answer is measured from, and it is carried back
// out on the state so anything writing words about that state measures from the
// same clock. Reading it fresh instead is how a fixture written on one day
// started describing itself a day older every day.
export function devAppState({ at = Date.now(), builtAt = mtimeISO(join(REPO, DEV_APP_BIN)), commits = null } = {}) {
  const lockSince = mtimeISO(PLAYTEST_LOCK);
  // The lock says who took it in its first line; testing.sh writes it and a
  // hand-made lock may not, so a missing name is normal rather than an error.
  let lockText = '';
  if (lockSince) { try { lockText = readFileSync(PLAYTEST_LOCK, 'utf8'); } catch { lockText = ''; } }
  const heldBy = ((lockText.match(/\bby (\S+)/) || [])[1] || '').replace(/\.$/, '');
  const lock = {
    held: lockSince !== null,
    since: lockSince,
    who: heldBy,
    // Nothing anywhere acts on this. It is the sentence a person needs, and the
    // command is theirs to run: the lock is the only thing standing between the
    // loop and the window somebody is drawing in.
    forgotten: lockSince !== null && at - Date.parse(lockSince) > LOCK_FORGOTTEN_AFTER,
    release: 'queue/bin/testing.sh off',
  };
  const present = builtAt !== null;
  const since = present ? (commits === null ? devAppCommitsSince(builtAt) : commits)
    .filter((c) => Date.parse(c.at) > Date.parse(builtAt)) : [];
  const newest = since.length ? since.reduce((a, b) => (Date.parse(b.at) > Date.parse(a.at) ? b : a)) : null;
  const oldest = since.length ? since.reduce((a, b) => (Date.parse(b.at) < Date.parse(a.at) ? b : a)) : null;
  const behind = since.length;
  const overdue = oldest !== null && at - Date.parse(oldest.at) > REFRESH_GRACE;
  return {
    at,
    present,
    builtAt,
    behind,
    newest,
    oldest,
    lock,
    // behind is the fact; stale is whether it is worth saying out loud yet.
    stale: behind > 0 && (lock.held || overdue),
    // Why it is behind decides what a person should do about it: release the
    // lock, or look at why the refresh has not closed the gap on its own.
    reason: behind > 0 ? (lock.held ? 'locked' : (overdue ? 'not-refreshed' : 'refresh-pending')) : null,
  };
}

// The same words the dashboard shows, in one plain line, so the loop log and
// the page cannot drift apart. Empty when there is nothing to say.
// The clock defaults to the one the state was read at, not to now: the ages in
// these words describe that state, so reading them off a later clock makes the
// sentence disagree with the numbers beside it.
export function devAppSentence(state = devAppState(), at = (state && typeof state.at === 'number' ? state.at : Date.now())) {
  if (!state || !state.stale) return '';
  const n = state.behind;
  let s = `your dev app is ${n} commit${n === 1 ? '' : 's'} behind: it was built ${ago(state.builtAt, at)}`;
  if (state.newest) s += ` and the newest change to the app landed ${ago(state.newest.at, at)}`;
  s += '. ';
  if (state.reason === 'locked') {
    s += `The loop is leaving it alone because queue/playtest.lock says somebody is working in the app, and that lock has been held for ${dur(state.lock.since, at)}. `;
    if (state.lock.forgotten) s += 'A lock held that long has probably been forgotten. ';
    s += `Nothing releases it for you, because it is what stops the loop quitting the app out from under you: run ${state.lock.release} when you are done in there.`;
  } else {
    s += `Nothing is holding the dev app, so the refresh should have closed this ${dur(state.oldest.at, at)} ago: check that the go loop is running and that queue/bin/refresh-dev-app.sh is not failing. Run it by hand to have the app now.`;
  }
  return s;
}
// Same two shapes the dashboard has ("2 days ago" and "2 days"), so the line in
// the loop log and the line on the page read as the same sentence.
const dur = (iso, at = Date.now()) => {
  if (!iso) return 'a while';
  const s = (at - Date.parse(iso)) / 1000;
  if (s < 3600) { const m = Math.max(1, Math.round(s / 60)); return `${m} minute${m === 1 ? '' : 's'}`; }
  if (s < 86400) { const h = Math.round(s / 3600); return `${h} hour${h === 1 ? '' : 's'}`; }
  const d = Math.round(s / 86400); return `${d} day${d === 1 ? '' : 's'}`;
};
const ago = (iso, at = Date.now()) => ((at - Date.parse(iso || 0)) / 1000 < 90 && iso ? 'just now' : `${dur(iso, at)} ago`);

// The CI reading with its words attached, so the page shows the sentence the
// loop log and the runner read rather than composing its own.
export function ciMainState() {
  const s = readCiMain();
  if (!s) return null;
  return { ...s, line: ciLine(s), where: failingWhere(s) };
}

// ---- objectives -------------------------------------------------------------
// The ordered epic tree that steers triage. Order IS priority; nesting is
// sub-epics. The dashboard's Objectives tab edits this wholesale.
const OBJECTIVES = join(QUEUE, 'objectives.json');
export function readObjectives() {
  return readJSON(OBJECTIVES, { updated: null, focus: null, principles: [], epics: [] });
}
const strings = (v) => (Array.isArray(v) ? v.map((s) => String(s).trim()).filter(Boolean) : []);
// What the manager needs to know about a feature epic to measure the app
// against it: the mock pages that are its target, the tools its users already
// know, and the workflow a first-time user walks. Kept on the epic so that
// changing the focus changes the brief with it (see focusBrief).
const cleanSpec = (s) => {
  if (!s || typeof s !== 'object') return null;
  const spec = { mocks: strings(s.mocks), competitors: strings(s.competitors), workflow: s.workflow ? String(s.workflow).trim() : '' };
  return spec.mocks.length || spec.competitors.length || spec.workflow ? spec : null;
};
export function writeObjectives(epics, meta = {}) {
  if (!Array.isArray(epics)) throw new Error('epics must be an array');
  // Every field an epic carries has to be named here, because this rebuilds the
  // tree from scratch. Until 2026-09-24 `success` was not, so one save from the
  // dashboard's Objectives tab erased every epic's definition of done.
  const clean = (list) => list.map((e) => {
    const out = {
      id: String(e.id || slug(e.title)),
      title: String(e.title || 'Untitled'),
      note: e.note ? String(e.note) : '',
      // now | next | later. Stage is what stops the queue from working on
      // everything at once: only `now` epics may hold open tasks.
      stage: ['now', 'next', 'later'].includes(e.stage) ? e.stage : 'later',
      children: Array.isArray(e.children) ? clean(e.children) : [],
    };
    const success = strings(e.success);
    if (success.length) out.success = success;
    const spec = cleanSpec(e.spec);
    if (spec) out.spec = spec;
    return out;
  });
  const prev = readObjectives();
  const doc = {
    updated: now(),
    // the ONE feature epic the loop is working toward right now
    focus: meta.focus !== undefined ? meta.focus : (prev.focus || null),
    principles: meta.principles !== undefined ? meta.principles : (prev.principles || []),
    epics: clean(epics),
  };
  writeJSON(OBJECTIVES, doc);
  appendEvent('objectives_updated', { count: doc.epics.length, ...(meta.by ? { by: meta.by } : {}), ...(meta.change ? { change: meta.change } : {}) });
  return doc;
}

const flatEpics = (list, parent = null) => (list || []).flatMap((e) => [{ epic: e, parent }, ...flatEpics(e.children, e)]);

// What the objectives leave unsaid that the loop needs said. A `now` epic or
// sub-epic with no success list is one the loop can build against for days with
// nothing to say when it is done (the video epic and all five children, until
// 2026-09-23). A focus with no spec is a manager pass reading last focus's
// mocks and competitors. Every gap is one plain line; none means clean.
export function objectivesGaps(doc = readObjectives()) {
  const gaps = [];
  const all = flatEpics(doc.epics);
  for (const { epic, parent } of all) {
    const live = epic.stage === 'now' && (!parent || parent.stage === 'now');
    if (live && !strings(epic.success).length) gaps.push(`${epic.id} is staged now and has no success criteria: write what done looks like, checkable by a walk or by the user`);
  }
  const focus = all.find(({ epic }) => epic.id === doc.focus);
  if (!doc.focus) gaps.push('there is no focus: name the one feature epic the loop is working toward');
  else if (!focus) gaps.push(`the focus ${doc.focus} is not an epic in the tree`);
  else {
    if (focus.epic.stage !== 'now') gaps.push(`the focus ${doc.focus} is staged ${focus.epic.stage}, not now`);
    const spec = cleanSpec(focus.epic.spec) || {};
    if (!spec.mocks?.length) gaps.push(`the focus ${doc.focus} names no mock pages in spec.mocks: the manager has nothing to put the app beside`);
    if (!spec.competitors?.length) gaps.push(`the focus ${doc.focus} names no competitors in spec.competitors: the manager has no grown-up tool to measure against`);
    if (!spec.workflow) gaps.push(`the focus ${doc.focus} has no spec.workflow: the manager has no first-time walk to count steps on`);
  }
  return gaps;
}

// The part of the manager's brief that depends on which epic is the focus. It is
// generated from objectives.json on every pass rather than written into the
// prompt, so the spec, competitor and workflow sections can never describe a
// focus the loop has moved off (the prompt named video and redlining by hand
// until 2026-09-24). Gaps come first, because a pass must fill them before it
// files anything against the focus.
export function focusBrief(doc = readObjectives()) {
  const focus = flatEpics(doc.epics).find(({ epic }) => epic.id === doc.focus)?.epic;
  const gaps = objectivesGaps(doc);
  const L = ['## The focus, generated from queue/objectives.json for this pass', ''];
  if (gaps.length) {
    L.push('**The objectives have gaps. Filling them is the first thing this pass does**, before any task is filed: write each missing list into queue/objectives.json, then record it with `node queue/bin/queue.mjs event objectives_updated \'{"by":"manager","change":"..."}\'` and confirm `node queue/bin/queue.mjs objectives-check` prints nothing.', '');
    for (const g of gaps) L.push(`- ${g}`);
    L.push('');
  }
  if (!focus) return L.join('\n');
  const spec = cleanSpec(focus.spec) || { mocks: [], competitors: [], workflow: '' };
  L.push(`**Focus: ${focus.title}** (\`${focus.id}\`)`, '');
  const list = (head, items) => { if (items.length) { L.push(head, ...items.map((s) => `- ${s}`), ''); } };
  list('Done means (the focus success list, the spec you measure against first):', strings(focus.success));
  for (const c of focus.children || []) {
    if (c.stage === 'now') list(`Sub-epic \`${c.id}\`, ${c.title}, is done when:`, strings(c.success));
  }
  list('The mocks are the target (docs/design/mocks/pages/ unless a path says otherwise). Put the app beside them:', spec.mocks);
  list('Competitors for this focus. Ask whether a person who knows them finds things where they expect, and whether it is easier here:', spec.competitors);
  if (spec.workflow) L.push('The workflow to walk as a first-time user, at Next defaults with no flag changed:', '', spec.workflow, '');
  return L.join('\n');
}
// Queue a p0 triage pass against the current objectives (used by the dashboard's
// Retriage button). No-op if one is already waiting.
export function requestRetriage() {
  const existing = readAllTasks().find((t) => t.id.startsWith('retriage-queue-against-objectives') && ['pending', 'in_progress'].includes(t.status));
  if (existing) return { queued: false, id: existing.id };
  const t = addTask({
    title: 'Retriage queue against objectives',
    priority: 'p0-critical',
    seq: 1,
    area: 'queue',
    source: 'dashboard retriage button',
    notes: 'The user updated queue/objectives.json and asked for a retriage. Read the objectives tree (order is priority, nesting is sub-epics) and every open task, then make the queue reflect it: reprioritize (queue.mjs priority), resequence to clean steps of 10 per priority (queue.mjs seq), dedupe, and groom notes so each task names the objective it serves. Do NOT write a digest. Record one history event: queue.mjs event triage with a summary of what moved.',
    acceptance: ['Every open task priority/sequence is consistent with the objectives ordering', 'A triage history event summarizes the changes'],
  });
  return { queued: true, id: t.id };
}

// ---- audits -----------------------------------------------------------------
// An audit is what makes a feature playtestable by a human: what it is, how to
// try it, and what to judge. Written by the runner that finishes a feature,
// read on the dashboard's Audit tab.
const AUDITS = join(QUEUE, 'audits');
// Audits are STRUCTURED, not prose. A free-form markdown report becomes a wall
// nobody reads, and worse, it cannot be reacted to line by line. This shape is
// short by construction and gives the dashboard something to hang a comment on:
//   { feature, epic, summary, try:[{do,shot}], evaluate:[..], rough:[..] }
export function listAudits() {
  try { return readdirSync(AUDITS).filter((f) => f.endsWith('.json')).sort().reverse(); } catch { return []; }
}
export function readAudit(name) {
  if (!/^[a-z0-9._-]+\.json$/i.test(name)) return null;
  return readJSON(join(AUDITS, name));
}

// The Ready to try surface draws a CARD per report, so it needs the feature
// name, the one-line summary and the step count for every report before you
// open any of them. Three hundred fetches is not an option and neither is
// putting a megabyte of report bodies on a four-second poll, so the index is
// built HERE: just the header fields, once, cached until the audits directory
// changes. Three hundred reports parse in single-digit milliseconds cold and a
// cache hit costs one readdir plus a stat per file.
//
// The day a report landed comes from its FILE NAME (YYYY-MM-DD-slug.json).
// The moment it landed is the file's creation time (`at`), trusted only when
// it falls within a day of that name (a name is a UTC day, a clock is local; a
// file re-created long after by a checkout is not when it landed). Rows are
// newest first by `at`, falling back to the named day, so Ready to try reads as
// a timeline (the user, 2026-10-24: "time on the left descending so i can see
// the newest activity of things to try up top").
// The switches an audit's setup changed from the release's defaults, judged
// against the app's own list rather than the audit's word for it. An audit
// records them as `"switched": { "<switch>": true|false }`, the same shape a
// walk's setup uses; a bare list of names means each was switched on. Naming
// a switch at the value it already has is not a change. Any change at all
// means a person running the release as it ships cannot try the audit as
// written, so the dashboard shows it as not reachable yet.
export function auditSwitchesChanged(a, defaults = null) {
  const raw = a && a.switched;
  if (!raw || typeof raw !== 'object') return [];
  const said = Array.isArray(raw) ? Object.fromEntries(raw.map((n) => [String(n), true])) : raw;
  let flagsOn = defaults;
  if (!flagsOn) { try { flagsOn = catalogDefaults(a.release === 'current' ? 'current' : 'next'); } catch { flagsOn = {}; } }
  return Object.entries(said)
    .filter(([name, on]) => typeof on === 'boolean' && (name in flagsOn ? flagsOn[name] !== on : on))
    .map(([name]) => name)
    .sort();
}

let auditIndexCache = null; // { key, rows }
export function auditIndex() {
  let names;
  try { names = readdirSync(AUDITS).filter((f) => f.endsWith('.json')); } catch { return []; }
  names.sort().reverse();
  let stamp = 0;
  for (const n of names) { try { stamp += statSync(join(AUDITS, n)).mtimeMs; } catch { /* raced with a write */ } }
  // A switch turned on by default in the app changes what an audit's
  // `switched` means, so the list of switches is part of the key.
  try { stamp += statSync(join(REPO, 'Sources', 'PhotonzCore', 'FeatureCatalog.swift')).mtimeMs; } catch { /* a queue with no app beside it */ }
  const key = names.length + ':' + stamp;
  if (auditIndexCache && auditIndexCache.key === key) return auditIndexCache.rows;
  const rows = [];
  for (const name of names) {
    const a = readJSON(join(AUDITS, name));
    if (!a) continue; // a half-written report must not take the whole page down
    const m = name.match(/^(\d{4}-\d{2}-\d{2})-(.*)\.json$/);
    const day = m ? Date.parse(m[1] + 'T00:00:00Z') : NaN;
    let born = NaN;
    try { born = statSync(join(AUDITS, name)).birthtimeMs; } catch { /* raced with a write */ }
    const at = Number.isFinite(day) && born >= day - 86400000 && born < day + 2 * 86400000 ? Math.round(born) : null;
    rows.push({
      name,
      date: m ? m[1] : '',
      at,
      // what the list sorts on: the moment when there is one, else noon of the named day
      sortAt: at ?? (Number.isFinite(day) ? day + 43200000 : 0),
      // a report always has a feature; the slug is the fallback so a card is
      // never blank, and the date prefix is dropped because the card dates it
      feature: a.feature || (m ? m[2] : name.replace(/\.json$/, '')).replace(/-/g, ' '),
      epic: a.epic || '',
      summary: a.summary || '',
      steps: (a.try || []).length,
      questions: (a.evaluate || []).length,
      rough: (a.rough || []).length,
      switched: auditSwitchesChanged(a),
    });
  }
  rows.sort((x, y) => y.sortAt - x.sortAt || (x.name < y.name ? 1 : x.name > y.name ? -1 : 0));
  auditIndexCache = { key, rows };
  return rows;
}

// Feedback is the point of the Audit tab: a reaction becomes a task, with the
// thing being reacted to quoted so a runner does not have to guess.
export function addFeedback({ audit, anchor = '', quote = '', text, epic = '' }) {
  if (!text || !text.trim()) throw new Error('feedback needs text');
  const t = addTask({
    title: 'Feedback: ' + text.trim().split(/[.!?\n]/)[0].slice(0, 70),
    goal: text.trim(),
    epic,
    priority: 'p1-high',
    area: 'app',
    source: 'audit feedback',
    acceptance: ['The thing the user described is changed, or a decision is opened explaining why not'],
    notes: `Filed from the audit ${audit}${anchor ? ` (${anchor})` : ''}.` +
      (quote ? `\n\nWhat they were reacting to:\n"${quote}"` : '') +
      `\n\nTheir words:\n"${text.trim()}"`,
  });
  appendEvent('feedback_filed', { id: t.id, audit, anchor });
  return t;
}

// ---- digests ----------------------------------------------------------------
export function listDigests() {
  ensureDirs();
  return readdirSync(DIGESTS).filter((f) => f.endsWith('.md')).sort().reverse();
}
export function readDigest(name) {
  try { return readFileSync(join(DIGESTS, name), 'utf8'); } catch { return null; }
}

// ---- manager reports --------------------------------------------------------
// Written by the manager pass (queue/bin/manager-prompt.md) each time the loop
// refills the queue: where the app stands against the objectives, findings by
// lens, and the tasks filed. Newest first.
export function listManagerReports() {
  try { return readdirSync(MANAGER).filter((f) => f.endsWith('.md')).sort().reverse(); } catch { return []; }
}
export function readManagerReport(name) {
  try { return readFileSync(join(MANAGER, name), 'utf8'); } catch { return null; }
}

// ---- aggregate state for the dashboard --------------------------------------
// `tasks` is the only large thing left in here and only ONE tab draws it, so
// the dashboard asks for it (/api/state?tasks=1) while it is on the Tasks tab
// and leaves it out everywhere else. It defaults to on, so `queue.mjs state`
// and anything else calling this directly still gets the whole picture.
// One row per runner pass in the window that handed its task back still open:
// the loop records the hand-back (in_progress to pending) with the pass's own
// closing line. The pass that closed a task is already its Completed row.
export function passesSince(history, rawTasks, cutoff) {
  const titles = new Map(rawTasks.map((t) => [t.id, t.title || '']));
  return history
    .filter((e) => e && e.ev === 'task_pending' && e.from === 'in_progress' && e.note && (e.t || '') >= cutoff)
    .map((e) => ({ id: e.id, title: titles.get(e.id) || e.id, ended: e.t, note: String(e.note).slice(0, 240) }))
    .sort((x, y) => y.ended.localeCompare(x.ended));
}

export function aggregateState({ tasks: includeTasks = true } = {}) {
  const raw = readAllTasks();
  const tasks = raw.map(taskRow);
  const decisions = readDecisions();
  const history = readHistory();
  const status = readStatus();
  const alive = loopAlive(status);
  const cutoff24 = new Date(Date.now() - 24 * 3600 * 1000).toISOString();

  // daily series for charts: per-day created/completed plus running totals
  const days = {};
  let totalCreated = 0, totalDone = 0;
  for (const e of history) {
    const d = day(e.t);
    days[d] = days[d] || { day: d, created: 0, completed: 0 };
    if (e.ev === 'task_created') { days[d].created++; totalCreated++; }
    if (e.ev === 'task_done') { days[d].completed++; totalDone++; }
  }
  const series = Object.values(days).sort((a, b) => a.day.localeCompare(b.day));
  let open = 0;
  for (const s of series) { open += s.created - s.completed; s.open = open; }

  const digestNames = listDigests();
  const managerNames = listManagerReports();
  return {
    objectives: readObjectives(),
    generated: now(),
    loop: {
      ...status,
      alive,
      stale: !alive && status.state === 'running',
      health: status.health || 'ok',
      consecutiveFailures: status.consecutiveFailures || 0,
      lastError: status.lastError || null,
      script: loopScript(status, alive),
    },
    // history is already read whole above; hand it over rather than read it
    // again on every four-second poll
    walkCheck: walkCheckState(),
    secondLook: secondLookState(raw),
    leftovers: leftoversState(),
    // The app the user actually opens. Says nothing at all when it is current,
    // which is the normal case; see devAppState for why it is only ever a
    // report and never a fix.
    devApp: devAppState(),
    // Whether the last finished CI run on main passed, as the loop last read
    // it before a task (queue/bin/ci-main.mjs). Red for a week in November
    // 2026 with nothing on this page saying so.
    ci: ciMainState(),
    // list rows only, see taskRow: the poll used to carry every task's whole
    // log and was three megabytes fifteen times a minute
    ...(includeTasks ? { tasks } : {}),
    counts: {
      byPriority: Object.fromEntries(PRIORITIES.map((p) => [p, tasks.filter((t) => t.priority === p && t.status !== 'done' && t.status !== 'dropped').length])),
      byStatus: ['pending', 'in_progress', 'blocked', 'done', 'dropped'].reduce((m, s) => ({ ...m, [s]: tasks.filter((t) => t.status === s).length }), {}),
      total: tasks.length,
    },
    // Pending questions are read in full; answered ones are headers only. The
    // ten most recent answered decisions carry their whole option set with all
    // its prose, which nothing on the page reads.
    decisions: {
      pending: decisions.filter((d) => d.status === 'pending'),
      resolved: decisions.filter((d) => d.status === 'resolved').slice(0, 10)
        .map((d) => ({ id: d.id, taskId: d.taskId, question: d.question, status: d.status, created: d.created, answer: d.answer })),
    },
    // Newest first: the Summary card reads top down as "what just shipped".
    // It was in task-file order until 2026-11-27, when the user saw a task
    // finished at 14:38 fourth of eight.
    completed24h: tasks.filter((t) => t.status === 'done' && (t.completed || '') >= cutoff24)
      .sort((a, b) => (b.completed || '').localeCompare(a.completed || '')),
    // Passes that landed work on a task still open. A long task ran three hour
    // long passes from 02:34 to 05:44 on 2026-12-01 and the card read "3h ago",
    // as if nothing had happened (the user: "i expected Completed, last 24 hours
    // to tell me these things").
    passes24h: passesSince(history, raw, cutoff24),
    next: tasks.filter((t) => t.status === 'pending').sort((a, b) => PRIORITIES.indexOf(a.priority) - PRIORITIES.indexOf(b.priority) || (a.seq ?? Infinity) - (b.seq ?? Infinity) || (a.created || '').localeCompare(b.created || '')).slice(0, 8),
    series,
    // headers only: some events (a decision opening, for one) carry their whole
    // payload, and the feed shows a verb, a title and a time
    history: history.slice(-80).reverse().map((e) => ({ t: e.t, ev: e.ev, id: e.id, title: e.title, priority: e.priority })),
    // Names only. The body used to ride along on every poll, which put the
    // whole of today's digest (7KB of markdown) into a payload the dashboard
    // fetches every 4 seconds and re-parses. The page fetches the one digest it
    // is showing from /api/digest/<name> instead.
    digests: { list: digestNames, latest: digestNames[0] || null },
    manager: { list: managerNames, latest: managerNames[0] || null },
    // a count, not the names: the page uses this to know when a new report
    // arrived, and reads the reports themselves from /api/audit-index
    audits: listAudits().length,
  };
}
