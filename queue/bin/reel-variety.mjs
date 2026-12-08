#!/usr/bin/env node
// How alike a set of reels is, from their storyboards (the Photonz skill's
// "A sizzle reel" step 2 shape) and their exports.
//
//   node queue/bin/reel-variety.mjs <dir> [<dir> ...] [--json out.json]
//
// Each <dir> holds reel.storyboard.json and reel.mp4. For every pair it prints:
//   handovers  the longest run of designed handover kinds the two share in the
//              same order (plain cuts and the end left out: a fast build is
//              mostly plain cuts in every reel), as a share of the shorter list
//   all kinds  the same with plain cuts counted
//   opening    how alike the two reels' first frames look (0 to 1)
//   end card   how alike their end cards look (0 to 1)
//   layouts    the same two frames compared by where their edges are, colour
//              left out: two centred lockups on different colours read alike
// The bar (the sizzle skill task): no pair over 0.5 on handovers, and no two
// openings or end cards that look the same (over 0.9).
// Exits 1 when a pair breaks the bar.
import fs from 'fs';
import path from 'path';
import { execFileSync } from 'child_process';

const args = process.argv.slice(2);
const jsonAt = args.indexOf('--json');
const jsonOut = jsonAt >= 0 ? args.splice(jsonAt, 2)[1] : null;
if (!args.length) { console.error('usage: reel-variety.mjs <dir> [<dir> ...] [--json out.json]'); process.exit(2); }

const KINDS = ['match', 'carry', 'continue', 'zoomThrough', 'revealInside', 'assemble', 'cutOnAction',
  'light', 'wordStays', 'cut'];
// A handover is written as prose with its reason ("cut on the action: the press
// lands and ..."), so its kind is read from what the words describe, first match
// wins, most specific first. An explicit kind ({"kind": "match", ...} or a
// string that starts with one of KINDS) is taken as written.
const DESCRIBED = [
  ['loop', /\bloop\b|into frame 1\b/],
  ['match', /\bmatch(ed)?\b/],
  ['revealInside', /\binside\b|\bopens in\b|\bmasked\b|\bthrough a shape\b/],
  ['assemble', /\bapart\b|\bassembl|\bcomes together\b|\bbuilds itself\b/],
  ['zoomThrough', /\bpush(es|ed)? in(to)?\b|\bzoom(s|ed)? (in|through|into)\b|\bdive|\bfills? the frame\b|\bgrows? to fill\b/],
  ['carry', /\bcarr(y|ies|ied) (forward|over)\b|\bbecomes the (next|field|page)\b|\bpiece\b.*\bcarr/],
  ['continue', /\b(move|push|pull|camera|shot|drift|fall) (continues|carries)\b|\bcontinues across\b|\bcarries (straight )?(on )?into\b|\bno cut\b|^none\b/],
  ['cutOnAction', /\bcut on (the |each )?(action|press|click|tap)\b|\bon (the |each )?press\b|\bthe press\b.*\b(lands|cuts)\b/],
  ['wordStays', /\bwords? (that )?(holds?|stays?|changes?)\b|\bwhile the picture (holds|changes)\b/],
  ['light', /\blight\b|\bgrade\b|\bturning white\b/],
  ['dissolve', /\bdissolve|\bblur.?through|\bcrossfade|\bcross.?dissolve/],
  ['whip', /\bwhip|\bswish|\bslide/],
];
const TRANSITIONS = new Set(['dissolve', 'dipToBlack', 'dipToWhite', 'push', 'wipe', 'blurThrough', 'flip', 'cube',
  'swing', 'doorway', 'revolve', 'pushInDepth', 'whipPan', 'zoomThrough', 'spin', 'flash', 'lightLeak', 'lightSweep',
  'circleReveal', 'slide']);
function kindOf(raw) {
  if (raw && typeof raw === 'object') raw = raw.kind ?? raw.type ?? raw.how ?? JSON.stringify(raw);
  const s = String(raw ?? '').trim();
  if (!s || /^end\b/i.test(s)) return null;
  // A reel laid by make_reel names each handover by set_transition's own kind.
  const first = s.split(/[\s:;,(]/)[0];
  if (TRANSITIONS.has(first)) return first;
  const squashed = s.replace(/[^a-z]/gi, '').toLowerCase();
  for (const k of KINDS) if (squashed.startsWith(k.toLowerCase())) {
    // "cut on the action ..." squashes to "cutonthe...": only a bare cut is a plain cut.
    if (k !== 'cut') return k;
    if (!/^cut(on(the|each)?(action|press|click|tap))/.test(squashed)) break;
    return 'cutOnAction';
  }
  const head = s.toLowerCase().split(/[:;(]/)[0];
  for (const [k, re] of DESCRIBED) if (re.test(head)) return k;
  // "plain cut on the bar: the action carries on" is the skill's own wording
  // for a plain cut; its reason is not a second device.
  if (/^(a )?(plain |jump |hard |straight )?cuts? (on|to|into|onto|at|back)\b/.test(head)) return 'cut';
  for (const [k, re] of DESCRIBED) if (re.test(s.toLowerCase())) return k;
  return 'cut'; // a plain cut, or a kind the words do not name
}

function lcs(a, b) {
  const t = Array.from({ length: a.length + 1 }, () => new Array(b.length + 1).fill(0));
  for (let i = 1; i <= a.length; i++)
    for (let j = 1; j <= b.length; j++)
      t[i][j] = a[i - 1] === b[j - 1] ? t[i - 1][j - 1] + 1 : Math.max(t[i - 1][j], t[i][j - 1]);
  return t[a.length][b.length];
}
const share = (a, b) => (Math.min(a.length, b.length) ? lcs(a, b) / Math.min(a.length, b.length) : 0);

// A frame as 64x36 grey levels, for a layout likeness that ignores fine detail.
function frame(mp4, seconds) {
  const buf = execFileSync('ffmpeg', ['-loglevel', 'error', '-ss', String(seconds), '-i', mp4, '-frames:v', '1',
    '-vf', 'scale=64:36,format=gray', '-f', 'rawvideo', '-'], { maxBuffer: 1 << 20, timeout: 60000 });
  return Array.from(buf);
}
function likeness(a, b) {
  const n = Math.min(a.length, b.length);
  const ma = a.reduce((s, v) => s + v, 0) / n, mb = b.reduce((s, v) => s + v, 0) / n;
  let ab = 0, aa = 0, bb = 0;
  for (let i = 0; i < n; i++) { const x = a[i] - ma, y = b[i] - mb; ab += x * y; aa += x * x; bb += y * y; }
  const corr = aa && bb ? ab / Math.sqrt(aa * bb) : 0;
  const meanGap = Math.abs(ma - mb) / 255;
  return Math.max(0, corr) * (1 - meanGap); // same shape AND same overall tone
}
// Where the edges are: the gradient of the grey frame, so colour and tone drop
// out and what is left is where things sit.
function edges(g) {
  const w = 64, h = 36, out = new Array(w * h).fill(0);
  for (let y = 1; y < h - 1; y++)
    for (let x = 1; x < w - 1; x++) {
      const i = y * w + x;
      out[i] = Math.hypot(g[i + 1] - g[i - 1], g[i + w] - g[i - w]);
    }
  return out;
}
function layoutLikeness(a, b) {
  const ea = edges(a), eb = edges(b), n = ea.length;
  const ma = ea.reduce((s, v) => s + v, 0) / n, mb = eb.reduce((s, v) => s + v, 0) / n;
  let ab = 0, aa = 0, bb = 0;
  for (let i = 0; i < n; i++) { const x = ea[i] - ma, y = eb[i] - mb; ab += x * y; aa += x * x; bb += y * y; }
  return aa && bb ? Math.max(0, ab / Math.sqrt(aa * bb)) : 0;
}
function lengthOf(mp4) {
  return Number(execFileSync('ffprobe', ['-v', 'error', '-show_entries', 'format=duration', '-of', 'csv=p=0', mp4],
    { timeout: 30000 }).toString().trim());
}

const reels = args.map((dir) => {
  const name = path.basename(dir);
  const board = JSON.parse(fs.readFileSync(path.join(dir, 'reel.storyboard.json'), 'utf8'));
  // A storyboard that writes each beat's handover as the way INTO it (the
  // make_reel recipe) says "none (opening)" on the first beat: that is no handover.
  const all = (board.beats ?? []).map((b, i) =>
    (i === 0 && /^(none|n\/a|-)\b/i.test(String(b.handover?.kind ?? b.handover ?? '').trim()) ? null : kindOf(b.handover)))
    .filter(Boolean);
  const mp4 = path.join(dir, 'reel.mp4');
  const len = lengthOf(mp4);
  // The end card's middle: the skill holds it for the last 2.5 to 5 s.
  const endAt = Math.max(0, len - Math.min(2.5, len * 0.1));
  return { name, all, designed: all.filter((k) => k !== 'cut'), open: frame(mp4, 0.5), end: frame(mp4, endAt) };
});

const pairs = [];
for (let i = 0; i < reels.length; i++)
  for (let j = i + 1; j < reels.length; j++) {
    const a = reels[i], b = reels[j];
    pairs.push({ a: a.name, b: b.name, handovers: share(a.designed, b.designed), allKinds: share(a.all, b.all),
      opening: likeness(a.open, b.open), endCard: likeness(a.end, b.end),
      openingLayout: layoutLikeness(a.open, b.open), endCardLayout: layoutLikeness(a.end, b.end) });
  }

const f = (x) => x.toFixed(2);
console.log('Handovers per reel (plain cuts left out):');
for (const r of reels) console.log(`  ${r.name.padEnd(4)} ${r.designed.join(' > ') || '(none)'}`);
console.log('\npair       handovers  all kinds  opening  end card  open layout  end layout');
let broke = false;
for (const p of pairs) {
  const bad = p.handovers > 0.5 || p.opening > 0.9 || p.endCard > 0.9;
  broke ||= bad;
  console.log(`${(p.a + ' ' + p.b).padEnd(10)} ${f(p.handovers).padStart(9)}  ${f(p.allKinds).padStart(9)}  ${f(p.opening).padStart(7)}  ${f(p.endCard).padStart(8)}  ${f(p.openingLayout).padStart(11)}  ${f(p.endCardLayout).padStart(10)}${bad ? '  OVER' : ''}`);
}
const max = (k) => Math.max(...pairs.map((p) => p[k]));
console.log(`\nmost alike: handovers ${f(max('handovers'))}, opening ${f(max('opening'))}, end card ${f(max('endCard'))}, opening layout ${f(max('openingLayout'))}, end card layout ${f(max('endCardLayout'))}`);
console.log(broke ? 'Verdict: a pair is over the bar (handovers 0.5, opening or end card 0.9).' : 'Verdict: every pair within the bar.');
if (jsonOut) fs.writeFileSync(jsonOut, JSON.stringify({ reels: reels.map((r) => ({ name: r.name, handovers: r.all })), pairs }, null, 1));
process.exit(broke ? 1 : 0);
