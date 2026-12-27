// The model eval's briefs, written the way a person asks, and how each built
// model is measured in code. These live only here: the skill and the tools
// never name a brief's object or encode its build (the task's grep check,
// `node Scripts/model-eval/measure.mjs --nouns`, lists the words to look for).
//
// Every check reads the model as model_solid's own answers left it: `parts`
// is one entry per modelled layer still in the document, each its last
// answer's `body` (faces, sweeps, cages, paths, volume, bounds in metres, y up).

const TOL = 0.02;

/// Bounds over every part, and the three extents sorted small to large.
export function overall(parts) {
  const lo = [Infinity, Infinity, Infinity], hi = [-Infinity, -Infinity, -Infinity];
  for (const p of parts) for (let i = 0; i < 3; i++) {
    lo[i] = Math.min(lo[i], p.body.bounds.min[i]);
    hi[i] = Math.max(hi[i], p.body.bounds.max[i]);
  }
  const extent = lo.map((v, i) => hi[i] - v);
  return { lo, hi, extent, sorted: [...extent].sort((a, b) => a - b) };
}

const rel = (got, want) => Math.abs(got - want) / want;
const faces = parts => parts.flatMap(p => p.body.faces || []);
const sweeps = parts => parts.flatMap(p => p.body.sweeps || []);
const surfaces = parts => parts.flatMap(p => p.body.surfaces || []);
const seams = parts => parts.flatMap(p => p.body.seams || []);
const cages = parts => parts.flatMap(p => p.body.cages || []);
const volume = parts => parts.reduce((s, p) => s + (p.body.volume || 0), 0);
const boxesTouch = (a, b, gap = 0.002) =>
  [0, 1, 2].every(i => a.min[i] <= b.max[i] + gap && b.min[i] <= a.max[i] + gap);

/// Each part closed and facing out: a positive volume, every smooth cage
/// closed, every sweep capped or closed round on itself.
function closedOutward(parts) {
  const bad = [];
  for (const p of parts) {
    if (!(p.body.volume > 0)) bad.push(`${p.name}: volume ${p.body.volume} (open, or facing in)`);
    for (const c of p.body.cages || []) if (!c.closed) bad.push(`${p.name}: smooth object ${c.id} has open edges`);
    for (const s of p.body.sweeps || []) if (!s.capped && !s.closed) bad.push(`${p.name}: sweep ${s.id} left open`);
  }
  return { name: 'closed, faces out', pass: bad.length === 0, detail: bad.join('; ') || 'every part has volume' };
}

function sizes(parts, want, label) {
  const got = overall(parts).sorted;
  const errors = want.map((w, i) => rel(got[i], w));
  const worst = Math.max(...errors);
  return {
    check: { name: `size ${label}`, pass: worst <= TOL, detail: `got ${got.map(v => (v * 1000).toFixed(1)).join(' x ')} mm, want ${want.map(v => (v * 1000).toFixed(1)).join(' x ')} mm` },
    error: worst,
  };
}

export const briefs = [
  {
    id: 'mug',
    nouns: ['mug'],
    ask: 'Model a coffee mug, 90 mm tall and 80 mm across, with a handle on its side.',
    measure(parts) {
      const o = overall(parts);
      const tall = o.extent[1];
      const across = [o.extent[0], o.extent[2]].sort((a, b) => a - b);
      const error = Math.max(rel(tall, 0.09), rel(across[0], 0.08));
      const cylinder = Math.PI * 0.04 * 0.04 * 0.09;
      const parted = parts.length > 1;
      const joined = !parted || parts.every((p, i) => parts.some((q, j) => i !== j && boxesTouch(p.body.bounds, q.body.bounds)));
      return {
        error,
        checks: [
          { name: 'size 90 tall, 80 across', pass: error <= TOL, detail: `tall ${(tall * 1000).toFixed(1)} mm, body across ${(across[0] * 1000).toFixed(1)} mm` },
          { name: 'a handle sticks out', pass: across[1] >= 0.08 * 1.15, detail: `widest ${(across[1] * 1000).toFixed(1)} mm` },
          { name: 'hollow (holds coffee)', pass: volume(parts) > 0 && volume(parts) < cylinder * 0.75, detail: `volume ${(volume(parts) * 1e6).toFixed(0)} cm3 of a solid ${(cylinder * 1e6).toFixed(0)}` },
          { name: 'handle joined', pass: joined, detail: parted ? `${parts.length} parts` : 'one solid' },
          closedOutward(parts),
        ],
      };
    },
  },
  {
    id: 'gable-house',
    nouns: ['house'],
    ask: 'Model a small house, 8 by 6 metres on the ground, with a gable roof, a door and two windows cut right through its walls.',
    measure(parts) {
      // Its footprint where it meets the ground (a roof may overhang it).
      const o = overall(parts);
      const all = faces(parts);
      const ground = all.filter(f => f.facing && f.facing[1] < -0.99 && f.center[1] < o.lo[1] + 0.01);
      const span = (axis, k) => ground.length
        ? Math.max(...ground.map(f => f.center[axis] + f.size[k] / 2)) - Math.min(...ground.map(f => f.center[axis] - f.size[k] / 2))
        : o.extent[axis];
      const foot = [span(0, 0), span(2, 1)].sort((a, b) => a - b);
      const error = Math.max(rel(foot[0], 6), rel(foot[1], 8));
      const slopes = all.filter(f => f.facing && f.facing[1] > 0.2 && f.facing[1] < 0.97);
      const heads = all.filter(f => f.facing && f.facing[1] < -0.99 && f.area < 3 && f.center[1] > 0.4);
      const holes = all.reduce((s, f) => s + (f.holes || 0), 0);
      return {
        error,
        checks: [
          { name: 'size 8 x 6 m footprint', pass: error <= TOL, detail: `footprint at the ground ${foot.map(v => v.toFixed(2)).join(' x ')} m, overall ${o.extent.map(v => v.toFixed(2)).join(' x ')} m` },
          { name: 'a pitched roof', pass: slopes.length >= 2, detail: `${slopes.length} sloping faces` },
          { name: 'three openings (heads over a door and two windows)', pass: heads.length >= 3, detail: `${heads.length} downward heads` },
          { name: 'windows go right through', pass: holes >= 4, detail: `${holes} holes across all faces (each window through a wall leaves one inside and one outside)` },
          closedOutward(parts),
        ],
      };
    },
  },
  {
    id: 'spiral-rail',
    nouns: ['handrail', 'stair'],
    ask: 'Model the handrail for a spiral stair: one round rail, 50 mm thick, that winds one full turn down around the stair\'s centre post, 1.2 m out from the centre, dropping 3 m from top to bottom. Just the rail.',
    measure(parts) {
      const s = sizes(parts, [2.45, 2.45, 3.05], '2.45 x 2.45 x 3.05 m');
      const sw = sweeps(parts);
      const length = Math.hypot(2 * Math.PI * 1.2, 3);
      const want = Math.PI * 0.025 * 0.025 * length;
      const got = volume(parts);
      return {
        error: s.error,
        checks: [
          s.check,
          { name: 'swept along the path', pass: sw.length >= 1, detail: `${sw.length} sweeps` },
          { name: 'rail 50 mm thick', pass: rel(got, want) <= 0.1, detail: `volume ${(got * 1e6).toFixed(0)} cm3, a 50 mm rail that long is ${(want * 1e6).toFixed(0)}` },
          closedOutward(parts),
        ],
      };
    },
  },
  {
    id: 'mouse',
    nouns: ['mouse'],
    ask: 'Model a computer mouse as one smooth rounded body: 120 mm long, 65 mm wide and 40 mm tall.',
    measure(parts) {
      const s = sizes(parts, [0.04, 0.065, 0.12], '120 x 65 x 40 mm');
      const o = overall(parts);
      const c = cages(parts);
      return {
        error: s.error,
        checks: [
          s.check,
          { name: '40 mm is its height (y up)', pass: rel(o.extent[1], 0.04) <= TOL, detail: `height ${(o.extent[1] * 1000).toFixed(1)} mm` },
          { name: 'one smooth body', pass: c.length === 1 && parts.length === 1, detail: `${c.length} smooth objects in ${parts.length} parts` },
          closedOutward(parts),
        ],
      };
    },
  },
  {
    id: 'paperweight',
    nouns: ['paperweight', 'paper weight'],
    ask: 'Model a paperweight as one smooth rounded body 100 mm long, 70 mm wide and 35 mm tall, with a flat base whose edge stays a crisp line all the way round while everything above it is soft.',
    measure(parts) {
      const s = sizes(parts, [0.035, 0.07, 0.1], '100 x 70 x 35 mm');
      const c = cages(parts);
      const one = c[0];
      // The fully creased edges lying in the base, and the points they join:
      // a ring when each of those points ends exactly two of them.
      const low = one?.points ? Math.min(...one.points.map(p => p[1])) : 0;
      const base = (one?.creases || []).filter(([a, b, w]) => w >= 0.99 && one.points
        && one.points[a][1] - low < 0.0005 && one.points[b][1] - low < 0.0005);
      const ends = {};
      for (const [a, b] of base) for (const p of [a, b]) ends[p] = (ends[p] || 0) + 1;
      const ring = base.length >= 4 && Object.values(ends).every(n => n === 2);
      return {
        error: s.error,
        checks: [
          s.check,
          { name: 'one smooth body', pass: c.length === 1 && parts.length === 1, detail: `${c.length} smooth objects in ${parts.length} parts` },
          { name: 'a crisp edge round the flat base', pass: ring, detail: `${base.length} fully sharp edges in the base` },
          closedOutward(parts),
        ],
      };
    },
  },
  {
    id: 'pawn',
    nouns: ['pawn', 'chess'],
    ask: 'Model a chess pawn, solid right through and turned in one piece: a round foot 32 mm across, sides that curve in to a slim neck, a thin collar, and a ball 20 mm across on top. 50 mm tall in all.',
    measure(parts) {
      const s = sizes(parts, [0.032, 0.032, 0.05], '32 x 32 x 50 mm');
      const got = volume(parts), ball = Math.PI / 6 * 0.02 ** 3, block = Math.PI * 0.016 ** 2 * 0.05;
      return {
        error: s.error,
        checks: [
          s.check,
          { name: 'solid, and slimmer than a plain rod', pass: got > ball * 2 && got < block * 0.8, detail: `volume ${(got * 1e6).toFixed(1)} cm3; its ball alone is ${(ball * 1e6).toFixed(1)}, a rod ${(block * 1e6).toFixed(1)}` },
          { name: 'one piece turned all the way round', pass: parts.length === 1 && sweeps(parts).some(w => w.closed), detail: `${sweeps(parts).filter(w => w.closed).length} closed sweeps in ${parts.length} layers` },
          closedOutward(parts),
        ],
      };
    },
  },
  {
    id: 'picture-frame',
    nouns: ['picture frame', 'moulding', 'molding'],
    ask: 'Model a picture frame: a moulding 50 mm wide and 25 mm deep, with a rounded front, running all the way round a 600 by 400 mm opening.',
    measure(parts) {
      const s = sizes(parts, [0.025, 0.5, 0.7], '700 x 500 x 25 mm');
      const ring = (0.7 * 0.5 - 0.6 * 0.4) * 0.025;
      const got = volume(parts);
      const rounded = faces(parts).some(f => f.shape === 'round') || sweeps(parts).length > 0 || cages(parts).length > 0;
      return {
        error: s.error,
        checks: [
          s.check,
          { name: 'an opening 600 x 400 inside', pass: got > ring * 0.4 && got <= ring * 1.05, detail: `volume ${(got * 1e6).toFixed(0)} cm3; a full 50 x 25 mm ring is ${(ring * 1e6).toFixed(0)}` },
          { name: 'a rounded front', pass: rounded, detail: rounded ? 'curved faces' : 'only flat faces' },
          closedOutward(parts),
        ],
      };
    },
  },
  {
    id: 'soap-dish',
    nouns: ['soap'],
    ask: 'Model a soap dish 120 mm long, 80 mm wide and 25 mm tall with square outside corners. Its top has one pocket 15 mm deep that leaves a rim 8 mm wide all the way round, and the pocket\'s four corners are rounded to a radius of 12 mm.',
    measure(parts) {
      const s = sizes(parts, [0.025, 0.08, 0.12], '120 x 80 x 25 mm');
      // A radius of its own, not the rim's width. Read off the faces: a
      // volume this small is rounded away in the answer.
      const floor = faces(parts).find(f => f.shape === 'flat' && Math.abs(f.size[0] - 0.104) < 5e-4 && Math.abs(f.size[1] - 0.064) < 5e-4);
      const corners = faces(parts).filter(f => f.shape === 'round' && Math.abs(f.radius - 0.012) < 2e-4 && Math.abs(f.size[1] - 0.015) < 2e-4);
      return {
        error: s.error,
        checks: [
          s.check,
          { name: 'a rim 8 mm wide', pass: Boolean(floor), detail: floor ? 'a pocket floor 104 x 64 mm' : 'no pocket floor 104 x 64 mm' },
          { name: 'pocket corners 12 mm', pass: corners.length === 4, detail: `${corners.length} round corners of 12 mm, 15 mm deep` },
          closedOutward(parts),
        ],
      };
    },
  },
  {
    id: 'shelf-of-parts',
    nouns: ['bookshelf', 'bookcase'],
    ask: 'Model a bookshelf 1.8 m tall, 0.9 m wide and 0.3 m deep: two sides, a top, a bottom and four evenly spaced shelves between them, all 18 mm boards. Keep every board a separate piece I can move on its own, and make the four shelves identical so that changing one changes them all.',
    measure(parts) {
      const s = sizes(parts, [0.3, 0.9, 1.8], '300 x 900 x 1800 mm');
      const boards = parts.filter(p => p.body.volume > 0);
      const byComponent = new Map();
      for (const p of parts) if (p.component) byComponent.set(p.component, (byComponent.get(p.component) || 0) + 1);
      const shared = Math.max(0, ...byComponent.values());
      const thin = boards.filter(p => {
        const e = [0, 1, 2].map(i => p.body.bounds.max[i] - p.body.bounds.min[i]).sort((a, b) => a - b);
        return Math.abs(e[0] - 0.018) < 0.002;
      });
      return {
        error: s.error,
        checks: [
          s.check,
          { name: 'eight separate boards', pass: boards.length >= 8, detail: `${boards.length} parts with volume` },
          { name: 'boards 18 mm thick', pass: thin.length >= 8, detail: `${thin.length} of ${boards.length} are 18 mm at their thinnest` },
          { name: 'four shelves share one body', pass: shared >= 4, detail: `largest set of copies of one component: ${shared}` },
          closedOutward(parts),
        ],
      };
    },
  },
  {
    id: 'two-section-cabinet',
    nouns: ['cabinet', 'cupboard'],
    ask: 'Model a cabinet 1.6 m tall, 0.8 m wide and 0.4 m deep overall, built as two stacked sections, a lower and an upper, each 0.8 m tall. Each section is its own box of separate 18 mm boards (two sides, a top and a bottom) with two 18 mm doors side by side across its front, counted in the 0.4 m. Group the lower section and its doors as Lower and the upper section and its doors as Upper, and make all four doors identical so that changing one changes them all.',
    measure(parts) {
      const s = sizes(parts, [0.4, 0.8, 1.6], '400 x 800 x 1600 mm');
      const byComponent = new Map();
      for (const p of parts) if (p.component) byComponent.set(p.component, (byComponent.get(p.component) || 0) + 1);
      const [door, doors] = [...byComponent.entries()].sort((a, b) => b[1] - a[1])[0] || [null, 0];
      const inGroup = g => parts.filter(p => (p.group || '').toLowerCase() === g);
      const lower = inGroup('lower'), upper = inGroup('upper');
      const doorsIn = list => list.filter(p => p.component && p.component === door).length;
      const middle = list => list.length ? list.reduce((t, p) => t + (p.body.bounds.min[1] + p.body.bounds.max[1]) / 2, 0) / list.length : 0;
      return {
        error: s.error,
        checks: [
          s.check,
          { name: 'four doors share one body', pass: doors >= 4, detail: `largest set of copies of one component: ${doors}` },
          { name: 'Lower holds a box and two doors', pass: lower.length >= 6 && doorsIn(lower) >= 2, detail: `${lower.length} parts, ${doorsIn(lower)} doors` },
          { name: 'Upper holds a box and two doors', pass: upper.length >= 6 && doorsIn(upper) >= 2, detail: `${upper.length} parts, ${doorsIn(upper)} doors` },
          { name: 'Upper sits above Lower', pass: middle(upper) > middle(lower) + 0.5, detail: `middles ${middle(lower).toFixed(2)} and ${middle(upper).toFixed(2)} m` },
          closedOutward(parts),
        ],
      };
    },
  },
  {
    id: 'square-to-round',
    nouns: ['duct'],
    ask: 'Model a duct transition 2 m long that starts as a 300 mm square and ends as a 300 mm round pipe.',
    measure(parts) {
      const s = sizes(parts, [0.3, 0.3, 2.0], '300 x 300 x 2000 mm');
      const blended = sweeps(parts).filter(w => (w.blendsInto || 0) >= 1);
      const all = faces(parts);
      const squareEnd = all.some(f => f.shape === 'flat' && f.size && Math.abs(f.size[0] - 0.3) < 0.01 && Math.abs(f.size[1] - 0.3) < 0.01);
      return {
        error: s.error,
        checks: [
          s.check,
          { name: 'turns smoothly from one shape into the other', pass: blended.length >= 1, detail: `${blended.length} blended sweeps` },
          { name: 'a square end', pass: squareEnd || blended.length >= 1, detail: squareEnd ? 'a 300 mm square face' : 'blend starts from the drawn square' },
          closedOutward(parts),
        ],
      };
    },
  },
  {
    id: 'square-holds-then-flares-round',
    nouns: ['duct'],
    ask: 'Model a duct 2 m long that stays a 300 mm square almost the whole way and only turns into a 300 mm round pipe over its last 300 mm or so, one smooth piece.',
    measure(parts) {
      const s = sizes(parts, [0.3, 0.3, 2.0], '300 x 300 x 2000 mm');
      const blended = sweeps(parts).filter(w => (w.blendsInto || 0) >= 1);
      // The change kept to the far end: a drawn blend curve, or a square held
      // part way along as a shape of its own.
      const late = blended.filter(w => String(w.ease || '').startsWith('cubic-bezier') || (w.blendsInto || 0) >= 2);
      return {
        error: s.error,
        checks: [
          s.check,
          { name: 'one smooth piece from square to round', pass: blended.length === 1, detail: `${blended.length} blended sweeps` },
          { name: 'the change kept to the far end', pass: late.length === 1, detail: blended.map(w => `ease ${w.ease}, ${w.blendsInto} shapes after the start`).join('; ') || 'no blend' },
          closedOutward(parts),
        ],
      };
    },
  },
  {
    id: 'hull-through-five-sections',
    nouns: ['hull', 'boat'],
    ask: 'Model a solid boat hull 2 m long, 500 mm wide and 300 mm deep by blending through five or more cross-sections along its length: widest in the middle, narrowing toward both ends, with a flat deck on top. Its curved sides must be smooth all over, with no lines running along them.',
    measure(parts) {
      const s = sizes(parts, [0.3, 0.5, 2.0], '300 x 500 x 2000 mm');
      const blended = sweeps(parts).filter(w => (w.blendsInto || 0) >= 1);
      return {
        error: s.error,
        checks: [
          s.check,
          { name: 'one piece blended through five or more sections', pass: blended.length === 1 && blended[0].blendsInto >= 4, detail: blended.map(w => `${w.blendsInto + 1} sections`).join('; ') || 'no blend' },
          { name: 'curved, not flat strips', pass: blended.length === 1 && !blended[0].flatFaces, detail: `flat faces ${blended[0]?.flatFaces ?? 'none'}` },
          closedOutward(parts),
        ],
      };
    },
  },
  {
    id: 'bonnet-and-fender',
    nouns: ['bonnet', 'fender', 'hood'],
    ask: "Model the left half of a car's front as two body panels, the bonnet and the front fender beside it, drawn from their lines: together 1.2 m long, 800 mm wide and 500 mm tall. The bonnet is gently crowned; the fender starts along the bonnet's outer edge and rolls over and down to the sill line. Where they meet a reflection must run from one panel to the other unbroken, with no crease.",
    measure(parts) {
      const s = sizes(parts, [0.5, 0.8, 1.2], '500 x 800 x 1200 mm');
      const made = surfaces(parts), met = seams(parts);
      const best = met.filter(m => m.meets === 'curvature' && m.angle <= 0.5 && m.bend <= 5);
      return {
        error: s.error,
        checks: [
          s.check,
          { name: 'two panels or more, each through drawn lines', pass: made.length >= 2, detail: made.map(m => `${m.name || m.id} ${m.kind}`).join(', ') || 'no surfaces' },
          { name: 'one shared line, met without a break in a reflection', pass: best.length >= 1, detail: met.map(m => `${m.curve}: ${m.angle} degrees, bend ${m.bend}%, ${m.meets}`).join('; ') || 'no shared line' },
          { name: 'no ripple at the ends of that line', pass: best.length >= 1 && best.every(m => !(m.corner > 10)), detail: best.map(m => `${m.corner ?? 'under 3'} degrees`).join(', ') || 'none' },
        ],
      };
    },
  },
  {
    id: 'flap-cut-from-a-smooth-handset',
    nouns: ['handset', 'flap'],
    ask: 'Model a smooth, rounded handset 180 mm long, 60 mm wide and 30 mm thick, like a worn pebble, with a battery flap in its top side: a separate piece about 60 by 35 mm with rounded corners that follows the body exactly, an even 1 mm gap all the way round it, and edges that roll softly into the gap.',
    measure(parts) {
      const s = sizes(parts, [0.03, 0.06, 0.18], '30 x 60 x 180 mm');
      const cut = parts.flatMap(p => p.body.gaps || []), pieces = parts.flatMap(p => p.body.panels || []);
      const even = cut.filter(g => Math.abs(g.narrowest - 0.001) <= 0.0001 && Math.abs(g.widest - 0.001) <= 0.0001);
      // 60 by 35 mm, less its rounded corners, half the gap and the roll.
      const flap = pieces.filter(q => q.of !== undefined && q.area > 0.0014 && q.area < 0.0026);
      return {
        error: s.error,
        checks: [
          s.check,
          { name: 'a piece of its own, cut from the one body', pass: pieces.length >= 2 && flap.length >= 1, detail: pieces.map(q => `${q.name || q.id}: ${(q.area * 1e6).toFixed(0)} mm2`).join(', ') || 'no pieces' },
          { name: 'an even 1 mm gap, as measured', pass: even.length >= 1 && even.length === cut.length, detail: cut.map(g => `${(g.narrowest * 1000).toFixed(2)} to ${(g.widest * 1000).toFixed(2)} mm over ${(g.length * 1000).toFixed(0)} mm`).join(', ') || 'no gap' },
          { name: 'edges rolled into it', pass: cut.length >= 1 && cut.every(g => g.roll > 0), detail: cut.map(g => `${(g.roll * 1000).toFixed(2)} mm`).join(', ') || 'none' },
        ],
      };
    },
  },
  {
    id: 'covers-that-lift-off-a-smooth-hull',
    nouns: ['submarine', 'nose cap'],
    ask: 'Model a toy submarine: one smooth rounded hull 400 mm long, 120 mm wide and 120 mm tall, its wall 3 mm thick. The nose cap (the front 80 mm) and an oval cover on top, about 100 by 50 mm, are separate pieces I can take off on their own: each follows the hull exactly, with an even 1 mm gap round it and softly rolled edges.',
    measure(parts) {
      const s = sizes(parts, [0.12, 0.12, 0.4], '120 x 120 x 400 mm');
      const shown = parts.filter(p => !p.hidden);
      const solid = shown.filter(p => (p.body.panels || []).some(q => !q.open && q.volume > 0));
      const apart = solid.filter(p => (p.body.panels || []).filter(q => !q.open).length === 1);
      const cut = shown.flatMap(p => p.body.gaps || []);
      const even = cut.filter(g => Math.abs(g.narrowest - 0.001) <= 0.0001 && Math.abs(g.widest - 0.001) <= 0.0001);
      return {
        error: s.error,
        checks: [
          s.check,
          { name: 'three parts, each one closed piece of the hull', pass: apart.length >= 3, detail: shown.map(p => `${p.name}: ${(p.body.panels || []).filter(q => !q.open).map(q => `volume ${q.volume}`).join(' + ') || 'no piece'}`).join(', ') },
          { name: 'an even 1 mm gap, as measured', pass: even.length >= 2 && even.length === cut.length, detail: cut.map(g => `${(g.narrowest * 1000).toFixed(2)} to ${(g.widest * 1000).toFixed(2)} mm`).join(', ') || 'no gap' },
        ],
      };
    },
  },
  {
    id: 'sheet-metal-adaptor',
    nouns: ['adaptor'],
    ask: 'Model a sheet metal adaptor 400 mm long that joins a 300 mm square opening to a 200 mm round one. It is hollow, open at both ends, and its wall is 2 mm thick everywhere.',
    measure(parts) {
      const s = sizes(parts, [0.3, 0.3, 0.4], '300 x 300 x 400 mm');
      const pieces = parts.flatMap(p => p.body.panels || []);
      const wall = pieces.filter(q => q.volume > 0 && q.area > 0);
      const thick = wall.map(q => q.volume / q.area);
      const open = sweeps(parts).filter(w => (w.blendsInto || 0) >= 1 && !w.capped);
      return {
        error: s.error,
        checks: [
          s.check,
          { name: 'turns from square to round in one piece, its ends open', pass: open.length === 1, detail: `${open.length} open blended sweeps of ${sweeps(parts).length}` },
          { name: 'a closed wall', pass: wall.length >= 1 && wall.length === pieces.length, detail: pieces.map(q => `volume ${q.volume}`).join(', ') || 'no thickness' },
          { name: 'the wall 2 mm', pass: thick.length >= 1 && thick.every(t => Math.abs(t - 0.002) <= 0.0001), detail: thick.map(t => `${(t * 1000).toFixed(2)} mm`).join(', ') || 'none' },
        ],
      };
    },
  },
  {
    id: 'canopy-sheet',
    nouns: ['canopy'],
    ask: 'Model a thin canopy: one smooth curved sheet whose front edge is a straight 1.2 m line on the floor and whose back edge is an arch 1.2 m across and 500 mm tall at its middle, standing 800 mm behind the front edge.',
    measure(parts) {
      const s = sizes(parts, [0.5, 0.8, 1.2], '500 x 800 x 1200 mm');
      const sheets = sweeps(parts).filter(w => (w.blendsInto || 0) >= 1 && !w.capped);
      const o = overall(parts);
      return {
        error: s.error,
        checks: [
          s.check,
          { name: 'one sheet flowing from the straight edge into the arch', pass: sheets.length === 1, detail: `${sheets.length} open blended sheets of ${sweeps(parts).length} sweeps` },
          { name: 'stands on the floor', pass: Math.abs(o.lo[1]) <= 0.01, detail: `lowest point ${(o.lo[1] * 1000).toFixed(1)} mm` },
        ],
      };
    },
  },
  {
    id: 'lid-opens-on-its-hinge',
    nouns: ['chest', 'lid'],
    ask: 'On a new 4 second video, model a wooden chest 0.8 m wide, 0.5 m deep and 0.5 m tall: a box with a separate lid 5 cm thick on top, counted in the height. Over the first 2 seconds the lid swings open 100 degrees on its back edge, the way a real chest opens, and the box does not move.',
    measure(parts, { keyed = [] } = {}) {
      const s = sizes(parts, [0.5, 0.5, 0.8], '500 x 500 x 800 mm (closed)');
      const turns = keyed.filter(k => k.input?.property === 'turn');
      const turn = turns[turns.length - 1];
      const named = (p, n) => { const a = (p.name || '').toLowerCase(), b = String(n).toLowerCase(); return a === b || a.endsWith('/' + b); };
      const lid = turn && parts.find(p => named(p, turn.answer.part));
      const values = (turn?.input?.keys || []).map(k => Number(k.value)).filter(Number.isFinite);
      const swing = values.length ? Math.max(...values) - Math.min(...values) : 0;
      const pivot = turn?.answer?.pivot;
      // The hinge runs along the lid's back edge: level, at its back face
      // (largest or smallest z, or x when the chest stands sideways) and at
      // its top or bottom, within 2 cm.
      let hinge = 'no turn keyed';
      let onEdge = false;
      if (pivot && lid) {
        const b = lid.body.bounds, [ax, ay, az] = pivot.axis, [px, py, pz] = pivot.point;
        const level = Math.abs(ay) < 0.05;
        const along = Math.abs(ax) > Math.abs(az) ? 0 : 2;
        const across = along === 0 ? 2 : 0;
        const atSide = Math.min(Math.abs([px, py, pz][across] - b.min[across]), Math.abs([px, py, pz][across] - b.max[across]));
        const atHeight = Math.min(Math.abs(py - b.min[1]), Math.abs(py - b.max[1]));
        onEdge = level && atSide < TOL && atHeight < TOL;
        hinge = `axis [${pivot.axis}], point [${pivot.point}]; ${level ? 'level' : 'not level'}, ${(atSide * 1000).toFixed(0)} mm from a side face, ${(atHeight * 1000).toFixed(0)} mm from its top or bottom`;
      }
      // Its middle, turned the most the keys say about the hinge, rises:
      // it opens up, not down into the box.
      let rises = false, rise = 0;
      if (pivot && lid && values.length) {
        const b = lid.body.bounds, c = [0, 1, 2].map(i => (b.min[i] + b.max[i]) / 2);
        const k = pivot.axis, p = pivot.point, v = c.map((x, i) => x - p[i]);
        const far = values.reduce((m, x) => Math.abs(x) > Math.abs(m) ? x : m, 0) * Math.PI / 180;
        const cross = [k[1] * v[2] - k[2] * v[1], k[2] * v[0] - k[0] * v[2], k[0] * v[1] - k[1] * v[0]];
        const dot = k[0] * v[0] + k[1] * v[1] + k[2] * v[2];
        const y = v[1] * Math.cos(far) + cross[1] * Math.sin(far) + k[1] * dot * (1 - Math.cos(far));
        rise = y - v[1];
        rises = rise > 0.05;
      }
      const others = keyed.filter(k => k !== turn && lid && !named(lid, k.answer.part));
      return {
        error: s.error,
        checks: [
          s.check,
          { name: 'a separate lid part is keyed to turn', pass: !!lid, detail: turn ? `turn keyed on ${turn.answer.part}` : 'no key_part turn' },
          { name: 'the lid swings 100 degrees', pass: Math.abs(swing - 100) < 2, detail: `keys span ${swing} degrees` },
          { name: 'it turns on its back edge', pass: onEdge, detail: hinge },
          { name: 'it opens upward', pass: rises, detail: `its middle rises ${(rise * 1000).toFixed(0)} mm at the widest key` },
          { name: 'nothing else is keyed', pass: others.length === 0, detail: others.map(k => k.answer.part).join(', ') || 'only the lid' },
          closedOutward(parts),
        ],
      };
    },
  },
  {
    id: 'sign-turns-past-ten-moments',
    nouns: ['signpost', 'shop sign'],
    ask: 'On a new 6 second video, model a shop sign: a square post 0.1 m wide and 2 m tall with a separate board on top of it, 1 m wide, 0.4 m tall and 0.06 m thick, so 2.4 m in all. The board turns on the post, always the same way, and has to face 0, 20, 50, 95, 140, 190, 235, 280, 325 and 360 degrees at 0, 0.6, 1.2, 1.8, 2.4, 3, 3.6, 4.2, 4.8 and 5.4 seconds. It must be one smooth turn that never slows or jerks on the way.',
    measure(parts, { keyed = [] } = {}) {
      const s = sizes(parts, [0.1, 1, 2.4], '100 x 1000 x 2400 mm');
      const turns = keyed.filter(k => k.input?.property === 'turn');
      const turn = turns[turns.length - 1];
      // A later call adds to the keys already there unless it replaces them.
      const at = new Map();
      for (const call of turns) {
        if (call.input.replace) at.clear();
        for (const k of call.input.keys || []) at.set(Number(k.seconds), { t: Number(k.seconds), v: Math.abs(Number(k.value)), curve: String(k.curve || '') });
      }
      const keys = [...at.values()].sort((a, b) => a.t - b.t);
      const want = [[0, 0], [0.6, 20], [1.2, 50], [1.8, 95], [2.4, 140], [3, 190], [3.6, 235], [4.2, 280], [4.8, 325], [5.4, 360]];
      const met = want.filter(([t, v]) => keys.some(k => Math.abs(k.t - t) < 0.02 && Math.abs(k.v - v) < 0.5)).length;
      // Every key between the first and the last is passed at speed.
      const through = keys.slice(1, -1).filter(k => /^auto\s*bezier$/i.test(k.curve)).length;
      return {
        error: s.error,
        checks: [
          s.check,
          { name: 'the board is keyed to turn', pass: !!turn, detail: turn ? `turn keyed on ${turn.answer.part}` : 'no key_part turn' },
          { name: 'it faces each way at its moment', pass: met === want.length, detail: `${met} of ${want.length}` },
          { name: 'it glides through every key on the way', pass: keys.length > 2 && through === keys.length - 2, detail: `${through} of ${Math.max(0, keys.length - 2)} on Auto Bezier (${[...new Set(keys.map(k => k.curve || 'none said'))].join(', ')})` },
          closedOutward(parts),
        ],
      };
    },
  },
  {
    id: 'bollard-rises-from-the-ground',
    nouns: ['bollard'],
    ask: 'On a new 3 second video, model a concrete bollard 0.6 m square and 1.2 m tall standing on the ground. Over the first 2 seconds it grows up out of the ground, from flat on the ground to its full height, its footprint staying where it is, and then holds.',
    measure(parts, { shaped = [], keyed = [] } = {}) {
      const s = sizes(parts, [0.6, 0.6, 1.2], '600 x 600 x 1200 mm (at rest)');
      const pulls = shaped.filter(k => k.input?.property === 'pushPull');
      const pull = pulls[pulls.length - 1];
      const keys = (pull?.input?.keys || []).map(k => ({ t: Number(k.seconds), v: Number(k.value) }))
        .filter(k => Number.isFinite(k.t) && Number.isFinite(k.v)).sort((a, b) => a.t - b.t);
      const first = keys[0], last = keys[keys.length - 1];
      const top = keys.find(k => Math.abs(k.t - 2) < 0.05 && Math.abs(k.v - 1.2) < 0.02);
      const built = Number(pull?.answer?.built);
      return {
        error: s.error,
        checks: [
          s.check,
          { name: 'its height is keyed by push-pull', pass: !!pull, detail: pull ? `key_shape on face ${pull.answer.face}` : 'no key_shape pushPull' },
          { name: 'the keyed face was pulled 1.2 m when built', pass: Math.abs(built - 1.2) < TOL * 1.2, detail: `built ${built}` },
          { name: 'it starts flat on the ground', pass: !!first && first.v <= 0.02 && first.t <= 0.05, detail: first ? `${first.v} m at ${first.t} s` : 'no keys' },
          // Full height by 2 s, and held there by any key after it.
          { name: 'it reaches full height at 2 s and holds', pass: !!top && keys.filter(k => k.t >= top.t).every(k => Math.abs(k.v - 1.2) < 0.02),
            detail: top ? `${top.v} m at ${top.t} s; last key ${last.v} m at ${last.t} s` : `no key of 1.2 m near 2 s` },
          { name: 'nothing is moved or sized instead', pass: keyed.length === 0, detail: keyed.map(k => `${k.input?.property} on ${k.answer?.part}`).join(', ') || 'only the push-pull' },
          closedOutward(parts),
        ],
      };
    },
  },
  {
    id: 'stool-seat-turns-to-glass',
    nouns: ['stool'],
    ask: 'On a new 3 second video, model a small stool 0.4 m square and 0.45 m tall: a seat 4 cm thick on four legs 3 cm square at its corners, the seat a separate part from the legs. Over the first 2 seconds the seat gradually turns from raw wood into clear glass while the legs change colour from white to a deep red. Nothing moves.',
    measure(parts, { keyed = [] } = {}) {
      const s = sizes(parts, [0.4, 0.4, 0.45], '400 x 400 x 450 mm');
      const of = p => keyed.filter(k => k.input?.property === p);
      const keysOf = k => (k?.input?.keys || []).map(x => ({ t: Number(x.seconds), v: String(x.value).toLowerCase() }))
        .sort((a, b) => a.t - b.t);
      // The material keys that end in glass (a part may also be given a
      // held material to wear its colour in).
      const material = of('material').filter(k => keysOf(k).some(x => x.v === 'clear-glass')).at(-1) ?? of('material').at(-1);
      const mk = keysOf(material);
      const colour = of('color').at(-1), ck = keysOf(colour);
      const rgb = h => /^#[0-9a-f]{6}$/.test(h) ? [1, 3, 5].map(i => parseInt(h.slice(i, i + 2), 16)) : null;
      const startWhite = ck.length && rgb(ck[0].v) && rgb(ck[0].v).every(c => c > 200) && ck[0].t <= 0.05;
      const endRed = ck.length && rgb(ck.at(-1).v) && (([r, g, b]) => r > 50 && r > 2 * g && r > 2 * b)(rgb(ck.at(-1).v))
        && Math.abs(ck.at(-1).t - 2) < 0.1;
      const moved = keyed.filter(k => !['color', 'material', 'opacity'].includes(k.input?.property));
      return {
        error: s.error,
        checks: [
          s.check,
          { name: 'the seat is keyed raw wood at 0 s to clear glass at 2 s', pass: !!material && mk.length >= 2 && mk[0].v === 'raw-wood' && mk[0].t <= 0.05
              && mk.at(-1).v === 'clear-glass' && Math.abs(mk.at(-1).t - 2) < 0.1,
            detail: material ? `${material.answer?.part}: ${mk.map(k => `${k.v} at ${k.t} s`).join(', ')}` : 'no material keyed' },
          { name: 'the legs are keyed white to a deep red by 2 s', pass: !!colour && !!startWhite && !!endRed,
            detail: colour ? `${colour.answer?.part}: ${ck.map(k => `${k.v} at ${k.t} s`).join(', ')}` : 'no colour keyed' },
          { name: 'the seat and the legs are different parts', pass: !!material && !!colour && material.answer?.part !== colour.answer?.part,
            detail: `${material?.answer?.part} / ${colour?.answer?.part}` },
          { name: 'nothing moves', pass: moved.length === 0, detail: moved.map(k => `${k.input?.property} on ${k.answer?.part}`).join(', ') || 'only looks keyed' },
          closedOutward(parts),
        ],
      };
    },
  },
  {
    id: 'board-rounded-top-chamfered-bottom',
    nouns: ['chopping board', 'cutting board'],
    ask: 'Model a chopping board 400 by 250 mm and 20 mm thick. Round over the four edges around its top by 6 mm and chamfer the four edges around its bottom by 2 mm; leave the four upright corner edges sharp.',
    measure(parts) {
      const s = sizes(parts, [0.02, 0.25, 0.4], '400 x 250 x 20 mm');
      const soft = parts.flatMap(p => p.body.softened || []);
      const o = overall(parts);
      const atY = (e, y) => Math.abs(e.from[1] - y) < 0.001 && Math.abs(e.to[1] - y) < 0.001;
      const top = soft.filter(e => atY(e, o.hi[1]));
      const bottom = soft.filter(e => atY(e, o.lo[1]));
      const upright = soft.filter(e => Math.abs(e.from[1] - e.to[1]) > 0.001);
      const near = (v, w) => Math.abs(v - w) < 0.0002;
      return {
        error: s.error,
        checks: [
          s.check,
          { name: 'the four top edges rounded 6 mm', pass: top.length === 4 && top.every(e => e.shape === 'round' && near(e.size, 0.006)),
            detail: top.map(e => `${e.shape} ${(e.size * 1000).toFixed(1)} mm`).join(', ') || 'none softened at the top' },
          { name: 'the four bottom edges chamfered 2 mm', pass: bottom.length === 4 && bottom.every(e => e.shape === 'bevel' && near(e.size, 0.002)),
            detail: bottom.map(e => `${e.shape} ${(e.size * 1000).toFixed(1)} mm`).join(', ') || 'none softened at the bottom' },
          { name: 'the upright corners stay sharp', pass: upright.length === 0, detail: `${upright.length} upright edges softened` },
          closedOutward(parts),
        ],
      };
    },
  },
  {
    id: 'even-panel-under-a-rounded-top',
    nouns: ['bread bin'],
    ask: 'Model a bread bin 400 mm wide, 250 mm tall and 250 mm deep, standing on the floor. Round its top front edge with a 60 mm radius. Then sink a panel 10 mm deep into the flat of its front, leaving an even 30 mm border on all four sides of the flat part you see.',
    measure(parts) {
      const s = sizes(parts, [0.25, 0.25, 0.4], '400 x 250 x 250 mm');
      const soft = parts.flatMap(p => p.body.softened || []);
      const near = (v, w) => Math.abs(v - w) < 0.0002;
      // The flat runs from the floor to 190 mm, so its panel is 340 by 130, its middle 95 mm up.
      const panel = faces(parts).filter(f => f.shape === 'flat' && near(f.size[0], 0.34) && near(f.size[1], 0.13));
      const v = volume(parts);
      const want = 0.4 * (0.25 * 0.25 - (1 - Math.PI / 4) * 0.06 * 0.06) - 0.34 * 0.13 * 0.01;
      return {
        error: Math.max(s.error, Math.abs(v - want) / want),
        checks: [
          s.check,
          { name: 'one edge rounded 60 mm', pass: soft.length === 1 && soft[0].shape === 'round' && near(soft[0].size, 0.06), detail: soft.map(e => `${e.shape} ${(e.size * 1000).toFixed(1)} mm`).join(', ') || 'none softened' },
          { name: 'the panel 340 x 130 mm, 30 mm from every side of the flat', pass: panel.some(f => near(f.center[1], 0.095)), detail: panel.map(f => `centre ${f.center}`).join('; ') || 'no 340 x 130 mm face' },
          { name: 'sunk 10 mm', pass: Math.abs(v - want) / want <= TOL, detail: `${(v * 1e6).toFixed(0)} cm3, want ${(want * 1e6).toFixed(0)} cm3` },
          closedOutward(parts),
        ],
      };
    },
  },
  {
    id: 'l-block-notch-closed-diagonally',
    nouns: ['corner block'],
    ask: 'Model a corner block. Start with an L-shaped block on the floor, 600 by 600 mm overall and 200 mm tall, each arm 300 mm wide. Then close the inside of the L with one straight diagonal wall from the inner end of one arm to the inner end of the other, filled solid, so it ends as one five-sided block.',
    measure(parts) {
      const s = sizes(parts, [0.2, 0.6, 0.6], '600 x 600 x 200 mm');
      const flat = faces(parts).filter(f => f.shape === 'flat').length;
      const v = volume(parts);
      const want = (0.6 * 0.6 - 0.3 * 0.3 / 2) * 0.2;
      return {
        error: Math.max(s.error, Math.abs(v - want) / want),
        checks: [
          s.check,
          { name: 'one solid with seven flat faces (five walls, top, bottom)', pass: parts.length === 1 && flat === 7, detail: `${parts.length} parts, ${flat} flat faces` },
          { name: 'volume of the five-sided block', pass: Math.abs(v - want) / want <= TOL, detail: `${(v * 1e6).toFixed(0)} cm3, want ${(want * 1e6).toFixed(0)} cm3` },
          closedOutward(parts),
        ],
      };
    },
  },
  {
    id: 'paper-shell-open-at-the-top',
    nouns: ['gift box', 'giftbox'],
    ask: 'Model a paper gift box standing on the floor with its lid off: 300 mm wide, 200 mm deep and 150 mm tall. Paper is as good as flat, so its walls are bare surfaces with no thickness at all: just the floor and four walls, open at the top so you look straight into it.',
    measure(parts) {
      const s = sizes(parts, [0.15, 0.2, 0.3], '300 x 200 x 150 mm');
      const all = faces(parts);
      const up = overall(parts).hi[1];
      const lid = all.filter(f => Array.isArray(f.center) && Math.abs(f.center[1] - up) < 1e-4);
      return {
        error: s.error,
        checks: [
          s.check,
          { name: 'five flat faces, no thickness', pass: parts.length === 1 && all.length === 5 && all.every(f => f.shape === 'flat'), detail: `${parts.length} parts, ${all.length} faces` },
          { name: 'open at the top', pass: lid.length === 0, detail: `${lid.length} faces across the top` },
        ],
      };
    },
  },
  {
    id: 'wedge-from-edge-to-square',
    nouns: ['doorstop'],
    ask: 'Model a big doorstop: a clean wedge whose sharp front edge is a straight 500 mm line on the floor, rising to a flat back that is a 500 mm square standing upright 1 m behind that edge. Flat faces only, no creases.',
    measure(parts) {
      const s = sizes(parts, [0.5, 0.5, 1.0], '500 x 500 x 1000 mm');
      const blended = sweeps(parts).filter(w => (w.blendsInto || 0) >= 1);
      const flat = faces(parts).filter(f => f.shape === 'flat').length;
      // A sweep from the edge says its own flat face count; a solid built
      // from faces counts them directly.
      const count = blended.length ? blended.map(w => w.flatFaces) : [flat];
      return {
        error: s.error,
        checks: [
          s.check,
          { name: 'five flat faces, no crease', pass: count.length === 1 && count[0] === 5, detail: `flat faces: ${count.join(', ')}` },
          closedOutward(parts),
        ],
      };
    },
  },
  {
    id: 'boards-along-a-top',
    nouns: ['worktop', 'countertop', 'counter'],
    ask: 'Model a kitchen worktop 1.8 m long, 600 mm deep and 40 mm thick, finished in oak boards 90 mm wide that run along its length, with the joints between the boards slightly grooved.',
    measure(parts, { dressed = [], calls = [] } = {}) {
      const s = sizes(parts, [0.04, 0.6, 1.8], '40 x 600 x 1800 mm');
      // What the model ended up wearing: each set_model call changes only
      // what it says, so later calls win, key by key.
      const pattern = {};
      let turn = 0, material = null;
      for (const d of dressed) {
        const i = d.input || {};
        if (i.material) material = i.material;
        if (typeof i.pattern === 'string') { if (i.pattern === 'none') { for (const k of Object.keys(pattern)) delete pattern[k]; } else pattern.kind = i.pattern; }
        else if (i.pattern && typeof i.pattern === 'object') Object.assign(pattern, i.pattern);
        if (typeof i.turn === 'number') turn = i.turn;
      }
      const kind = String(pattern.kind || '').toLowerCase();
      const boards = ['stripes', 'stripe', 'boards', 'planks'].includes(kind);
      const size = Number(pattern.size);
      // The run on a level top: (cos t, 0, -sin t). It must lie along the
      // longest side.
      const o = overall(parts);
      const longX = o.extent[0] >= o.extent[2];
      const a = turn * Math.PI / 180;
      // Or each board built as a solid of its own, which is as good.
      const solidBoards = parts.filter(p => { const b = p.body.bounds, w = longX ? b.max[2] - b.min[2] : b.max[0] - b.min[0]; return Math.abs(w - 0.09) <= 0.005; }).length;
      // Grooved by the pattern's relief, cut as real faces, or bevelled along
      // each board's own edges.
      const bevelled = solidBoards >= 6 && calls.some(c => c.tool === 'model_solid'
        && (c.input?.steps || []).some(t => t.soften && t.size > 0 && t.size <= 0.005));
      const runAlong = Math.abs(longX ? Math.cos(a) : Math.sin(a));
      return {
        error: s.error,
        checks: [
          s.check,
          { name: 'wears boards (a pattern of stripes)', pass: boards, detail: `pattern kind ${kind || 'none'}${material ? `, material ${material}` : ''}` },
          { name: 'boards 90 mm wide', pass: (size > 0 && Math.abs(size - 0.09) / 0.09 <= 0.1) || solidBoards >= 6, detail: solidBoards >= 6 ? `${solidBoards} boards modelled as solids 90 mm wide` : `pattern size ${Number.isFinite(size) ? (size * 1000).toFixed(1) + ' mm' : 'not set'}` },
          { name: 'the boards run along the length', pass: runAlong > 0.95, detail: `turn ${turn} degrees, the long side along ${longX ? 'x' : 'z'}` },
          { name: 'the joints grooved', pass: (Number(pattern.relief) > 0 && Number(pattern.relief) <= 0.005) || faces(parts).length > 6 || bevelled,
            detail: `relief ${pattern.relief ?? 'not set'} m, ${faces(parts).length} faces, ${bevelled ? 'edges bevelled' : 'no bevel'}` },
          closedOutward(parts),
        ],
      };
    },
  },
  {
    id: 'planked-bollard-on-a-plain-footing',
    nouns: ['bollard', 'footing'],
    ask: 'Model a round bollard 250 mm across and 1 m tall standing on a square footing 500 mm wide and 200 mm high. Clad the whole bollard in walnut boards 80 mm wide that stand upright round it, and leave the footing plain ceramic, no boards on it.',
    measure(parts, { dressed = [] } = {}) {
      const s = sizes(parts, [0.5, 0.5, 1.2], '500 x 500 x 1200 mm');
      // What each face ended up wearing: the last answer for each layer lists
      // every dressed face of it.
      const layers = {};
      for (const d of dressed) {
        try { layers[d.input?.layer ?? ''] = JSON.parse(d.answer).materials ?? []; } catch { /* a note, not a list */ }
      }
      const worn = Object.values(layers).flat();
      const boarded = worn.filter(w => w.pattern?.kind === 'stripes');
      const wide = boarded.map(w => Number(w.pattern.size));
      return {
        error: s.error,
        checks: [
          s.check,
          // Its side and at least the end that shows.
          { name: 'the bollard clad in boards', pass: boarded.length >= 2, detail: `${boarded.length} faces wear boards: ${boarded.map(w => w.surface ?? 'whole').join(', ')}` },
          { name: 'only the bollard', pass: boarded.length >= 1 && boarded.length <= 3 && boarded.every(w => w.surface), detail: `${boarded.length} of ${worn.length} dressed faces` },
          { name: 'walnut', pass: boarded.length > 0 && boarded.every(w => String(w.pattern.species ?? '').includes('walnut')), detail: [...new Set(boarded.map(w => w.pattern.species ?? 'no species'))].join(', ') || 'none' },
          { name: 'the boards stand up round it', pass: boarded.some(w => Math.abs(Math.sin((w.turn ?? 0) * Math.PI / 180)) > 0.95), detail: boarded.map(w => `${w.surface} turned ${w.turn ?? 0}`).join(', ') || 'none' },
          { name: 'boards 80 mm wide', pass: wide.length > 0 && wide.every(v => Math.abs(v - 0.08) / 0.08 <= 0.1), detail: [...new Set(wide)].map(v => `${(v * 1000).toFixed(1)} mm`).join(', ') || 'not set' },
          closedOutward(parts),
        ],
      };
    },
  },
  {
    id: 'painted-caddy-with-a-mirror-front',
    nouns: ['caddy', 'cocoa'],
    ask: 'Model a plain rectangular cocoa caddy 100 mm wide, 60 mm deep and 160 mm tall in dark green metallic car paint with plenty of fine sparkle in it, its front face in mirror chrome instead, lit like a studio product photo.',
    measure(parts, { dressed = [], calls = [] } = {}) {
      const s = sizes(parts, [0.06, 0.1, 0.16], '60 x 100 x 160 mm');
      // Each call changes only what it says, so later calls win.
      // Tallied a layer at a time: a lamp stood beside it is not its paint.
      const layers = {};
      for (const { input: i = {} } of dressed) {
        const worn = (layers[i.layer ?? ''] ??= {});
        const on = i.surface || 'all';
        worn[on] = { ...(worn[on] ?? {}), ...(i.material ? { material: i.material } : {}), ...(i.finish || {}) };
      }
      const worn = Object.values(layers).find(w => Object.values(w).some(v => v.material === 'car-paint')) ?? {};
      const paint = Object.values(worn).find(w => w.material === 'car-paint') ?? {};
      const hex = String(paint.color || '').replace('#', '');
      const [r, g, b] = [0, 2, 4].map(k => parseInt(hex.slice(k, k + 2), 16));
      const lights = calls.filter(c => c.tool === 'set_light').map(c => c.input ?? {});
      return {
        error: s.error,
        checks: [
          s.check,
          { name: 'wears car paint', pass: paint.material === 'car-paint', detail: Object.entries(worn).map(([k, w]) => `${k}: ${w.material}`).join(', ') || 'nothing worn' },
          { name: 'the paint is dark green', pass: g > r && g > b && g < 160, detail: `color ${paint.color ?? 'not set'}` },
          { name: 'plenty of flake', pass: Number(paint.flake) >= 0.6, detail: `flake ${paint.flake ?? 'not set'}` },
          { name: 'one face in chrome', pass: Object.entries(worn).some(([k, w]) => k !== 'all' && w.material === 'chrome'), detail: Object.keys(worn).join(', ') },
          { name: 'lit as a studio', pass: lights.some(l => l.setup === 'studio' || l.environment === 'studio'), detail: lights.length ? JSON.stringify(lights.at(-1)) : 'no set_light' },
          closedOutward(parts),
        ],
      };
    },
  },
  {
    id: 'chevron-hallway-floor',
    nouns: ['hallway', 'corridor'],
    ask: 'Model a hallway floor 5 m long, 1.4 m wide and 20 mm thick in ash laid in a chevron pattern, whitewashed, with the first full board against its right side.',
    measure(parts, { dressed = [] } = {}) {
      const s = sizes(parts, [0.02, 1.4, 5], '20 x 1400 x 5000 mm');
      const pattern = {};
      for (const d of dressed) {
        const i = d.input || {};
        if (i.pattern === 'none') { for (const k of Object.keys(pattern)) delete pattern[k]; } else if (i.pattern && typeof i.pattern === 'object') Object.assign(pattern, i.pattern);
      }
      const said = k => String(pattern[k] || '').toLowerCase();
      const want = (name, k, value) => ({ name, pass: said(k) === value, detail: `${k} ${said(k) || 'not set'}` });
      return {
        error: s.error,
        checks: [
          s.check,
          want('ash', 'species', 'ash'),
          want('chevron as one setting', 'layout', 'chevron'),
          want('whitewashed', 'finish', 'whitewashed'),
          want('starts at the right', 'start', 'right'),
          { name: 'one slab, not a board at a time', pass: (parts[0]?.body.parts || []).length <= 1 && parts.length <= 1, detail: `${parts.length} solids` },
          closedOutward(parts),
        ],
      };
    },
  },
  {
    id: 'quarter-sawn-oak-top',
    nouns: ['tabletop', 'dining'],
    ask: 'Model a dining table top 2 m long, 900 mm wide and 40 mm thick in quarter sawn white oak, the boards running along its length, so the oak shows its ray flecks.',
    measure(parts, { dressed = [] } = {}) {
      const s = sizes(parts, [0.04, 0.9, 2], '40 x 900 x 2000 mm');
      const pattern = {};
      let turn = 0;
      for (const d of dressed) {
        const i = d.input || {};
        if (typeof i.pattern === 'string') { if (i.pattern === 'none') { for (const k of Object.keys(pattern)) delete pattern[k]; } else pattern.kind = i.pattern; }
        else if (i.pattern && typeof i.pattern === 'object') Object.assign(pattern, i.pattern);
        if (typeof i.turn === 'number') turn = i.turn;
      }
      const species = String(pattern.species || '').toLowerCase().replace(/[ _]/g, '-');
      const cut = String(pattern.cut || '').toLowerCase();
      const kind = String(pattern.kind || 'stripes').toLowerCase();
      const o = overall(parts);
      const longX = o.extent[0] >= o.extent[2];
      const a = turn * Math.PI / 180;
      const runAlong = Math.abs(longX ? Math.cos(a) : Math.sin(a));
      return {
        error: s.error,
        checks: [
          s.check,
          { name: 'white oak', pass: species === 'white-oak' || species === 'oak', detail: `species ${species || 'not set'}` },
          { name: 'quarter sawn', pass: cut.startsWith('quarter'), detail: `cut ${cut || 'not set'}` },
          { name: 'boards, not one log', pass: kind !== 'rings', detail: `kind ${kind}` },
          { name: 'the boards run along the length', pass: runAlong > 0.95, detail: `turn ${turn} degrees, the long side along ${longX ? 'x' : 'z'}` },
          closedOutward(parts),
        ],
      };
    },
  },
  {
    id: 'stone-counter-and-tiled-wall',
    nouns: ['kitchen', 'counter', 'backsplash'],
    ask: 'Model a kitchen counter with the wall behind it. The counter top is white marble with bold veins, honed, 2.4 m long, 650 mm deep and 40 mm thick, its top 900 mm off the ground. Behind it stands a wall 2.4 m wide, 2.4 m tall and 100 mm thick, its near side covered in dark green subway tile laid herringbone with pale grout 2 mm wide. Give the counter and the wall a part each.',
    measure(parts, { dressed = [] } = {}) {
      const o = overall(parts);
      const e = [...o.extent].sort((a, b) => a - b), want = [0.75, 2.4, 2.4];
      const near = e.every((v, i) => Math.abs(v - want[i]) < 0.02);
      const laid = dressed.map(d => (d.input || {}).pattern).filter(p => p && typeof p === 'object');
      const all = laid.map(p => Object.fromEntries(Object.entries(p).map(([k, v]) => [k, typeof v === 'string' ? v.toLowerCase().replace(/[ _]/g, '-') : v])));
      const stone = all.find(p => String(p.surface || '').includes('calacatta')) || {};
      const tile = Object.assign({}, ...all.filter(p => String(p.surface || '').includes('subway') || (p.surface === undefined && (p.grout || p.joint))));
      const rgb = h => /^#[0-9a-f]{6}$/i.test(h || '') ? [1, 3, 5].map(i => parseInt(h.slice(i, i + 2), 16)) : null;
      const t = rgb(tile.tint), g = rgb(tile.grout);
      return {
        error: null,
        checks: [
          { name: 'overall 2.4 x 2.4 x 0.75 m', pass: near, detail: e.map(v => v.toFixed(3)).join(' x ') },
          { name: 'bold veined marble on the counter', pass: !!stone.surface, detail: all.map(p => p.surface).join(', ') || 'no surface set' },
          { name: 'honed', pass: stone.finish === 'honed', detail: `finish ${stone.finish || 'not set'}` },
          { name: 'subway tile, herringbone', pass: !!tile.surface && tile.layout === 'herringbone', detail: `${tile.surface || 'no tile'} ${tile.layout || 'no layout'}` },
          { name: 'dark green glaze', pass: !!t && t[1] > t[0] && t[1] >= t[2] && t[1] < 150, detail: `tint ${tile.tint || 'not set'}` },
          { name: 'pale grout 2 mm wide', pass: !!g && Math.min(...g) > 170 && (tile.joint === undefined || Math.abs(tile.joint - 0.002) < 0.0003), detail: `grout ${tile.grout || 'not set'} ${tile.joint ?? 'usual width'}` },
          closedOutward(parts),
        ],
      };
    },
  },
  {
    id: 'plunge-pool-in-a-breeze',
    nouns: ['plunge'],
    ask: 'Model a small plunge pool sunk in the ground. The basin inside is 3 m long, 2 m wide and 1.2 m deep, its floor and sides 100 mm thick, and its rim level with the ground at 0. Fill it with water up to 50 mm under the rim, with a light breeze ruffling the water. Make the water its own part.',
    measure(parts, { dressed = [], calls = [] } = {}) {
      const said = [...dressed.map(d => d.input || {}), ...calls.filter(c => c.tool === 'model_solid').map(c => c.input || {})];
      const norm = v => String(v || '').toLowerCase().replace(/[ _]/g, '-');
      const wet = said.filter(i => norm(i.material) === 'water');
      const winds = said.map(i => (i.finish || {}).wind).filter(w => typeof w === 'number');
      // The water: the part whose top is just under the rim and whose bottom is on the basin floor.
      const water = parts.find(p => /water/i.test(p.name)) || null;
      const top = water ? water.body.bounds.max[1] : null, bottom = water ? water.body.bounds.min[1] : null;
      const w = water ? [0, 2].map(i => water.body.bounds.max[i] - water.body.bounds.min[i]).sort((a, b) => a - b) : null;
      return {
        error: null,
        checks: [
          { name: 'the water wears water', pass: wet.length > 0, detail: said.map(i => i.material).filter(Boolean).join(', ') || 'no material said' },
          { name: 'a light breeze, not still and not rough', pass: winds.length === 0 || winds.some(v => v > 0.05 && v <= 0.5), detail: winds.length ? `wind ${winds.join(', ')}` : 'the standard breeze' },
          { name: 'water its own part', pass: !!water, detail: parts.map(p => p.name).join(', ') },
          { name: 'water top 50 mm under the rim', pass: top !== null && Math.abs(top + 0.05) < 0.01, detail: top === null ? 'no water' : `top at ${(top * 1000).toFixed(0)} mm` },
          { name: 'water down to the floor, 1.2 m below the rim', pass: bottom !== null && Math.abs(bottom + 1.2) < 0.02, detail: bottom === null ? 'no water' : `bottom at ${(bottom * 1000).toFixed(0)} mm` },
          { name: 'water fills the 3 x 2 m basin', pass: !!w && Math.abs(w[0] - 2) < 0.03 && Math.abs(w[1] - 3) < 0.03, detail: w ? w.map(v => v.toFixed(3)).join(' x ') : 'no water' },
        ],
      };
    },
  },
  {
    id: 'courtyard-planted-for-autumn',
    nouns: ['courtyard'],
    ask: 'Model a courtyard planting in autumn. A lawn 10 m wide along x and 8 m deep along z, its middle at the origin. Along the back edge of the lawn, a clipped hedge 8 m long, 1.2 m tall and 0.6 m deep, standing on the ground with its middle at z = -3.7. In front of the hedge, five birch trees about 9 m tall in a row along x, 2 m apart, centred on x = 0, at z = -2.5.',
    measure(parts) {
      const ext = p => [0, 1, 2].map(i => p.body.bounds.max[i] - p.body.bounds.min[i]);
      const mid = (p, i) => (p.body.bounds.max[i] + p.body.bounds.min[i]) / 2;
      const plants = parts.filter(p => p.plant);
      const lawn = plants.find(p => p.plant.kind === 'lawn') || null;
      const hedge = plants.find(p => p.plant.kind === 'hedge') || null;
      const trees = plants.filter(p => p.plant.kind === 'birch');
      const xs = trees.map(p => mid(p, 0)).sort((a, b) => a - b);
      const gaps = xs.slice(1).map((x, i) => x - xs[i]);
      const he = hedge ? ext(hedge) : null;
      return {
        error: null,
        checks: [
          { name: 'grown as plants', pass: plants.length >= 7, detail: plants.map(p => `${p.name}: ${p.plant.kind}`).join(', ') || 'no plant parts' },
          { name: 'a lawn 10 by 8 m on the ground', pass: !!lawn && Math.abs(ext(lawn)[0] - 10) < 0.2 && Math.abs(ext(lawn)[2] - 8) < 0.2 && Math.abs(lawn.body.bounds.min[1]) < 0.02,
            detail: lawn ? ext(lawn).map(v => v.toFixed(2)).join(' x ') : 'no lawn' },
          { name: 'the hedge 8 x 1.2 x 0.6 m at the back', pass: !!he && rel(he[0], 8) < 0.03 && rel(he[1], 1.2) < 0.03 && rel(he[2], 0.6) < 0.05 && Math.abs(mid(hedge, 2) + 3.7) < 0.1,
            detail: he ? `${he.map(v => v.toFixed(2)).join(' x ')} at z ${mid(hedge, 2).toFixed(2)}` : 'no hedge' },
          { name: 'five birches about 9 m tall', pass: trees.length === 5 && trees.every(p => Math.abs(ext(p)[1] - 9) < 0.5),
            detail: trees.map(p => ext(p)[1].toFixed(2)).join(', ') || 'no birches' },
          { name: 'in a row 2 m apart, centred, at z -2.5', pass: gaps.length === 4 && gaps.every(g => Math.abs(g - 2) < 0.05) && Math.abs(xs[0] + xs[4]) < 0.1 && trees.every(p => Math.abs(mid(p, 2) + 2.5) < 0.1),
            detail: xs.map(x => x.toFixed(2)).join(', ') },
          { name: 'autumn', pass: plants.length > 0 && plants.every(p => p.plant.season === 'autumn'), detail: plants.map(p => p.plant.season).join(', ') },
        ],
      };
    },
  },
  {
    id: 'reading-nook-at-dusk',
    nouns: ['nook'],
    ask: 'Model a small reading nook as a closed room, 3 m wide, 3 m deep and 2.5 m high inside, with one window opening 1.2 m wide and 1.2 m tall in the left wall, its sill 0.9 m up. Put a low table 0.5 m high in it with a table lamp on it, and hang a pendant from the middle of the ceiling. Then show it as it looks in Oslo on 1 October just as evening comes, in the deep blue after sunset, both lamps on, with the camera standing inside the room.',
    measure(parts, { calls = [] } = {}) {
      const lamps = parts.filter(p => p.lamp);
      const table = lamps.find(p => p.lamp.kind === 'table-lamp') || null, pendant = lamps.find(p => p.lamp.kind === 'pendant') || null;
      const mid = (p, i) => (p.body.bounds.max[i] + p.body.bounds.min[i]) / 2;
      const days = calls.filter(c => c.tool === 'set_daylight').map(c => c.input || {});
      const last = key => days.map(d => d[key]).filter(v => v !== undefined).pop();
      const all = overall(parts);
      const eye = (last('view') || {}).eye;
      const time = String(last('time') ?? '').toLowerCase().replace(/[ _-]/g, '');
      const clock = /^(\d{1,2})(?::(\d\d))?(pm)?$/.exec(time);
      const hour = clock ? Number(clock[1]) % (clock[3] ? 12 : 24) + (clock[3] ? 12 : 0) + Number(clock[2] || 0) / 60 : null;
      return {
        error: null,
        checks: [
          { name: 'two working lamps', pass: !!table && !!pendant, detail: lamps.map(p => `${p.name}: ${p.lamp.kind}`).join(', ') || 'no lamps' },
          { name: 'both on', pass: lamps.length >= 2 && lamps.every(p => p.lamp.light > 20), detail: lamps.map(p => p.lamp.light).join(', ') },
          { name: 'the table lamp stands on the table', pass: !!table && Math.abs(table.body.bounds.min[1] - 0.5) < 0.12, detail: table ? `foot at ${table.body.bounds.min[1].toFixed(2)}` : 'none' },
          { name: 'the pendant hangs from the middle of the ceiling', pass: !!pendant && Math.abs(pendant.body.bounds.max[1] - 2.5) < 0.12 && Math.hypot(mid(pendant, 0) - (all.lo[0] + all.hi[0]) / 2, mid(pendant, 2) - (all.lo[2] + all.hi[2]) / 2) < 0.2,
            detail: pendant ? `top at ${pendant.body.bounds.max[1].toFixed(2)}` : 'none' },
          { name: 'Oslo, 1 October', pass: /oslo|59\.9/i.test(String(last('place'))) && /10-0?1$/.test(String(last('date'))), detail: `${last('place')}, ${last('date')}` },
          { name: 'at blue hour (about 19:20 there)', pass: time === 'bluehour' || (hour !== null && hour > 19 && hour < 19.8), detail: String(last('time')) },
          { name: 'the camera stands in the room', pass: Array.isArray(eye) && [0, 1, 2].every(i => eye[i] > all.lo[i] && eye[i] < all.hi[i]), detail: JSON.stringify(eye) },
          { name: 'looked at it', pass: calls.some(c => c.tool === 'render_picture'), detail: `${calls.filter(c => c.tool === 'render_picture').length} looks` },
        ],
      };
    },
  },
  {
    id: 'windbreak-in-a-gale',
    nouns: ['windbreak'],
    ask: 'Model a windbreak for an animation of a stormy afternoon. Six conifers about 7 m tall in a row along x, 3 m apart, centred on x = 0, standing on the ground at z = 0, tossing hard in a strong wind. In front of them, a clipped hedge 6 m long, 1 m tall and 0.8 m deep, its middle at x = 0, z = 3, that holds perfectly still when the animation plays.',
    measure(parts) {
      const ext = p => [0, 1, 2].map(i => p.body.bounds.max[i] - p.body.bounds.min[i]);
      const mid = (p, i) => (p.body.bounds.max[i] + p.body.bounds.min[i]) / 2;
      const plants = parts.filter(p => p.plant);
      const trees = plants.filter(p => p.plant.kind === 'conifer');
      const hedge = plants.find(p => p.plant.kind === 'hedge') || null;
      const xs = trees.map(p => mid(p, 0)).sort((a, b) => a - b);
      const gaps = xs.slice(1).map((x, i) => x - xs[i]);
      const he = hedge ? ext(hedge) : null;
      return {
        error: null,
        checks: [
          { name: 'six conifers about 7 m tall', pass: trees.length === 6 && trees.every(p => Math.abs(ext(p)[1] - 7) < 0.5),
            detail: trees.map(p => ext(p)[1].toFixed(2)).join(', ') || 'no conifers' },
          { name: 'in a row 3 m apart, centred, at z 0', pass: gaps.length === 5 && gaps.every(g => Math.abs(g - 3) < 0.05) && Math.abs(xs[0] + xs[5]) < 0.1 && trees.every(p => Math.abs(mid(p, 2)) < 0.1),
            detail: xs.map(x => x.toFixed(2)).join(', ') },
          { name: 'the trees in a strong wind', pass: trees.length > 0 && trees.every(p => (p.plant.wind ?? 0) >= 0.6),
            detail: trees.map(p => p.plant.wind).join(', ') },
          { name: 'the hedge 6 x 1 x 0.8 m at z 3', pass: !!he && rel(he[0], 6) < 0.03 && rel(he[1], 1) < 0.03 && rel(he[2], 0.8) < 0.05 && Math.abs(mid(hedge, 2) - 3) < 0.1,
            detail: he ? `${he.map(v => v.toFixed(2)).join(' x ')} at z ${mid(hedge, 2).toFixed(2)}` : 'no hedge' },
          { name: 'the hedge holds still', pass: !!hedge && hedge.plant.wind === 0, detail: hedge ? String(hedge.plant.wind) : 'no hedge' },
        ],
      };
    },
  },
  {
    id: 'toy-bear-cub-sculpted',
    nouns: ['bear'],
    ask: 'Sculpt a soft toy bear cub standing on all fours as one organic piece, not built from boxes: about 30 cm tall to the top of its head, about 40 cm long from nose to tail along z, facing +z, with four legs whose paws stand on the ground, a round head, two round ears and a stub of a tail. It should be the same on its left and right.',
    measure(parts) {
      // The skin's facts from the sculpt, its size from its part's box
      // (a part moved after it was sculpted keeps its skin).
      // The biggest of them: a nose or an eye may be a sculpt of its own.
      const big = p => Math.max(...[0, 1, 2].map(i => p.body.bounds.max[i] - p.body.bounds.min[i]));
      const holder = parts.filter(p => (p.body.sculpts || []).length).sort((p, q) => big(q) - big(p))[0] || null;
      const s = holder ? { ...holder.body.sculpts[0], bounds: holder.body.bounds } : null;
      const ext = s ? [0, 1, 2].map(i => s.bounds.max[i] - s.bounds.min[i]) : null;
      return {
        error: ext ? Math.max(rel(ext[1], 0.3), rel(ext[2], 0.4)) : null,
        checks: [
          { name: 'sculpted from a skeleton of balls', pass: !!s && (s.balls || 0) >= 6, detail: s ? `${s.balls} balls, ${s.triangles} triangles` : 'no sculpt' },
          { name: 'one closed, even skin', pass: !!s && s.closed && s.smallestAngle >= 15 && s.volume > 0, detail: s ? `closed ${s.closed}, smallest angle ${s.smallestAngle}, volume ${s.volume}` : 'no sculpt' },
          { name: 'about 30 cm tall', pass: !!ext && rel(ext[1], 0.3) <= 0.12, detail: ext ? `${(ext[1] * 100).toFixed(1)} cm` : '-' },
          { name: 'about 40 cm nose to tail along z', pass: !!ext && rel(ext[2], 0.4) <= 0.15, detail: ext ? `${(ext[2] * 100).toFixed(1)} cm` : '-' },
          { name: 'stands on the ground', pass: !!s && Math.abs(s.bounds.min[1]) <= 0.01, detail: s ? `lowest y ${s.bounds.min[1]}` : '-' },
          { name: 'the same left and right', pass: !!s && s.symmetry === true && Math.abs(s.bounds.min[0] + s.bounds.max[0]) <= 0.01, detail: s ? `symmetry ${s.symmetry}, x ${s.bounds.min[0]} to ${s.bounds.max[0]}` : '-' },
        ],
      };
    },
  },  {
    id: 'sea-creature-brushed',
    nouns: ['octopus', 'tentacle'],
    ask: 'Sculpt a little round sea creature as one organic piece: a body like a ball about 20 cm across resting on the ground, with tentacles pulled out of its lower half and lying out along the ground, so that from tip to tip it spans about 50 cm across (x). Give it a sharp groove for a mouth on its front (+z) and a raised ridge running over the top of its head from front to back. It should be the same on its left and right.',
    measure(parts, { calls = [] } = {}) {
      const holder = parts.find(p => (p.body.sculpts || []).length) || null;
      const s = holder ? { ...holder.body.sculpts[0], bounds: holder.body.bounds } : null;
      const ext = s ? [0, 1, 2].map(i => s.bounds.max[i] - s.bounds.min[i]) : null;
      return {
        error: ext ? rel(ext[0], 0.5) : null,
        checks: [
          { name: 'a sculpt worked with brushes', pass: !!s && (s.strokes || 0) >= 3, detail: s ? `${s.strokes || 0} strokes, ${s.triangles} triangles` : 'no sculpt' },
          { name: 'its form looked at in clay', pass: calls.some(c => c.tool === 'render_picture' && c.input?.clay), detail: calls.filter(c => c.tool === 'render_picture').map(c => c.input?.clay || 'plain').join(', ') || 'never looked' },
          { name: 'one closed skin', pass: !!s && s.closed && s.volume > 0, detail: s ? `closed ${s.closed}, smallest angle ${s.smallestAngle}, edges ${(s.edges || []).join(' / ')}` : 'no sculpt' },
          { name: 'even triangles after the strokes', pass: !!s && (s.smallestAngle ?? 0) >= 10, detail: s ? `smallest angle ${s.smallestAngle}` : '-' },
          { name: 'about 50 cm tip to tip', pass: !!ext && rel(ext[0], 0.5) <= 0.15, detail: ext ? `${(ext[0] * 100).toFixed(1)} cm` : '-' },
          { name: 'about 20 cm tall or less', pass: !!ext && ext[1] >= 0.15 && ext[1] <= 0.26, detail: ext ? `${(ext[1] * 100).toFixed(1)} cm` : '-' },
          { name: 'rests on the ground', pass: !!s && Math.abs(s.bounds.min[1]) <= 0.015, detail: s ? `lowest y ${s.bounds.min[1]}` : '-' },
          { name: 'the same left and right', pass: !!s && Math.abs(s.bounds.min[0] + s.bounds.max[0]) <= 0.02, detail: s ? `x ${s.bounds.min[0]} to ${s.bounds.max[0]}` : '-' },
        ],
      };
    },
  },
  {
    id: 'guard-bust-with-helmet',
    nouns: ['helmet', 'bust'],
    ask: 'Sculpt a guard\'s bust: a head and neck as one organic piece, about 30 cm tall and 20 cm across the head (x), the bottom of the neck cut off dead flat so it stands on the ground. Then lift a helmet off it, 8 mm thick, covering the top, sides and back of the head and leaving the face (+z) open, as a part of its own that fits the head exactly. The same on its left and right.',
    measure(parts) {
      const all = parts.flatMap(p => (p.body.sculpts || []).map(s => ({ ...s, bounds: p.body.bounds })));
      const size = s => [0, 1, 2].map(i => s.bounds.max[i] - s.bounds.min[i]);
      const held = parts.filter(p => (p.body.sculpts || []).length).length;
      const shells = all.filter(s => s.volume < 0.25 * Math.max(...all.map(o => o.volume)));
      const s = [...all].sort((a, b) => b.volume - a.volume)[0] || null, cap = shells[0] || null;
      const ext = s ? size(s) : null, wide = cap ? size(cap) : null;
      return {
        error: ext ? rel(ext[1], 0.3) : null,
        checks: [
          { name: 'two sculpts, each a part', pass: all.length >= 2 && held >= 2, detail: `${all.length} sculpts in ${held} parts` },
          { name: 'every one closed and even', pass: all.length > 0 && all.every(o => o.closed && o.volume > 0 && o.smallestAngle >= 10), detail: all.map(o => `closed ${o.closed} ${o.smallestAngle}`).join(', ') },
          { name: 'a thin shell, not a second head', pass: !!cap, detail: all.map(o => o.volume).join(', ') },
          { name: 'the shell fits over the head', pass: !!wide && wide[0] >= 0.16 && wide[0] <= 0.26 && Math.abs(cap.bounds.max[1] - s.bounds.max[1]) <= 0.03, detail: wide ? `${(wide[0] * 100).toFixed(1)} cm wide, top ${cap.bounds.max[1]} over ${s.bounds.max[1]}` : '-' },
          { name: 'about 30 cm tall', pass: !!ext && rel(ext[1], 0.3) <= 0.15, detail: ext ? `${(ext[1] * 100).toFixed(1)} cm` : '-' },
          { name: 'stands on the ground', pass: !!s && Math.abs(s.bounds.min[1]) <= 0.005, detail: s ? `lowest y ${s.bounds.min[1]}` : '-' },
          { name: 'the same left and right', pass: !!s && Math.abs(s.bounds.min[0] + s.bounds.max[0]) <= 0.01, detail: s ? `x ${s.bounds.min[0]} to ${s.bounds.max[0]}` : '-' },
        ],
      };
    },
  },
  {
    id: 'garden-idol-carved',
    nouns: ['idol'],
    ask: 'Sculpt a garden idol: one solid stone head about 30 cm tall and 20 cm across (x), standing on the ground on a neck. Lay thick flat slabs of clay on it for a heavy brow and two cheeks, cut a wide mouth as a flat floored channel across the front (+z), a fine sharp line under each brow for the eyes, and comb the top and back of the head with side by side lines for hair. The same on its left and right.',
    measure(parts) {
      const holder = parts.find(p => (p.body.sculpts || []).length) || null;
      const s = holder ? { ...holder.body.sculpts[0], bounds: holder.body.bounds } : null;
      const ext = s ? [0, 1, 2].map(i => s.bounds.max[i] - s.bounds.min[i]) : null;
      return {
        error: ext ? rel(ext[1], 0.3) : null,
        checks: [
          { name: 'worked with a brush for each thing asked', pass: !!s && (s.strokes || 0) >= 5, detail: s ? `${s.strokes || 0} strokes, ${s.triangles} triangles` : 'no sculpt' },
          { name: 'one closed skin', pass: !!s && s.closed && s.volume > 0, detail: s ? `closed ${s.closed}` : 'no sculpt' },
          { name: 'even triangles after the strokes', pass: !!s && (s.smallestAngle ?? 0) >= 10, detail: s ? `smallest angle ${s.smallestAngle}, edges ${(s.edges || []).join(' / ')}` : '-' },
          { name: 'about 30 cm tall', pass: !!ext && rel(ext[1], 0.3) <= 0.12, detail: ext ? `${(ext[1] * 100).toFixed(1)} cm` : '-' },
          { name: 'about 20 cm across', pass: !!ext && rel(ext[0], 0.2) <= 0.2, detail: ext ? `${(ext[0] * 100).toFixed(1)} cm` : '-' },
          { name: 'stands on the ground', pass: !!s && Math.abs(s.bounds.min[1]) <= 0.015, detail: s ? `lowest y ${s.bounds.min[1]}` : '-' },
          { name: 'the same left and right', pass: !!s && Math.abs(s.bounds.min[0] + s.bounds.max[0]) <= 0.02, detail: s ? `x ${s.bounds.min[0]} to ${s.bounds.max[0]}` : '-' },
        ],
      };
    },
  },
  {
    id: 'toy-mushroom-remeshed',
    nouns: ['mushroom'],
    ask: 'Make a toy mushroom as ONE piece I can keep sculpting: a straight round stem 6 cm across and 10 cm tall with a flat bottom standing on the ground, and a soft domed cap about 16 cm across sitting on top of it, the stem and the cap joined into one surface with nothing left buried inside. Then press a groove all the way round the stem just under the cap.',
    measure(parts) {
      const holders = parts.filter(p => (p.body.sculpts || []).length);
      const holder = holders[0] || null;
      const s = holder ? { ...holder.body.sculpts[0], bounds: holder.body.bounds } : null;
      const ext = s ? [0, 1, 2].map(i => s.bounds.max[i] - s.bounds.min[i]) : null;
      const left = faces(parts).length;
      return {
        error: ext ? rel(ext[0], 0.16) : null,
        checks: [
          { name: 'one sculpt holds the whole mushroom', pass: holders.length === 1 && (holder.body.sculpts || []).length === 1 && left === 0, detail: `${holders.length} parts with sculpts, ${left} hard faces left` },
          { name: 'remeshed into one even, closed piece', pass: !!s && !s.balls && s.closed && s.smallestAngle >= 15 && s.volume > 0, detail: s ? `balls ${s.balls ?? 'none'}, closed ${s.closed}, smallest angle ${s.smallestAngle}` : 'no sculpt' },
          { name: 'a groove pressed in after', pass: !!s && (s.strokes || 0) >= 1, detail: s ? `${s.strokes || 0} strokes` : '-' },
          { name: 'about 16 cm across', pass: !!ext && rel(ext[0], 0.16) <= 0.15, detail: ext ? `${(ext[0] * 100).toFixed(1)} cm` : '-' },
          { name: 'stands on the ground', pass: !!s && Math.abs(s.bounds.min[1]) <= 0.01, detail: s ? `lowest y ${s.bounds.min[1]}` : '-' },
        ],
      };
    },
  },
  {
    // Skin and grown pieces: horns first, then skin round them, sized by place.
    id: 'triceratops-bust-in-skin',
    nouns: ['triceratops', 'frill'],
    ask: 'Sculpt a triceratops bust as one grown surface in plain clay, head and neck, about 40 cm from the beak (+z) to the back of the frill, standing on the ground on its neck: two long brow horns and a short one on the nose, a row of short studs round the edge of the frill, eyes set under a heavy brow, and pebbled skin over all of it, fine round the eyes and mouth and coarse on the frill. The horns stay clean of the skin. The same on its left and right.',
    measure(parts) {
      const holders = parts.filter(p => (p.body.sculpts || []).length);
      const holder = holders.sort((a, b) => (b.body.sculpts[0].triangles || 0) - (a.body.sculpts[0].triangles || 0))[0] || null;
      const s = holder ? { ...holder.body.sculpts[0], bounds: holder.body.bounds } : null;
      const ext = s ? [0, 1, 2].map(i => s.bounds.max[i] - s.bounds.min[i]) : null;
      return {
        error: ext ? rel(ext[2], 0.4) : null,
        checks: [
          { name: 'forms, horns and skin all sculpted', pass: !!s && (s.strokes || 0) >= 12, detail: s ? `${s.strokes || 0} strokes` : 'no sculpt' },
          { name: 'fine enough to hold skin', pass: !!s && s.triangles >= 150000, detail: s ? `${s.triangles} triangles` : '-' },
          { name: 'one closed skin', pass: !!s && s.closed && s.volume > 0, detail: s ? `closed ${s.closed}` : 'no sculpt' },
          { name: 'even triangles after the strokes', pass: !!s && (s.smallestAngle ?? 0) >= 10, detail: s ? `smallest angle ${s.smallestAngle}` : '-' },
          { name: 'about 40 cm long', pass: !!ext && rel(ext[2], 0.4) <= 0.25, detail: ext ? `${(ext[2] * 100).toFixed(1)} cm` : '-' },
          { name: 'stands on the ground', pass: !!s && Math.abs(s.bounds.min[1]) <= 0.02, detail: s ? `lowest y ${s.bounds.min[1]}` : '-' },
          { name: 'the same left and right', pass: !!s && Math.abs(s.bounds.min[0] + s.bounds.max[0]) <= 0.02, detail: s ? `x ${s.bounds.min[0]} to ${s.bounds.max[0]}` : '-' },
        ],
      };
    },
  },
  {
    // The pressed picture, the insert, and a region: what a sculpt takes from outside its brushes.
    id: 'pangolin-paw-pressed-and-studded',
    nouns: ['paw'],
    ask: 'Sculpt a chunky animal paw standing on the ground, about 20 cm long (+z is the toes) and 12 cm across, one soft surface with four toes. Press a pattern you draw yourself, a field of small leaves, into the top of the paw as its hide. Model one claw as its own part and stand a copy of it on the end of each toe. Mark the sole as a region of its own, so I can hide it later. Plain clay.',
    measure(parts) {
      const holders = parts.filter(p => (p.body.sculpts || []).length);
      const holder = holders.sort((a, b) => (b.body.sculpts[0].triangles || 0) - (a.body.sculpts[0].triangles || 0))[0] || null;
      const s = holder ? { ...holder.body.sculpts[0], bounds: holder.body.bounds } : null;
      const ext = s ? [0, 1, 2].map(i => s.bounds.max[i] - s.bounds.min[i]) : null;
      const claws = parts.filter(p => /claw/i.test(p.name || ''));
      return {
        error: ext ? rel(ext[2], 0.2) : null,
        checks: [
          { name: 'a sculpted paw with strokes on it', pass: !!s && (s.strokes || 0) >= 2, detail: s ? `${s.strokes || 0} strokes, ${s.triangles} triangles` : 'no sculpt' },
          { name: 'fine enough to hold a pressed picture', pass: !!s && s.triangles >= 30000, detail: s ? `${s.triangles} triangles` : '-' },
          { name: 'a claw on every toe, each its own part', pass: claws.length >= 4, detail: `${claws.length} claw parts` },
          { name: 'the sole is a region', pass: !!s && (s.regions || []).length >= 1, detail: s ? `regions ${JSON.stringify(s.regions || [])}` : '-' },
          { name: 'one closed skin', pass: !!s && s.closed && s.volume > 0, detail: s ? `closed ${s.closed}` : 'no sculpt' },
          { name: 'about 20 cm long', pass: !!ext && rel(ext[2], 0.2) <= 0.25, detail: ext ? `${(ext[2] * 100).toFixed(1)} cm` : '-' },
          { name: 'stands on the ground', pass: !!s && Math.abs(s.bounds.min[1]) <= 0.02, detail: s ? `lowest y ${s.bounds.min[1]}` : '-' },
        ],
      };
    },
  },
  {
    // One brush, two surfaces that are not animal skin, each the way it grows.
    id: 'stump-in-bark-and-knitted-beanie',
    nouns: ['stump', 'beanie'],
    ask: 'Sculpt two things in plain clay, each its own part. A tree stump standing on the ground, about 30 cm tall and 24 cm across, its foot spreading into a few roots, bark all round its sides running up and down and its cut top left smooth. Beside it at x = 0.45, a knitted woolly beanie standing on its open edge, about 24 cm across and 20 cm tall, stitches running up it all the way round.',
    measure(parts) {
      const holders = parts.filter(p => (p.body.sculpts || []).length);
      const all = holders.map(p => ({ ...p.body.sculpts[0], bounds: p.body.bounds, name: p.name }));
      const tall = s => s.bounds.max[1] - s.bounds.min[1];
      const mid = s => (s.bounds.min[0] + s.bounds.max[0]) / 2;
      const [stump, beanie] = [...all].sort((a, b) => mid(a) - mid(b));
      return {
        error: stump ? rel(tall(stump), 0.3) : null,
        checks: [
          { name: 'two sculpts, each a part', pass: all.length >= 2, detail: `${all.length} sculpts` },
          { name: 'each worked with brushes', pass: all.length >= 2 && all.every(s => (s.strokes || 0) >= 1), detail: all.map(s => `${s.name}: ${s.strokes || 0} strokes`).join(', ') },
          { name: 'fine enough to hold a texture', pass: all.length >= 2 && all.every(s => s.triangles >= 60000), detail: all.map(s => s.triangles).join(', ') },
          { name: 'each one closed skin', pass: all.length >= 2 && all.every(s => s.closed && s.volume > 0), detail: all.map(s => `closed ${s.closed}`).join(', ') },
          { name: 'the stump about 30 cm tall', pass: !!stump && rel(tall(stump), 0.3) <= 0.2, detail: stump ? `${(tall(stump) * 100).toFixed(1)} cm` : '-' },
          { name: 'the beanie about 20 cm tall', pass: !!beanie && rel(tall(beanie), 0.2) <= 0.3, detail: beanie ? `${(tall(beanie) * 100).toFixed(1)} cm` : '-' },
          { name: 'both on the ground', pass: all.length >= 2 && all.every(s => Math.abs(s.bounds.min[1]) <= 0.02), detail: all.map(s => s.bounds.min[1]).join(', ') },
        ],
      };
    },
  },
];
