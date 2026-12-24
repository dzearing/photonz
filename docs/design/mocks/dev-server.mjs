// Photonz mock dev server + livereload. Stable repo path so it survives context resets.
// Start (detached):  cd docs/design/mocks && nohup node dev-server.mjs >/tmp/photonz-mock-server.log 2>&1 & disown
import http from 'node:http';
import { readFile } from 'node:fs/promises';
import { watch, statSync, readFileSync, openSync, readSync, closeSync } from 'node:fs';
import { extname, join, normalize, dirname } from 'node:path';
import { fileURLToPath, pathToFileURL } from 'node:url';
import { execFile } from 'node:child_process';
const ROOT = dirname(fileURLToPath(import.meta.url)); // docs/design/mocks
const TYPES = { '.html': 'text/html;charset=utf-8', '.css': 'text/css', '.js': 'text/javascript', '.svg': 'image/svg+xml', '.json': 'application/json', '.png': 'image/png', '.jpg': 'image/jpeg', '.jpeg': 'image/jpeg', '.webp': 'image/webp', '.gif': 'image/gif' };
// An audit's screenshots live beside its markdown in queue/audits/, outside
// ROOT, so the Ready to try tab needs its own route to reach them. Images only.
const AUDIT_ASSETS = join(ROOT, '..', '..', '..', 'queue', 'audits');
// dev livereload: poll a change counter and reload when it moves.
//
// This used to be an SSE stream, and that is what made mock pages "hang on
// load" with no error anywhere. An SSE stream never ends, and a browser allows
// only ~6 concurrent HTTP/1.1 connections per origin. One permanent stream per
// open page meant that at about five tabs — and index.html costs two by itself,
// one for the shell and one for its iframe — the next request to this origin
// never got a connection. It was queued, not failing, so there was nothing in
// the console and the page just sat there. The long-standing "lang-resize.html
// hangs the tab" note was this; it was never about that page.
//
// Gating the stream on document.hidden was the first fix and it was not enough:
// background tabs kept the connection anyway. A 1s poll cannot starve the pool
// at all, because each request is short-lived — which matters more here than
// the elegance of a push, on localhost, for a mock server.
const LR = `<script>(function(){
var rev=null;
// A page (or a page framed inside this one) can hold the reload while
// somebody is looking at something a reload would throw away, such as the
// dashboard's screenshot viewer: window.__holdReload() returning true. The
// change is not lost, it reloads on the first tick after the hold lifts.
function held(){try{if(window.__holdReload&&window.__holdReload())return true;
  var fs=document.querySelectorAll('iframe');for(var i=0;i<fs.length;i++){var w=fs[i].contentWindow;
  if(w&&w.__holdReload&&w.__holdReload())return true;}}catch(e){}return false;}
function tick(){
  if(document.hidden)return;
  fetch('/__rev',{cache:'no-store'}).then(function(r){return r.text();}).then(function(t){
    if(rev!==null&&t!==rev){if(held())return;location.reload();return;}
    rev=t;
  }).catch(function(){});
}
tick();setInterval(tick,1000);
document.addEventListener('visibilitychange',function(){if(!document.hidden)tick();});
})();</script>`;
let rev = 0;
watch(ROOT, { recursive: true }, () => { rev++; });
// The two shared bundles are ASSEMBLED per request from the base file plus one
// file per component (shared/components/, ordered by order.json). Components get
// their own small files; pages keep the same two URLs and the same execution
// order, so a page's inline <script> still runs after the DS. See
// shared/components/README.md. `node shared/build-ds.mjs` writes the same output.
export async function assemble(kind) {
  const dir = join(ROOT, 'shared', 'components');
  let order = { css: [], js: [] };
  try { order = JSON.parse(await readFile(join(dir, 'order.json'), 'utf8')); } catch (_) {}
  const parts = [await readFile(join(ROOT, 'shared', `photonz-ds.${kind}`), 'utf8')];
  for (const name of order[kind] || []) {
    try {
      parts.push(`\n/* ===== component: ${name}.${kind} ===== */\n` +
        await readFile(join(dir, `${name}.${kind}`), 'utf8'));
    } catch (_) { /* a component may be CSS-only or JS-only */ }
  }
  return parts.join('\n');
}

// ---- task queue API (backs the Project dashboard pages) --------------------
// Implementation lives in queue/bin/queue-lib.mjs at the repo root; the queue
// itself is outside ROOT on purpose so status writes never trip livereload.
const QUEUE_LIB = join(ROOT, '..', '..', '..', 'queue', 'bin', 'queue-lib.mjs');
let q = null;
let qStamp = 0;
// Node caches an imported module forever, so this server used to serve
// whatever the queue library looked like the day it was started. That is the
// same trap the go loop was in: on 2026-09-09 the loop was running a copy of
// itself from four days earlier and this server was a day behind, so the very
// warning about the stale loop could not have reached the page. Re-import when
// the file changes, keyed on its mtime, and the dashboard is never behind the
// queue again.
async function queueLib() {
  let mtime = 0;
  try { mtime = statSync(QUEUE_LIB).mtimeMs; } catch {}
  if (!q || mtime !== qStamp) {
    try {
      q = await import(pathToFileURL(QUEUE_LIB).href + '?v=' + mtime);
      qStamp = mtime;
    } catch (e) { console.error('queue lib unavailable:', e.message); }
  }
  return q;
}
function readBody(req) {
  return new Promise((resolve, reject) => {
    let data = '';
    req.on('data', (c) => { data += c; if (data.length > 1e6) req.destroy(); });
    req.on('end', () => { try { resolve(data ? JSON.parse(data) : {}); } catch (e) { reject(e); } });
    req.on('error', reject);
  });
}

// The running card: what the task in flight has said and done, grouped into
// steps (one prose line from the runner and the tool calls that followed it),
// with when the task was claimed. Times come from queue/runner-feed.jsonl
// (written by queue/bin/stream-format.mjs); a runner started before that feed
// existed is read from the tail of loop.log instead, in order but untimed.
const QUEUE = process.env.PHOTONZ_QUEUE_DIR || join(ROOT, '..', '..', '..', 'queue');
const ANSI = /\x1b\[[0-9;]*m/g;
function tailText(file, bytes) {
  try {
    const size = statSync(file).size, start = Math.max(0, size - bytes);
    const fd = openSync(file, 'r'); const buf = Buffer.alloc(size - start);
    readSync(fd, buf, 0, buf.length, start); closeSync(fd);
    return buf.toString('utf8');
  } catch { return ''; }
}
function runnerSteps() {
  let status = {};
  try { status = JSON.parse(readFileSync(join(QUEUE, 'status.json'), 'utf8')); } catch {}
  const task = status.task;
  if (!task || !task.id) return { task: null, steps: [] };
  let claimedAt = null;
  try {
    const t = JSON.parse(readFileSync(task.file, 'utf8'));
    for (const e of t.log || []) if (e.note === 'claimed by go loop') claimedAt = e.t;
  } catch {}
  const steps = [];
  const push = (text, t, warn) => steps.push({ text, t: t || null, tools: [], warn: !!warn });
  const tool = (name, detail, t) => { if (!steps.length) push('Getting started', t); steps[steps.length - 1].tools.push({ name, detail, t: t || null }); };
  let timed = false;
  if (claimedAt) {
    for (const line of tailText(join(QUEUE, 'runner-feed.jsonl'), 3e6).split('\n')) {
      let e; try { e = JSON.parse(line); } catch { continue; }
      if (!e.t || e.t < claimedAt) continue;
      timed = true;
      if (e.kind === 'say') push(e.text, e.t);
      else if (e.kind === 'tool') tool(e.name, e.detail, e.t);
    }
  }
  if (!timed) {
    const text = tailText(join(QUEUE, 'loop.log'), 4e6);
    const at = text.lastIndexOf('running task ' + task.id);
    if (at >= 0) {
      for (let line of text.slice(at).split('\n').slice(1)) {
        line = line.replace(ANSI, '').trimEnd();
        if (!line.trim() || /^session \S+ started/.test(line.trim())) continue;
        const m = line.match(/^\s*▸ (\S+)\s+(.*)$/);
        if (m) tool(m[1], m[2]);
        else if (/^\[go-loop\]/.test(line)) push(line.replace(/^\[go-loop\]\s*/, ''), null, true);
        else if (!/^■ runner finished/.test(line)) push(line.trim());
      }
    }
  }
  return { task: { id: task.id, title: task.title, priority: task.priority }, claimedAt, timed, note: status.note || '', steps };
}
async function handleApi(req, res, url) {
  const lib = await queueLib();
  const send = (code, obj) => { res.writeHead(code, { 'content-type': 'application/json', 'cache-control': 'no-store' }); res.end(JSON.stringify(obj)); };
  if (!lib) return send(503, { error: 'queue unavailable' });
  const query = new URL(req.url, 'http://127.0.0.1').searchParams;
  try {
    // The four-second poll. `tasks=1` adds the task list, which only the Tasks
    // tab draws; without it the payload is a fifth of the size.
    if (req.method === 'GET' && url === '/api/runner') return send(200, runnerSteps());
    if (req.method === 'GET' && url === '/api/state') return send(200, lib.aggregateState({ tasks: query.get('tasks') === '1' }));
    if (req.method === 'GET' && url === '/api/counts') {
      const tasks = lib.readAllTasks();
      const open = tasks.filter((t) => ['pending', 'in_progress', 'blocked'].includes(t.status)).length;
      const decisions = lib.readDecisions().filter((d) => d.status === 'pending').length;
      return send(200, { open, decisions, audits: lib.listAudits().length });
    }
    if (req.method === 'GET' && url.startsWith('/api/decision-brief/')) {
      const id = decodeURIComponent(url.slice('/api/decision-brief/'.length));
      const body = lib.readDecisionBrief(id);
      return body === null ? send(404, { error: 'no brief' }) : send(200, { id, body });
    }
    // screenshots live beside their audit
    if (req.method === 'GET' && url.startsWith('/api/audit-shot/')) {
      const name = decodeURIComponent(url.slice('/api/audit-shot/'.length));
      if (!/^[a-z0-9._-]+\.(png|jpg|jpeg|svg)$/i.test(name)) return send(400, { error: 'bad name' });
      try {
        const buf = await readFile(join(ROOT, '..', '..', '..', 'queue', 'audits', name));
        res.writeHead(200, { 'content-type': name.endsWith('.png') ? 'image/png' : name.endsWith('.svg') ? 'image/svg+xml' : 'image/jpeg', 'cache-control': 'no-store' });
        return res.end(buf);
      } catch { return send(404, { error: 'no shot' }); }
    }
    // One request draws the whole Ready to try list: header fields only, no
    // bodies. Fetched once per page, not on the four-second state poll.
    if (req.method === 'GET' && url === '/api/audit-index') {
      const t0 = Date.now();
      const rows = lib.auditIndex();
      return send(200, { count: rows.length, ms: Date.now() - t0, audits: rows });
    }
    if (req.method === 'GET' && url.startsWith('/api/audit/')) {
      const name = decodeURIComponent(url.slice('/api/audit/'.length));
      const body = lib.readAudit(name);
      return body === null ? send(404, { error: 'not found' }) : send(200, { name, body });
    }
    if (req.method === 'GET' && url.startsWith('/api/digest/')) {
      const name = decodeURIComponent(url.slice('/api/digest/'.length));
      if (!/^[\d-]+\.md$/.test(name)) return send(400, { error: 'bad digest name' });
      const body = lib.readDigest(name);
      return body === null ? send(404, { error: 'not found' }) : send(200, { name, body });
    }
    if (req.method === 'POST' && url === '/api/feedback') {
      const { audit, anchor, quote, text, epic } = await readBody(req);
      const t = lib.addFeedback({ audit, anchor, quote, text, epic });
      return send(200, { id: t.id, title: t.title });
    }
    // A report's try step that starts from a long reference edit carries an
    // "Open in Photonz Dev" button, and this is it: the script opens the
    // person's own copy in the Dev app with `open -a`, never building or
    // quitting it. Only the three lengths reach the shell.
    if (req.method === 'POST' && url === '/api/open-reference-edit') {
      const { minutes } = await readBody(req);
      if (![6, 20, 60].includes(minutes)) return send(400, { ok: false, error: 'the reference edit is 6, 20 or 60 minutes' });
      const repo = join(ROOT, '..', '..', '..');
      return execFile(join(repo, 'Scripts', 'perf', 'reference-edit.sh'), [String(minutes), '--dev'],
        { cwd: repo, timeout: 600000 }, (error, stdout, stderr) => {
          if (error) return send(500, { ok: false, error: String(stderr || error.message).trim().split('\n').pop() });
          send(200, { ok: true, said: String(stdout).trim() });
        });
    }
    if (req.method === 'POST' && url === '/api/objectives') {
      const { epics } = await readBody(req);
      return send(200, lib.writeObjectives(epics));
    }
    if (req.method === 'POST' && url === '/api/retriage') {
      return send(200, lib.requestRetriage());
    }
    if (req.method === 'POST' && url === '/api/decide') {
      const { id, choice, note } = await readBody(req);
      return send(200, lib.resolveDecision(id, choice, note || ''));
    }
    // Taking a card down is not answering it: the question leaves the page, the
    // task it was blocking stays blocked, and the reason is kept in its place.
    if (req.method === 'POST' && url === '/api/withdraw') {
      const { id, reason } = await readBody(req);
      try { return send(200, lib.withdrawDecision(id, reason || '')); }
      catch (e) { return send(400, { error: String(e.message || e) }); }
    }
    // Everything the queue knows about ONE task: goal, checklist, working
    // detail and the whole log. The dashboard's detail dialog fetches this when
    // it opens, so the poll can leave all of it out.
    if (req.method === 'GET' && url.startsWith('/api/task/')) {
      const id = decodeURIComponent(url.slice('/api/task/'.length));
      const t = lib.readTaskDetail(id);
      return t ? send(200, t) : send(404, { error: 'not found' });
    }
    // Search reads the fields the poll no longer carries, so it runs here.
    if (req.method === 'GET' && url === '/api/task-search') {
      const q = query.get('q') || '';
      return send(200, { q: q.trim().toLowerCase(), ids: lib.searchTasks(q) });
    }
    if (req.method === 'POST' && url === '/api/task') {
      const { title, priority, notes } = await readBody(req);
      if (!title) return send(400, { error: 'title required' });
      return send(200, lib.addTask({ title, priority, notes: notes || '', source: 'dashboard' }));
    }
    if (req.method === 'POST' && url === '/api/task/update') {
      const { id, priority, status, note, seq } = await readBody(req);
      let t = null;
      if (priority) t = lib.setPriority(id, priority);
      if (typeof seq === 'number') t = lib.setSeq(id, seq);
      if (status) t = lib.setStatus(id, status, note || 'set from dashboard');
      return t ? send(200, { id: t.id, priority: t.priority, status: t.status, seq: t.seq }) : send(400, { error: 'nothing to update' });
    }
    return send(404, { error: 'unknown api route' });
  } catch (e) { return send(500, { error: String(e.message || e) }); }
}

const REELS = join(process.env.PHOTONZ_QUEUE_DIR || join(ROOT, '..', '..', '..', 'queue'), 'reels');
// Blind listening (queue/listening/, made by queue/bin/listen.mjs): the pairs,
// without which side is which, the votes so far, and the audio. A vote is
// appended to votes.jsonl, where the loop reads it.
const LISTEN = join(process.env.PHOTONZ_QUEUE_DIR || join(ROOT, '..', '..', '..', 'queue'), 'listening');
async function serveListening(req, res, url) {
  const { appendFile } = await import('node:fs/promises');
  const json = (code, body) => { res.writeHead(code, { 'content-type': TYPES['.json'], 'cache-control': 'no-store' }); res.end(JSON.stringify(body)); };
  if (url === '/api/listen' && req.method === 'GET') {
    let pairs = [], votes = [];
    try { pairs = JSON.parse(await readFile(join(LISTEN, 'pairs.json'), 'utf8')); } catch {}
    try { votes = (await readFile(join(LISTEN, 'votes.jsonl'), 'utf8')).split('\n').filter(Boolean).map((l) => JSON.parse(l)); } catch {}
    const voted = new Set(votes.map((v) => v.pair));
    // Pairs the user put away ("Dismiss" on the page, 2026-12-04: "245 takes,
    // i can't listen and rate them all"): kept, never shown by default.
    let dismissed = {};
    try { dismissed = JSON.parse(await readFile(join(LISTEN, 'dismissed.json'), 'utf8')).pairs || {}; } catch {}
    let noted = new Set();
    try { noted = new Set((await readFile(join(LISTEN, 'notes.jsonl'), 'utf8')).split('\n').filter(Boolean).map((l) => { try { return JSON.parse(l).ref; } catch { return null; } })); } catch {}
    // `says` is what changed in the round and, for a pair, what to listen for; never which side is which.
    // A side with `video` plays the take under the picture it was made for (reel lab rounds).
    const says = pairs.rounds || {};
    // Newest first (the user, 2026-12-01: old rounds sat in front of new ones).
    // A pair carries no date, so it is when its takes were written; a round's
    // pairs stay together, in their own order, at the time of its newest take.
    const madeAt = (f) => { try { return statSync(join(LISTEN, 'audio', f)).mtimeMs; } catch { return 0; } };
    const list = (pairs.pairs || []).map((p, i) => ({ id: p.id, round: p.round || pairs.round, says: says[p.round || pairs.round] || null,
      pairSays: p.says || null, label: p.label, task: p.task || pairs.task || null, a: p.a.video || p.a.audio, b: p.b.video || p.b.audio,
      video: Boolean(p.a.video && p.b.video), voted: voted.has(p.id), dismissed: Boolean(dismissed[p.id]), noted: noted.has(p.id), kind: p.kind || 'compare',
      made: Math.max(madeAt(p.a.video || p.a.audio), madeAt(p.b.video || p.b.audio)), i }));
    const roundAt = {};
    for (const p of list) roundAt[p.round] = Math.max(roundAt[p.round] || 0, p.made);
    list.sort((x, y) => (roundAt[y.round] - roundAt[x.round]) || (x.i - y.i));
    return json(200, list.map(({ i, made, ...p }) => ({ ...p, made: made ? new Date(made).toISOString() : null })));
  }
  // Put pairs away, or bring them back: {"ids": [...], "undo": false}.
  if (url === '/api/listen/dismiss' && req.method === 'POST') {
    let body = '';
    for await (const c of req) body += c;
    let v;
    try { v = JSON.parse(body || '{}'); } catch { return json(400, { error: 'bad json' }); }
    const ids = Array.isArray(v.ids) ? v.ids.filter((x) => typeof x === 'string' && x.length < 300) : [];
    if (!ids.length) return json(400, { error: 'ids required' });
    const file = join(LISTEN, 'dismissed.json');
    let d = { pairs: {} };
    try { d = JSON.parse(await readFile(file, 'utf8')); d.pairs = d.pairs || {}; } catch {}
    const now = new Date().toISOString();
    for (const id of ids) { if (v.undo) delete d.pairs[id]; else d.pairs[id] = now; }
    const { writeFile } = await import('node:fs/promises');
    await writeFile(file, JSON.stringify(d, null, 1) + '\n');
    return json(200, { count: Object.keys(d.pairs).length });
  }
  if (url === '/api/listen/vote' && req.method === 'POST') {
    let body = '';
    for await (const c of req) body += c;
    let v;
    try { v = JSON.parse(body || '{}'); } catch { return json(400, { error: 'bad json' }); }
    if (!v.pair || !['a', 'b', 'same'].includes(v.prefer)) return json(400, { error: 'pair and prefer (a, b or same) required' });
    const grade = (g) => (Number.isInteger(g) && g >= 1 && g <= 5 ? g : null);
    const TAGS = ['Muddy', 'Harsh', 'Squashed', 'Chords', 'Melody', 'Cheesy', 'Glitchy', 'Boring', 'Mood', 'Jump', 'Beat', 'Song'];
    const tags = (t) => (Array.isArray(t) ? t.filter((x) => TAGS.includes(x)) : []);
    const line = { t: new Date().toISOString(), pair: String(v.pair), prefer: v.prefer, gradeA: grade(v.gradeA), gradeB: grade(v.gradeB),
      tagsA: tags(v.tagsA), tagsB: tags(v.tagsB) };
    await appendFile(join(LISTEN, 'votes.jsonl'), JSON.stringify(line) + '\n');
    return json(200, line);
  }
  const name = decodeURIComponent(url.slice('/listen/'.length));
  if (!/^[a-z0-9._-]+\.(m4a|mp3|wav|mp4)$/i.test(name)) { res.writeHead(400); return res.end('no'); }
  const file = join(LISTEN, 'audio', name);
  let size;
  try { size = statSync(file).size; } catch { res.writeHead(404); return res.end('not found'); }
  const type = name.endsWith('.m4a') ? 'audio/mp4' : name.endsWith('.mp3') ? 'audio/mpeg' : name.endsWith('.mp4') ? 'video/mp4' : 'audio/wav';
  const range = /bytes=(\d*)-(\d*)/.exec(req.headers.range || '');
  const { createReadStream } = await import('node:fs');
  if (range) {
    const start = range[1] ? Number(range[1]) : Math.max(0, size - Number(range[2]));
    const end = range[1] && range[2] ? Math.min(Number(range[2]), size - 1) : size - 1;
    res.writeHead(206, { 'content-type': type, 'accept-ranges': 'bytes', 'content-length': end - start + 1,
      'content-range': `bytes ${start}-${end}/${size}` });
    return createReadStream(file, { start, end }).pipe(res);
  }
  res.writeHead(200, { 'content-type': type, 'accept-ranges': 'bytes', 'content-length': size });
  return createReadStream(file).pipe(res);
}
async function serveReels(req, res, url) {
  if (url === '/api/reels') {
    // queue/reels/private/ (never in git: spec ads for real brands) is listed
    // beside the public reels, newest first across both.
    let list = [];
    for (const sub of ['', 'private']) {
      try {
        for (const r of JSON.parse(await readFile(join(REELS, sub, 'reels.json'), 'utf8')))
          list.push(sub ? { ...r, file: `private/${r.file}`, private: true } : r);
      } catch {}
    }
    list.sort((a, b) => (b.added || '').localeCompare(a.added || ''));
    res.writeHead(200, { 'content-type': TYPES['.json'], 'cache-control': 'no-store' });
    return res.end(JSON.stringify(list.filter((r) => { try { statSync(join(REELS, r.file)); return true; } catch { return false; } })));
  }
  const name = decodeURIComponent(url.slice('/reels/'.length));
  // refs/ beside a reel holds its reference films' posters, playable copies and
  // matched contact sheets (queue/bin/reel-refs.mjs).
  if (!/^(private\/)?(refs\/)?[a-z0-9._-]+\.(mp4|mov|gif|jpg|png)$/i.test(name)) { res.writeHead(400); return res.end('no'); }
  const file = join(REELS, name);
  let size;
  try { size = statSync(file).size; } catch { res.writeHead(404); return res.end('not found'); }
  const type = name.endsWith('.gif') ? 'image/gif' : name.endsWith('.mov') ? 'video/quicktime' : name.endsWith('.jpg') ? 'image/jpeg'
    : name.endsWith('.png') ? 'image/png' : 'video/mp4';
  const range = /bytes=(\d*)-(\d*)/.exec(req.headers.range || '');
  const { createReadStream } = await import('node:fs');
  if (range) {
    const start = range[1] ? Number(range[1]) : Math.max(0, size - Number(range[2]));
    const end = range[1] && range[2] ? Math.min(Number(range[2]), size - 1) : size - 1;
    res.writeHead(206, { 'content-type': type, 'accept-ranges': 'bytes', 'content-length': end - start + 1,
      'content-range': `bytes ${start}-${end}/${size}` });
    return createReadStream(file, { start, end }).pipe(res);
  }
  res.writeHead(200, { 'content-type': type, 'accept-ranges': 'bytes', 'content-length': size });
  return createReadStream(file).pipe(res);
}

// Stills, version by version (queue/pictures/, made by queue/bin/picture-add.mjs).
// private/ (never in git: reference photographs) is listed with the rest.
async function servePictures(req, res, url) {
  const dir = join(QUEUE_DIR, 'pictures');
  if (url === '/api/pictures') {
    const list = [], titles = {};
    const title = (id) => {
      if (!(id in titles)) {
        titles[id] = null;
        for (const pri of ['p0-critical', 'p1-high', 'p2-normal', 'p3-low']) {
          try { titles[id] = JSON.parse(readFileSync(join(QUEUE_DIR, 'tasks', pri, id + '.json'), 'utf8')).title; break; } catch {}
        }
      }
      return titles[id];
    };
    for (const sub of ['', 'private']) {
      try {
        for (const p of JSON.parse(await readFile(join(dir, sub, 'pictures.json'), 'utf8'))) {
          const file = sub ? `private/${p.file}` : p.file;
          try { statSync(join(dir, file)); } catch { continue; }
          list.push({ ...p, file, ...(/^[a-z0-9-]+$/.test(p.task || '') ? { taskTitle: title(p.task) } : {}) });
        }
      } catch (e) { if (e.code !== 'ENOENT') { res.writeHead(500); return res.end('unreadable list'); } }
    }
    res.writeHead(200, { 'content-type': TYPES['.json'], 'cache-control': 'no-store' });
    return res.end(JSON.stringify(list));
  }
  let name;
  try { name = decodeURIComponent(url.slice('/pictures/'.length)); } catch { name = ''; }
  if (!/^(private\/)?[a-z0-9_-][a-z0-9._-]*\.jpg$/i.test(name)) { res.writeHead(400); return res.end('no'); }
  try {
    const buf = await readFile(join(dir, name));
    res.writeHead(200, { 'content-type': 'image/jpeg', 'cache-control': 'max-age=3600' });
    return res.end(buf);
  } catch { res.writeHead(404); return res.end('not found'); }
}
// Notes the user writes while watching or listening (Reels and Listen pages):
// plain words, optionally pinned to a moment ("[0:13] an extra beat"). Asked
// for on 2026-11-29: buttons alone could not say "the whistle is off key" or
// "this transition is horrible", and the user did not know what "Squashed"
// meant. Each note is appended to queue/listening/notes.jsonl and written onto
// the task that made the reel or round, where its runner reads it.
const QUEUE_DIR = process.env.PHOTONZ_QUEUE_DIR || join(ROOT, '..', '..', '..', 'queue');
export function feedbackLine(v, now = new Date()) {
  const text = typeof v.text === 'string' ? v.text.trim().slice(0, 4000) : '';
  if (!text) return null;
  const clean = (x, n) => (typeof x === 'string' ? x.slice(0, n) : null);
  return { t: now.toISOString(), where: v.where === 'listen' || v.where === 'picture' ? v.where : 'reel', ref: clean(v.ref, 300), title: clean(v.title, 300),
    side: v.side === 'A' || v.side === 'B' ? v.side : null, task: /^[a-z0-9-]{3,80}$/.test(v.task || '') ? v.task : null, text };
}
async function serveFeedback(req, res) {
  const { appendFile } = await import('node:fs/promises');
  let body = '';
  for await (const c of req) body += c;
  let v;
  try { v = JSON.parse(body || '{}'); } catch { res.writeHead(400); return res.end('bad json'); }
  const line = feedbackLine(v);
  if (!line) { res.writeHead(400); return res.end('a note needs words'); }
  // A note on a finished task's reel has no runner to read it: it is marked
  // for the intake window, which files it (queue/listening/notes.jsonl, taskOpen false).
  if (line.task) {
    let status = null;
    for (const pri of ['p0-critical', 'p1-high', 'p2-normal', 'p3-low']) {
      try { status = JSON.parse(readFileSync(join(QUEUE_DIR, 'tasks', pri, line.task + '.json'), 'utf8')).status; break; } catch {}
    }
    line.taskOpen = status === 'pending' || status === 'in_progress' || status === 'blocked';
  }
  await appendFile(join(QUEUE_DIR, 'listening', 'notes.jsonl'), JSON.stringify(line) + '\n');
  if (line.task) {
    const what = `${line.where === 'listen' ? 'Listen round' : line.where === 'picture' ? 'Picture' : 'Reel'} "${line.title || line.ref}"${line.side ? `, take ${line.side}` : ''}`;
    const q = join(QUEUE_DIR, 'bin', 'queue.mjs');
    const cwd = join(QUEUE_DIR, '..');
    execFile('node', [q, 'log', line.task, `USER NOTE on ${what}: ${line.text}`], { cwd }, () => {
      // A Listen note sends its task round again, even a finished one (the
      // user, 2026-12-04: "The feedback should send another hillclimb on
      // that"). Its next round is refused until a measure of the noted
      // problem improves (queue/bin/listen.mjs gate).
      if (line.where === 'listen' && line.taskOpen === false) {
        execFile('node', [q, 'status', line.task, 'pending', `reopened by a Listen note: climb on "${line.text.slice(0, 120)}", measured, before any new round`], { cwd }, () => {});
      }
    });
  }
  res.writeHead(200, { 'content-type': TYPES['.json'], 'cache-control': 'no-store' });
  return res.end(JSON.stringify(line));
}

const server = http.createServer(async (req, res) => {
  const url = req.url.split('?')[0];
  // Reels (queue/reels/): the list and the videos, with byte ranges so a
  // <video> can seek and Safari will play at all.
  if (url === '/api/reels' || url.startsWith('/reels/')) return serveReels(req, res, url);
  if (url === '/api/pictures' || url.startsWith('/pictures/')) return servePictures(req, res, url);
  if (url === '/api/media-note' && req.method === 'POST') return serveFeedback(req, res);
  if (url === '/api/listen' || url === '/api/listen/vote' || url === '/api/listen/dismiss' || url.startsWith('/listen/')) return serveListening(req, res, url);
  if (url.startsWith('/api/')) return handleApi(req, res, url);
  const bundle = url === '/shared/photonz-ds.css' ? 'css'
    : url === '/shared/photonz-ds.js' ? 'js' : null;
  if (bundle) {
    try {
      const out = await assemble(bundle);
      res.writeHead(200, { 'content-type': TYPES['.' + bundle], 'cache-control': 'no-store' });
      return res.end(out);
    } catch (e) { res.writeHead(500); return res.end(String(e)); }
  }
  if (url === '/__rev') {
    res.writeHead(200, { 'content-type': 'text/plain', 'cache-control': 'no-store' });
    return res.end(String(rev));
  }
  if (url.startsWith('/audits/')) {
    const name = decodeURIComponent(url.slice('/audits/'.length));
    if (!/^[a-z0-9._-]+\.(png|jpe?g|webp|gif)$/i.test(name)) { res.writeHead(400); return res.end('no'); }
    try {
      const buf = await readFile(join(AUDIT_ASSETS, name));
      res.writeHead(200, { 'content-type': TYPES[extname(name).toLowerCase()], 'cache-control': 'no-store' });
      return res.end(buf);
    } catch { res.writeHead(404); return res.end('not found'); }
  }
  try {
    let p = decodeURIComponent(url); if (p === '/') p = '/index.html';
    const file = normalize(join(ROOT, p));
    if (!file.startsWith(ROOT)) { res.writeHead(403); return res.end('no'); }
    let buf = await readFile(file);
    const type = TYPES[extname(file)] || 'application/octet-stream';
    if (extname(file) === '.html') buf = Buffer.from(buf.toString().replace('</body>', LR + '</body>'));
    res.writeHead(200, { 'content-type': type, 'cache-control': 'no-store' });
    res.end(buf);
  } catch (e) { res.writeHead(404); res.end('not found'); }
});
// Port is fixed at 8791 for the real dashboard; PORT (with PHOTONZ_QUEUE_DIR)
// lets a second instance serve a throwaway queue beside it, which is how the
// runner-failure drill checks what the Summary hero actually renders.
const PORT = Number(process.env.PORT) || 8791;
server.listen(PORT, '127.0.0.1', () => console.log(`photonz mock dev server + livereload on http://127.0.0.1:${PORT}/`));
