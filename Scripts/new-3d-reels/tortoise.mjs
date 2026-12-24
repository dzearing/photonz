const r = v => +v.toFixed(5), B = (x, y, z, radius, from) => ({ at: [r(x), r(y), r(z)], radius, ...(from === undefined ? {} : { from }) });
export const STAGE = +(process.env.STAGE ?? 9);
// ---------- body
export const bones = [
  B(0, .126, 0, .076), B(0, .122, -.09, .072, 0), B(0, .122, .08, .066, 0),
  B(0, .130, .158, .043, 2), B(0, .152, .203, .040, 3), B(0, .177, .245, .047, 4), B(0, .1725, .290, .0265, 5), B(.017, .162, .257, .0335, 5),
  B(.080, .100, .100, .038, 2), B(.124, .070, .130, .034, 8), B(.126, .038, .150, .030, 9), B(.127, .020, .160, .032, 10),
  B(.082, .102, -.108, .046, 1), B(.116, .062, -.118, .038, 12), B(.119, .020, -.118, .035, 13),
  B(0, .088, -.180, .022, 1), B(0, .070, -.212, .012, 15), B(0, .156, .293, .0225, 6), B(0, .147, .270, .026, 17),
];
// ---------- shell: a dome, ellipse in plan
export const A = .150, C = .193, Z0 = -.015, Y0 = .100, H = .155;
const dome = [B(0, .100, -.015, .150), B(0, .100, -.065, .142, 0), B(0, .100, .035, .142, 0)];
/** A place on the dome from the plan: u across, w along (front +1), the rim at length 1. */
export const on = (u, w, lift = 0) => { const p = Math.hypot(u, w) || 1e-6, f = Math.min(p, 1.12) * Math.PI / 2, s = Math.sin(f) / p, k = 1 + lift; return [r(A * k * s * u), r(Y0 + H * k * Math.cos(f)), r(Z0 + C * k * s * w)]; };
const none = { symmetry: 'none' }, I = { invert: true };
const mix = (a, b, t) => a.map((v, i) => v + (b[i] - v) * t);
const line = (a, b, n = 7) => Array.from({ length: n }, (_, i) => mix(a, b, i / (n - 1)));
const RING = .80;
const pol = (deg, p) => [Math.sin(deg * Math.PI / 180) * p, Math.cos(deg * Math.PI / 180) * p];
// corners of the plates, right side
const v = { f: [.24, .755], a: [.25, .50], b: [.25, .17], c: [.25, -.17], d: [.25, -.50], e: [.30, -.735], m1: [.355, .335], m2: [.365, 0], m3: [.345, -.335], g0: [.33, .62] };
const mir = p => [-p[0], p[1]];
const arc = (d0, d1, p = RING, n = 9) => Array.from({ length: n }, (_, i) => pol(d0 + (d1 - d0) * i / (n - 1), p));
const deg = p => Math.atan2(p[0], p[1]) * 180 / Math.PI;
const R1 = 52, R2 = 88, R3 = 124;
export const scutes = {
  v1: [v.f, v.a, mir(v.a), mir(v.f)], v2: [v.a, v.m1, v.b, mir(v.b), mir(v.m1), mir(v.a)], v3: [v.b, v.m2, v.c, mir(v.c), mir(v.m2), mir(v.b)], v4: [v.c, v.m3, v.d, mir(v.d), mir(v.m3), mir(v.c)], v5: [v.d, v.e, mir(v.e), mir(v.d)],
  c1: [v.f, ...arc(deg(v.f), R1), v.m1, v.a], c2: [v.m1, ...arc(R1, R2), v.m2, v.b], c3: [v.m2, ...arc(R2, R3), v.m3, v.c], c4: [v.m3, ...arc(R3, deg(v.e)), v.d],
};
const marg = [7.5, 21, 35, 50, 65, 80, 95, 110, 125, 140, 155, 169];
marg.forEach((a, i) => { const b = marg[i + 1] ?? 191; scutes['m' + (i + 1)] = [...arc(a, b, RING, 5), ...arc(b, a, 1.03, 5)]; });
scutes.m0 = [...arc(-7.5, 7.5, RING, 5), ...arc(7.5, -7.5, 1.03, 5)];
const centre = q => { const n = q.length; return [q.reduce((s, p) => s + p[0], 0) / n, q.reduce((s, p) => s + p[1], 0) / n]; };
const dense = (q, step = .045) => { const o = []; q.forEach((a, i) => { const b = q[(i + 1) % q.length], n = Math.max(1, Math.round(Math.hypot(a[0] - b[0], a[1] - b[1]) / step)); for (let k = 0; k < n; k++) o.push(mix(a, b, k / n)); }); o.push(o[0]); return o; };
const mirrored = n => n[0] === 'c' || (n[0] === 'm' && n !== 'm0' && n !== 'm12');
const both = n => mirrored(n) ? {} : none;
const shellStrokes = [];
/** Looking straight into the dome at the middle of a path. */
const into = path => { const n = path.length, m = [0, 1, 2].map(k => path.reduce((s, p) => s + p[k], 0) / n), d = [-m[0], Y0 - m[1] - .03, Z0 - m[2]], l = Math.hypot(...d); return d.map(v => r(v / l)); };
// the rim flares: a roll pushed out along the marginal plates
shellStrokes.push({ stroke: 'draw', path: Array.from({ length: 41 }, (_, i) => { const p = pol(i * 9, .97); return on(...p); }), radius: .024, strength: .9, ...none });
shellStrokes.push({ stroke: 'draw', path: Array.from({ length: 41 }, (_, i) => on(...pol(i * 9, 1.04))), radius: .020, strength: .9, ...none });
for (const [d, up, out] of [[0, .010, .004], [40, .012, .010], [138, .012, .010]]) { const p = on(...pol(d, .98)), s0 = Math.sin(d * Math.PI / 180), c0 = Math.cos(d * Math.PI / 180); shellStrokes.push({ stroke: 'grab', path: [p, [r(p[0] + s0 * out), r(p[1] + up), r(p[2] + c0 * out)]], radius: .075, strength: 1, ...(d ? {} : none) }); }
if (STAGE > 1) for (const [n, q] of Object.entries(scutes)) {
  // each plate a low hill
  const c = centre(q), big = n[0] !== 'm';
  if (big) { shellStrokes.push({ stroke: 'inflate', path: [on(...c)], radius: .046, strength: .32, ...both(n) }); }
}
// each seam once, the right side and the middle; the mirror cuts the left
const seams = new Map(), key = p => p.map(x => Math.round(x * 40)).join();
if (STAGE > 1) for (const q of Object.values(scutes)) q.forEach((p, i) => { const o = q[(i + 1) % q.length]; if (p[0] + o[0] < -1e-6 || Math.hypot(...p) > 1 && Math.hypot(...o) > 1) return; const k = [key(p), key(o)].sort().join('|'); if (!seams.has(k)) seams.set(k, [p, o]); });
const cut = (path, o) => shellStrokes.push(...['draw', 'crease'].map((stroke, i) => ({ stroke, ...(i ? {} : I), path, through: into(path), radius: i ? .0042 : .0062, strength: i ? .8 : .95, detail: .0012, falloff: 'sharp', ...o }))); const cutOld = (path, o) => shellStrokes.push({ stroke: 'draw', ...I, path, radius: .0062, strength: .95, detail: .0014, falloff: 'sharp', ...o }, { stroke: 'crease', path, radius: .004, strength: .8, detail: .0012, ...o });
for (const [p, o] of seams.values()) { const h = p => Math.hypot(...p); if (Math.abs(h(p) - RING) < .02 && Math.abs(h(o) - RING) < .02) continue; cut(line(p, o, 6).map(p => on(...p)), Math.abs(p[0] + o[0]) < 1e-6 ? none : {}); }
if (STAGE > 1) for (let a = -2; a < 180; a += 22.5) cut(Array.from({ length: 9 }, (_, i) => on(...pol(a + i * 24.5 / 8, RING))), {});
if (STAGE > 2) for (const [n, q] of Object.entries(scutes)) {
  const c = centre(q), big = n[0] !== 'm', to = n[0] === 'c' ? [c[0] * .9, c[1]] : c;
  const w = big ? [.86, .75] : [];
  w.forEach((k, i) => shellStrokes.push({ stroke: 'draw', invert: true, path: dense(q.map(p => mix(to, p, k))).map(p => on(...p)), through: into([on(...to)]), radius: .0038, strength: .34 - i * .03, detail: .0011, ...both(n) }));
  const beads = k => dense(q.map(p => mix(to, p, k)), .05).map(p => on(...p));
  shellStrokes.push({ stroke: 'pebbles', paths: big ? [beads(.62), beads(.36), beads(.08)] : [beads(.55), beads(.15)], through: into([on(...to)]), radius: big ? .013 : .009, strength: .26, size: big ? .0052 : .0046, wide: 1.1, vary: .8, detail: .0009, ...both(n) });
}
export const shell = { part: 'Shell', detail: .005, mirror: true, skeleton: dome, strokes: shellStrokes, baseCut: [[-1, .088, .3], [-1, .088, -.3]] };

// ---------- the head, the legs, the skin
const side = { through: [-1, 0, 0] }, yz = (...p) => p.map(([z, y]) => [.05, y, z]);
export const EYE = [.0275, .1860, .2665, .0165];
const bs = [];
const D = (stroke, path, radius, strength, o = {}) => bs.push({ stroke, path, radius, strength, ...o });
const ring = (z, y, rad, a0 = -150, a1 = 150, n = 15) => Array.from({ length: n }, (_, i) => { const a = (a0 + (a1 - a0) * i / (n - 1)) * Math.PI / 180; return [r(rad * Math.sin(a)), r(y + rad * Math.cos(a)), r(z)]; });
if (STAGE > 1) {
  D('flatten', [[0, .224, .235], [0, .208, .280]], .026, .4, none);               // the flat of the skull
  D('draw', yz([.244, .2035], [.262, .2065], [.280, .2005]), .010, .4, side);      // a low brow
  D('smooth', yz([.268, .164], [.284, .160]), .014, .7, side);
  D('draw', yz([.2665, .1860]), .021, .5, { ...I, ...side });                     // socket
  D('draw', yz([.284, .178], [.300, .172]), .009, .35, { ...I, ...side });         // the snout draws in before the eye
  D('grab', [[0, .156, .3155], [0, .1475, .3175]], .013, 1, none);                    // the beak hooks down
  D('draw', yz([.315, .1500], [.303, .1545], [.288, .1535], [.272, .1535], [.260, .1565], [.252, .1600]), .0052, .95, { ...I, ...side, falloff: 'sharp', detail: .0010 });
  D('crease', yz([.316, .1500], [.303, .1545], [.288, .1535], [.272, .1535], [.260, .1565], [.252, .1600]), .0040, 1, { ...side, detail: .0008 });
  D('draw', yz([.308, .1610], [.294, .1620], [.276, .1610]), .006, .3, side);       // the upper lip's edge
  D('draw', [[.0062, .1810, .3120]], .0034, 1, { ...I, detail: .0007 });            // nostril
  D('flatten', yz([.222, .168], [.224, .166]), .012, .7, side);                    // the ear's drum
  const n = 20, slit = Array.from({ length: n + 1 }, (_, i) => { const a = i / n * 2 * Math.PI, c = Math.cos(a), t = Math.sin(a); return [.05, r(EYE[1] + (t > 0 ? .0112 : .0100) * t - .0008 * c), r(EYE[2] + .0004 + .0136 * c)]; });
  bs.push({ stroke: 'opening', path: slit, ...side, ball: EYE, radius: .013, size: .0020, strength: 1, detail: .0008 });
  // the forearm flattens, the elbow stands out
  D('flatten', [[.150, .070, .150], [.150, .035, .165]], .030, .4);
  D('smooth', yz([.236, .190], [.244, .200]), .010, .8, side);
}
if (STAGE > 2) {
  const paths = (stroke, paths, radius, strength, size, o = {}) => bs.push({ stroke, paths, radius, strength, size, ...o });
  // folds round the neck where it draws in
  for (const [z, y, w] of [[.150, .128, .042], [.162, .132, .042], [.174, .137, .041], [.186, .143, .041], [.197, .148, .041]]) D('draw', ring(z, y, w), .0055, .55, { ...I, ...none, pressure: [.3, 1, .8, 1, .6, 1, .9, 1, .5, 1, .8, 1, 1, .7, .3], detail: .0014 });
  paths('pebbles', [ring(.150, .128, .042), ring(.172, .136, .042), ring(.196, .148, .042)], .014, .32, .0034, { wide: 1.4, vary: .8, detail: .0008, ...none });
  // the head: broad plates on the skull, small round the eye and mouth
  paths('pebbles', [[[0, .226, .220], [0, .212, .298]], [[.018, .222, .220], [.012, .203, .290]]], .014, .30, [.0120, .0068], { wide: 1.2, vary: .8, detail: .0009 });
  paths('pebbles', [yz([.206, .213], [.232, .2175], [.262, .2160], [.290, .2075])], .0060, .26, .0060, { wide: 1.2, vary: .8, ...side, detail: .0008 });
  paths('pebbles', [yz([.206, .204], [.232, .208], [.262, .209], [.290, .200], [.304, .188]), yz([.205, .192], [.232, .196], [.246, .194])], .0065, .26, .0052, { wide: 1.2, vary: .8, ...side, detail: .0008 });
  paths('pebbles', [yz([.210, .180], [.243, .182]), yz([.212, .166], [.246, .168]), yz([.214, .152], [.238, .154]), yz([.222, .140], [.250, .143], [.284, .144])], .009, .30, .0066, { wide: 1.2, vary: .8, ...side, detail: .0009 });
  paths('pebbles', [yz([.250, .172], [.268, .1665], [.290, .1690]), yz([.290, .186], [.298, .181])], .0050, .24, .0036, { wide: 1.2, vary: .7, ...side, detail: .0007 });
  paths('pebbles', [[[0, .130, .215], [0, .126, .290]], [[.022, .134, .215], [.016, .130, .286]]], .013, .35, .0050, { wide: 1.2, vary: .8, detail: .0010 });
  // forearm: big overlapping scales, pointing down
  paths('scales', [[[.104, .098, .140], [.104, .022, .176]], [[.128, .098, .150], [.127, .022, .190]], [[.150, .092, .145], [.150, .022, .176]], [[.161, .084, .122], [.158, .022, .155]]], .015, .75, [.010, .015], { wide: 1.25, vary: .55, detail: .0010 });
  const back = { through: [0, 0, 1] }, front = { through: [0, 0, -1] };
  paths('pebbles', [[[.150, .100, .085], [.158, .070, .105], [.156, .012, .132]], [[.150, .085, .070], [.150, .060, .095], [.150, .012, .120]]], .014, .45, .0058, { wide: 1.2, vary: .8, ...side, detail: .0010 });
  paths('pebbles', [[[.100, .090, .080], [.105, .012, .120]], [[.130, .080, .080], [.130, .012, .120]]], .015, .45, .0058, { wide: 1.2, vary: .8, ...back, detail: .0010 });
  paths('pebbles', [[[.060, .130, .140], [.095, .125, .130], [.140, .115, .120]], [[.030, .085, .130], [.070, .090, .130]], [[.028, .110, .140], [.062, .110, .135]]], .014, .35, .0050, { wide: 1.2, vary: .8, ...front, detail: .0011 });
  paths('pebbles', [ring(.132, .126, .052, -120, 120)], .013, .3, .0046, { wide: 1.3, vary: .8, detail: .0010, ...none });
  // the mouth again, over the skin
  D('draw', yz([.288, .1535], [.272, .1535], [.260, .1565], [.253, .1598]), .0045, .9, { ...I, ...side, falloff: 'sharp', detail: .0008 });
  D('crease', yz([.300, .1550], [.288, .1535], [.272, .1535], [.260, .1565], [.252, .1600]), .0036, 1, { ...side, detail: .0007 });
  // hind legs: a column of plates, larger toward the foot
  paths('pebbles', [[[.15, .090, -.095], [.15, .012, -.095]], [[.15, .090, -.118], [.15, .012, -.118]], [[.15, .090, -.141], [.15, .012, -.139]]], .013, .55, [.0060, .0110], { wide: 1.15, vary: .7, ...side, detail: .0011 });
  paths('pebbles', [[[.092, .074, -.080], [.098, .014, -.090]], [[.120, .072, -.081], [.121, .014, -.085]]], .015, .5, [.0060, .0105], { wide: 1.15, vary: .7, detail: .0011 });
  paths('pebbles', [[[.090, .085, -.16], [.100, .012, -.15]], [[.120, .085, -.16], [.124, .012, -.15]]], .015, .5, [.0060, .0105], { wide: 1.15, vary: .7, ...back, detail: .0011 });
  paths('pebbles', [[[.05, .092, -.172], [.05, .076, -.214]]], .014, .45, .0052, { wide: 1.2, ...side, detail: .0010 });
}
const body = { part: 'Body', detail: .004, mirror: true, skeleton: bones, strokes: bs, baseCut: [[-1, .004, .4], [-1, .004, -.4]] };
const eye = { part: 'Eye', detail: .002, mirror: true, skeleton: [B(...EYE)] };

export { body, eye };

// ---------- a dead leaf: two edges and a rib lofted, then given its thickness
const LEAF = .040, UP = .0125, YAW = 82 * Math.PI / 180;   // half its length, how high it is built, how it lies across the nose
const lie = ([x, y, z]) => [r(x * Math.cos(YAW) + z * Math.sin(YAW)), r(y + UP), r(z * Math.cos(YAW) - x * Math.sin(YAW))];
const rib = (side) => Array.from({ length: 9 }, (_, i) => {
  const t = i / 8, z = (t * 2 - 1) * LEAF, w = side * Math.sin(Math.PI * Math.pow(t, .8)) * .021 + side * .0006;
  return lie([w, .005 * Math.cos(t * Math.PI * 2) + Math.abs(w) * .38, z]);
});
const curve = (pts) => [pts[0], { through: pts.slice(1) }];
export const leaf = [
  { drawPath: curve(rib(-1)), as: 'left' }, { drawPath: curve(rib(0)), as: 'rib' }, { drawPath: curve(rib(1)), as: 'right' },
  { surface: 'loft', curves: ['left', 'rib', 'right'], as: 'blade' }, { thicken: 'blade', thickness: .0011 },
];
export const stem = [{ followPath: { profile: { circle: { radius: .0010 } }, path: [lie([0, .0052, -LEAF * .2]), { curve: [lie([0, .0040, -LEAF * .6]), lie([0, .005, -LEAF]), lie([0, .012, -LEAF * 1.45])] }] } }];

// ---------- the look in its eye: an iris and a pupil standing a hair proud of
// the ball, off to the front so a turn about the line through both eyes looks
// up and down
const LOOK = [.80, .10, .59], EYE_AT = EYE.slice(0, 3), R = EYE[3];
const cap = (rad, proud) => ({ skeleton: [{ at: EYE_AT.map((c, i) => r(c + LOOK[i] * (R + proud - rad))), radius: rad }], detail: .0009, mirror: true });
export const iris = [cap(.0118, .0003)], pupil = [cap(.0078, .0007)];
export const skin = (q) => [{ skeleton: q.skeleton, detail: q.detail, mirror: q.mirror ?? true }, ...(q.strokes ?? []), ...(q.baseCut ? [{ slice: q.baseCut, through: [-1, 0, 0], away: [0, -1, 0] }] : [])];
