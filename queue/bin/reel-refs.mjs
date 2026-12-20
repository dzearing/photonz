#!/usr/bin/env node
// What a reel was made from, and how different it is from the films it was
// judged against. Asked for on 2026-12-01: "i feel like these ads you're making
// are clones of existing ads. when you show them in reels, can you provide
// details on references used? i would like to see how different our reel is
// from the references."
//
//   node queue/bin/reel-refs.mjs <source.json> [<source.json> ...]   attach to the reel it names
//   node queue/bin/reel-refs.mjs --measure <source.json>              print the numbers only
//
// A source file says, for one reel, which films it was judged against and where
// every clip on its timeline came from (see queue/reels/README.md
// for the shape and the four kinds: reference, brand, page, ours). This script
// reads the reel's Photonz document (doc.json, the `doc` field), works out what
// fills the PICTURE at every twentieth of a second, and writes onto the reel's
// entry in reels.json a `refs` block the Reels page draws: the reference films
// (with a poster frame and a playable copy, kept beside the reel), a sources bar
// across the ad's length, the share of seconds by kind, and the plain "how ours
// differs" list. Brand ads are private, so their posters and copies go in
// queue/reels/private/refs/ and never in git.
//
// How the picture is measured: the canvas is a 32 by 18 grid; at each moment
// every cell belongs to the topmost clip covering it, or to us when no clip does
// (our backdrop, our type, black). Type over a brand's shot does not make the
// shot ours. A clip's keyed scale is ignored (a push of a few per cent).
import { existsSync, mkdirSync, readFileSync, writeFileSync, copyFileSync } from 'node:fs';
import { basename, dirname, join, resolve } from 'node:path';
import { execFileSync } from 'node:child_process';
import { fileURLToPath } from 'node:url';

const REPO = resolve(dirname(fileURLToPath(import.meta.url)), '..', '..');
const REELS = join(process.env.PHOTONZ_QUEUE_DIR || join(REPO, 'queue'), 'reels');
export const KINDS = ['reference', 'brand', 'page', 'ours'];
const STEP = 0.05, GX = 32, GY = 18;

// The picture's sources, from a Photonz document and a clip-name -> kind map.
// Returns { duration, slices: [{from,to,kind,film,clip}], share: {kind: 0..1}, seconds: {kind: s} }.
export function measureSources(doc, clips) {
  const W = doc.canvas?.width || 1920, H = doc.canvas?.height || 1080;
  const dur = Number(doc.durationSeconds) || 0;
  const layers = (doc.layers || []).filter((l) => l.kind === 'clip' && l.time && l.frame && !l.hidden);
  const missing = [...new Set(layers.map((l) => l.name).filter((n) => !clips[n]))];
  if (missing.length) throw new Error(`no kind for clip(s): ${missing.join(', ')}`);
  const seconds = Object.fromEntries(KINDS.map((k) => [k, 0]));
  const raw = [];
  for (let t = STEP / 2; t < dur; t += STEP) {
    const live = layers.filter((l) => l.time.inSeconds <= t && t < l.time.outSeconds && (l.opacity ?? 1) > 0.05);
    const cells = Object.fromEntries(KINDS.map((k) => [k, 0]));
    const byClip = {};
    for (let gy = 0; gy < GY; gy++) for (let gx = 0; gx < GX; gx++) {
      const x = (gx + 0.5) * W / GX, y = (gy + 0.5) * H / GY;
      const top = live.find((l) => x >= l.frame.x && x < l.frame.x + l.frame.width && y >= l.frame.y && y < l.frame.y + l.frame.height);
      const kind = top ? clips[top.name].kind : 'ours';
      cells[kind]++;
      if (top) byClip[top.name] = (byClip[top.name] || 0) + 1;
    }
    for (const k of KINDS) seconds[k] += STEP * cells[k] / (GX * GY);
    const kind = KINDS.reduce((a, b) => (cells[b] > cells[a] ? b : a), 'ours');
    const clip = kind === 'ours' && !Object.keys(byClip).some((n) => clips[n].kind === 'ours')
      ? null : Object.keys(byClip).filter((n) => clips[n].kind === kind).sort((a, b) => byClip[b] - byClip[a])[0] || null;
    raw.push({ t, kind, clip });
  }
  // Runs of the same kind and clip become one slice of the bar.
  const slices = [];
  for (const r of raw) {
    const last = slices[slices.length - 1];
    if (last && last.kind === r.kind && last.clip === r.clip) last.to = round(r.t + STEP / 2);
    else slices.push({ from: round(Math.max(0, r.t - STEP / 2)), to: round(r.t + STEP / 2), kind: r.kind, clip: r.clip });
  }
  for (const s of slices) {
    const c = s.clip ? clips[s.clip] : null;
    s.label = c ? (c.what || s.clip) : 'our type and backdrop';
    if (c?.film) s.film = c.film;
    if (c?.filmTitle) s.filmTitle = c.filmTitle;
  }
  const share = Object.fromEntries(KINDS.map((k) => [k, dur ? round(seconds[k] / dur, 3) : 0]));
  for (const k of KINDS) seconds[k] = round(seconds[k]);
  return { duration: dur, slices, share, seconds };
}

const round = (n, p = 2) => Math.round(n * 10 ** p) / 10 ** p;
const norm = (s) => String(s).toLowerCase().replace(/[^a-z0-9 ]+/g, ' ').replace(/\s+/g, ' ').trim();

// How many of our lines are a reference's own line (same words, case and
// punctuation aside, or a phrase of two words or more cut out of one). Each distinct line counts once,
// and the product's own name (`names`) is not a line anyone wrote.
export function sharedLines(lines = [], refLines = [], names = []) {
  const theirs = refLines.map(norm).filter(Boolean);
  const skip = new Set(names.map(norm));
  const ours = [...new Map(lines.map((l) => [norm(l), l])).entries()].filter(([n]) => n && !skip.has(n));
  // A phrase of two words or more inside the other, on word boundaries.
  const within = (a, b) => a.includes(' ') && ` ${b} `.includes(` ${a} `);
  const same = ours.filter(([n]) => theirs.some((r) => r === n || within(n, r) || within(r, n))).map(([, l]) => l);
  return { same: same.length, of: ours.length, lines: same };
}

// The originality bar for the next batches (BRIEF of batch 6 on): at least
// half the seconds ours, at most a quarter from the films the ad is judged
// against, and story, order and lines not a reference's.
export function originality(share, differs = []) {
  const f = (a) => (differs.find((d) => d.aspect === a) || {}).follows;
  const checks = [
    { says: 'Ours fills at least half', pass: share.ours >= 0.5, value: `${pct(share.ours)} ours` },
    { says: 'References fill a quarter or less', pass: share.reference <= 0.25, value: `${pct(share.reference)} theirs` },
    { says: 'Own story', pass: f('story') === 'no', value: f('story') || 'not judged' },
    { says: 'Own order', pass: f('order') === 'no', value: f('order') || 'not judged' },
    { says: 'Own lines', pass: f('lines') === 'no', value: f('lines') || 'not judged' },
  ];
  return { pass: checks.every((c) => c.pass), checks };
}
const pct = (x) => `${Math.round((x || 0) * 100)}%`;

function sh(cmd, args) { return execFileSync(cmd, args, { stdio: ['ignore', 'pipe', 'pipe'] }).toString().trim(); }
function duration(f) { try { return Number(sh('ffprobe', ['-v', 'error', '-show_entries', 'format=duration', '-of', 'csv=p=0', f])) || 0; } catch { return 0; } }

// A poster and a playable copy of each reference film beside the reel, and a
// matched contact sheet: eight frames of ours over eight of theirs, at the same
// fractions of each film's length.
function referenceAssets(ref, assetDir, rel) {
  if (!ref.file || !existsSync(ref.file)) return {};
  const safe = String(ref.id).replace(/[^A-Za-z0-9_-]/g, '_');
  const poster = join(assetDir, `${safe}.jpg`), video = join(assetDir, `${safe}.mp4`);
  const len = duration(ref.file);
  if (!existsSync(poster))
    sh('ffmpeg', ['-v', 'error', '-y', '-ss', String(Math.max(0, len * 0.3)), '-i', ref.file, '-frames:v', '1', '-vf', 'scale=480:-2', '-q:v', '4', poster]);
  if (!existsSync(video)) {
    let codec = '';
    try { codec = sh('ffprobe', ['-v', 'error', '-select_streams', 'v:0', '-show_entries', 'stream=codec_name', '-of', 'csv=p=0', ref.file]); } catch {}
    if (codec === 'h264' && !/\.webm$/i.test(ref.file)) copyFileSync(ref.file, video);
    else sh('ffmpeg', ['-v', 'error', '-y', '-i', ref.file, '-vf', 'scale=-2:min(ih\\,720)', '-c:v', 'libx264', '-crf', '24', '-preset', 'veryfast',
      '-pix_fmt', 'yuv420p', '-c:a', 'aac_at', '-b:a', '192k', '-movflags', '+faststart', video]);
  }
  return { poster: `${rel}/${basename(poster)}`, video: `${rel}/${basename(video)}`, seconds: round(len, 1) };
}

function matchedSheet(ours, ref, out) {
  if (existsSync(out)) return true;
  const a = duration(ours), b = duration(ref);
  if (!a || !b) return false;
  const tmp = join(dirname(out), `.sheet-${process.pid}`);
  mkdirSync(tmp, { recursive: true });
  const N = 8, files = [];
  for (const [src, len, tag] of [[ours, a, 'a'], [ref, b, 'b']])
    for (let i = 0; i < N; i++) {
      const f = join(tmp, `${tag}${i}.jpg`);
      sh('ffmpeg', ['-v', 'error', '-y', '-ss', String(len * (i + 0.5) / N), '-i', src, '-frames:v', '1', '-vf', 'scale=320:180:force_original_aspect_ratio=decrease,pad=320:180:(ow-iw)/2:(oh-ih)/2', f]);
      files.push(f);
    }
  const inputs = files.flatMap((f) => ['-i', f]);
  const layout = files.map((_, i) => `${(i % N) * 320}_${Math.floor(i / N) * 184}`).join('|');
  sh('ffmpeg', ['-v', 'error', '-y', ...inputs, '-filter_complex', `xstack=inputs=${files.length}:layout=${layout}:fill=black`, '-q:v', '4', out]);
  sh('rm', ['-rf', tmp]);
  return true;
}

// Build the refs block for one source file. `reelPath` is the reel's own video.
export function buildRefs(src, reelPath) {
  const doc = JSON.parse(readFileSync(src.doc.replace(/^~/, process.env.HOME), 'utf8'));
  const m = measureSources(doc, src.clips);
  const assetDir = join(dirname(reelPath), 'refs');
  const rel = dirname(reelPath) === REELS ? 'refs' : 'private/refs';
  mkdirSync(assetDir, { recursive: true });
  const stem = basename(reelPath).replace(/\.\w+$/, '');
  const references = (src.references || []).map((r) => {
    const a = referenceAssets(r, assetDir, rel);
    let sheet;
    if (r.file && existsSync(r.file)) {
      const out = join(assetDir, `${stem}--${String(r.id).replace(/[^A-Za-z0-9_-]/g, '_')}.jpg`);
      if (matchedSheet(reelPath, r.file, out)) sheet = `${rel}/${basename(out)}`;
    }
    const { file, ...pub } = r;
    // Seconds of OUR ad cut from this very film.
    const fromIt = m.slices.filter((s) => s.film === r.id).reduce((n, s) => n + (s.to - s.from), 0);
    return { ...pub, ...a, ...(sheet ? { sheet } : {}), usedSeconds: round(fromIt, 1) };
  });
  // Seconds of our ad each outside source fills.
  const bySource = {};
  for (const s of m.slices) {
    const key = s.kind === 'ours' ? 'ours' : `${s.kind}|${s.filmTitle || s.film || s.label}`;
    bySource[key] = bySource[key] || { kind: s.kind, title: s.kind === 'ours' ? 'Made by us' : (s.filmTitle || s.film || s.label), ...(s.film ? { film: s.film } : {}), seconds: 0 };
    bySource[key].seconds = round(bySource[key].seconds + (s.to - s.from));
  }
  const lines = sharedLines(src.lines, src.refLines, src.names || [src.product]);
  return {
    ad: src.ad, product: src.product, measured: new Date().toISOString(),
    references, share: m.share, seconds: m.seconds, duration: m.duration,
    bar: m.slices.map(({ from, to, kind, label, filmTitle }) => ({ from, to, kind, label, ...(filmTitle ? { filmTitle } : {}) })),
    sources: Object.values(bySource).sort((a, b) => b.seconds - a.seconds),
    lines: { ours: src.lines || [], theirs: src.refLines || [], same: lines.same, of: lines.of },
    differs: src.differs || [],
    originality: originality(m.share, src.differs),
  };
}

// Find the reel's entry (public or private list) and write the refs block onto it.
export function attach(reelFile, refs) {
  for (const sub of ['private', '']) {
    const list = join(REELS, sub, 'reels.json');
    if (!existsSync(list)) continue;
    const all = JSON.parse(readFileSync(list, 'utf8'));
    const e = all.find((r) => r.file === reelFile);
    if (!e) continue;
    e.refs = refs;
    writeFileSync(list, JSON.stringify(all, null, 2) + '\n');
    return join(REELS, sub, reelFile);
  }
  return null;
}
export function reelPath(reelFile) {
  for (const sub of ['private', '']) if (existsSync(join(REELS, sub, reelFile))) return join(REELS, sub, reelFile);
  return null;
}

function summary(refs) {
  const p = (k) => `${Math.round(refs.share[k] * 100)}%`.padStart(4);
  return `${String(refs.ad || '').padEnd(4)} ref ${p('reference')}  brand ${p('brand')}  page ${p('page')}  ours ${p('ours')}  lines ${refs.lines.same}/${refs.lines.of} theirs  bar ${refs.originality.pass ? 'PASS' : 'fail'}`;
}

if (process.argv[1] && resolve(process.argv[1]) === fileURLToPath(import.meta.url)) {
  const args = process.argv.slice(2);
  const measureOnly = args.includes('--measure');
  const files = args.filter((a) => !a.startsWith('--'));
  if (!files.length) { console.error('usage: reel-refs.mjs [--measure] <source.json> ...'); process.exit(2); }
  let bad = 0;
  for (const f of files) {
    try {
      const src = JSON.parse(readFileSync(f, 'utf8'));
      if (measureOnly) {
        const m = measureSources(JSON.parse(readFileSync(src.doc.replace(/^~/, process.env.HOME), 'utf8')), src.clips);
        console.log(JSON.stringify({ ad: src.ad, share: m.share, seconds: m.seconds }));
        continue;
      }
      const reels = [src.reel, ...(src.alsoReels || [])].filter(Boolean);
      const path = reelPath(reels[0]);
      if (!path) throw new Error(`reel not found: ${src.reel}`);
      const refs = buildRefs(src, path);
      for (const r of reels) if (!attach(r, refs)) throw new Error(`no reels.json entry for ${r}`);
      console.log(summary(refs));
    } catch (e) { bad++; console.error(`${f}: ${e.message}`); }
  }
  process.exit(bad ? 1 : 0);
}
