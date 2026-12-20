// The sports car's shape, in metres: an original mid-engined two seater
// (task a-reel-of-a-highly-detailed-sports-car-being-bui). Pure numbers, no
// calls: Scripts/sports-car-reel.mjs turns each piece into model_solid steps.
//
// Axes as model_solid has them: x runs along the car (+x is the nose), y is
// up (the ground is y 0), z across it (+z is the car's left side, toward a
// viewer standing on that side).

export const CAR = {
  length: 4.40, halfWidth: 0.98, height: 1.13,
  frontAxle: 1.30, rearAxle: -1.36, // wheelbase 2.66
  frontTrack: 0.815, rearTrack: 0.83, // wheel centre z, each side
  wheelR: 0.345, rimR: 0.254, archR: 0.39,
  sill: 0.12, nose: 2.24, tail: -2.16,
};

const lerp = (a, b, t) => a + (b - a) * t;
const ease = (t) => t * t * (3 - 2 * t);

/** A value along the car, eased between keys [x, value]. */
export function along(keys, x) {
  const k = [...keys].sort((a, b) => a[0] - b[0]);
  if (x <= k[0][0]) return k[0][1];
  for (let i = 1; i < k.length; i++) {
    if (x <= k[i][0]) return lerp(k[i - 1][1], k[i][1], ease((x - k[i - 1][0]) / (k[i][0] - k[i - 1][0])));
  }
  return k.at(-1)[1];
}

// The side view and the plan view, as keys along x.
export const LINES = {
  // the bonnet and rear deck on the centre line
  deck: [[2.24, 0.42], [2.05, 0.55], [1.9, 0.63], [1.69, 0.70], [1.3, 0.77], [0.9, 0.81], [0.55, 0.84],
         [-0.65, 0.92], [-1.1, 0.95], [-1.75, 0.92], [-2.16, 0.86]],
  // the crown of the fenders: high over each wheel, a waist between
  shoulder: [[2.24, 0.47], [2.05, 0.66], [1.9, 0.77], [1.69, 0.86], [1.3, 0.95], [0.91, 0.89], [0.4, 0.86],
             [-0.3, 0.87], [-0.97, 0.94], [-1.36, 0.99], [-1.75, 0.96], [-2.16, 0.88]],
  // half the width in plan: a tapered nose, full hips, a tucked tail
  width: [[2.24, 0.70], [2.12, 0.84], [2.0, 0.91], [1.69, 0.96], [1.3, 0.98], [0.91, 0.97], [0.3, 0.95],
          [-0.5, 0.97], [-1.36, 0.98], [-1.85, 0.96], [-2.16, 0.90]],
  // how low the body comes down at its outer edge
  bottom: [[2.24, 0.19], [1.69, 0.15], [0.91, 0.12], [-0.97, 0.12], [-1.75, 0.20], [-2.16, 0.28]],
};

/** Where the wheel arch's edge is at x: its height over a wheel, null between. */
export function archTop(x) {
  for (const axle of [CAR.frontAxle, CAR.rearAxle]) {
    const dx = Math.abs(x - axle);
    if (dx <= CAR.archR) return CAR.wheelR + Math.sqrt(Math.max(0, CAR.archR * CAR.archR - dx * dx));
  }
  return null;
}

/**
 * One section of a body panel at station x, as [z, y] points round its
 * outline (z >= 0, the car's left half), anticlockwise seen from the nose.
 * `inner` is the z its inner edge stands at; `under` the y of its underside
 * at that inner edge (the floor of a solid panel); the outer side comes down
 * to the arch at a wheel and to the body's bottom elsewhere.
 */
export function bodySection(x, { inner, under, arch = true, topAtInner, step }) {
  const W = along(LINES.width, x);
  const sh = along(LINES.shoulder, x);
  const deck = along(LINES.deck, x);
  const at = arch ? archTop(x) : null;
  const low = at ?? along(LINES.bottom, x);
  // the top runs from the deck on the centre line out to the shoulder
  const topAt = (z) => {
    if (topAtInner !== undefined && z <= inner + 1e-6) return topAtInner;
    const t = Math.min(1, z / (W - 0.10));
    return lerp(deck, sh, Math.pow(t, 1.6));
  };
  const pts = [];
  // the top from the inner edge out to the shoulder, finely so it reads as one curve
  const z0 = inner, z1 = W - 0.10;
  for (let i = 0; i <= 6; i++) {
    const z = lerp(z0, z1, i / 6);
    pts.push([z, i === 0 ? topAt(inner) : (i === 6 ? sh : topAt(z))]);
  }
  // the shoulder rolls over into the flank on a quarter round
  for (const a of [0.3, 0.6, 0.85]) {
    const ang = a * Math.PI / 2;
    pts.push([W - 0.10 + 0.10 * Math.sin(ang), sh - 0.13 * (1 - Math.cos(ang))]);
  }
  pts.push([W, sh - 0.13]);
  // the flank tucks under toward the bottom
  const flankBottom = Math.max(low + 0.05, sh - 0.13 - 0.05);
  pts.push([W - 0.006, lerp(sh - 0.13, flankBottom, 0.5)]);
  pts.push([W - 0.016, lerp(sh - 0.13, flankBottom, 0.85)]);
  pts.push([W - 0.03, flankBottom]);
  pts.push([W - 0.07, low]);
  if (step) {
    // an inner side that steps out below (the quarter clears the tub)
    pts.push([step[0], Math.min(under ?? low, low)]);
    pts.push([step[0], step[1]]);
    pts.push([inner, step[1]]);
  } else {
    pts.push([inner, Math.min(under ?? low, low)]);
  }
  return pts;
}

/** Mirror [z, y] points to the right half, keeping them anticlockwise. */
export const mirrorZY = (pts) => pts.map(([z, y]) => [-z, y]).reverse();

/** Whether a closed outline crosses itself (checked before a call). */
export function crossesItself(poly) {
  const n = poly.length;
  const o = (p, q, r) => (q[0] - p[0]) * (r[1] - p[1]) - (q[1] - p[1]) * (r[0] - p[0]);
  const hit = (a, b, c, d) => o(c, d, a) * o(c, d, b) < 0 && o(a, b, c) * o(a, b, d) < 0;
  for (let i = 0; i < n; i++) for (let k = i + 2; k < n; k++) {
    if (i === 0 && k === n - 1) continue;
    if (hit(poly[i], poly[(i + 1) % n], poly[k], poly[(k + 1) % n])) return [i, k];
  }
  return null;
}

/** Stations from x0 to x1 (either way) about `step` apart, ends included. */
export function stations(x0, x1, step) {
  const n = Math.max(2, Math.round(Math.abs(x1 - x0) / step) + 1);
  return Array.from({ length: n }, (_, i) => +(x0 + (x1 - x0) * i / (n - 1)).toFixed(4));
}

/** A ring path lying flat (round the up axis) through `c`, walked anticlockwise from above. */
export function flatRing(c, r) {
  const [x, y, z] = c, s = Math.SQRT1_2;
  return [[x, y, z + r],
    { arc: [[x + r * s, y, z + r * s], [x + r, y, z]] },
    { arc: [[x + r * s, y, z - r * s], [x, y, z - r]] },
    { arc: [[x - r * s, y, z - r * s], [x - r, y, z]] },
    { arc: [[x - r * s, y, z + r * s], [x, y, z + r]] }];
}

/** The height of the body's top at (x, z) on the left half, as bodySection draws it. */
export function topAt(x, z) {
  const W = along(LINES.width, x), sh = along(LINES.shoulder, x), deck = along(LINES.deck, x);
  const t = Math.min(1, Math.abs(z) / (W - 0.10));
  return lerp(deck, sh, Math.pow(t, 1.6));
}

/** A panel across the middle of the car (the bonnet, the rear deck): its top
 *  follows the body from -half to +half, its underside flat at `under`. */
export function centreSection(x, half, under) {
  const zs = [half, half * 0.66, half * 0.33, 0, -half * 0.33, -half * 0.66, -half];
  return [...zs.map((z) => [z, topAt(x, z)]), [-half, under], [half, under]];
}

/** The character line along the side: the upper panels end on it, the skirts
 *  and bumpers below start from it. */
export const lineAt = (x) => along(LINES.shoulder, x) - 0.20;

/** An upper panel's section: top, shoulder and a short flank down to the
 *  character line. Its proportions barely change along the car, so a blend
 *  through it never slides its points into creases. */
export function upperSection(x, { inner }) {
  const W = along(LINES.width, x), sh = along(LINES.shoulder, x), line = lineAt(x);
  const pts = [];
  const z1 = W - 0.10;
  for (let i = 0; i <= 6; i++) {
    const z = lerp(inner, z1, i / 6);
    pts.push([z, i === 6 ? sh : topAt(x, z)]);
  }
  for (const a of [0.3, 0.6, 0.85]) {
    const ang = a * Math.PI / 2;
    pts.push([W - 0.10 + 0.10 * Math.sin(ang), sh - 0.13 * (1 - Math.cos(ang))]);
  }
  pts.push([W, sh - 0.13]);
  pts.push([W - 0.005, sh - 0.165]);
  pts.push([W - 0.012, line]);
  pts.push([inner, line]);
  return pts;
}

/** A skirt or bumper below the character line, down to the arch over a wheel
 *  or the body's bottom elsewhere. */
export function lowerSection(x, { inner, arch }) {
  const W = along(LINES.width, x), line = lineAt(x);
  const at = arch ? archTop(x) : null;
  const bottom = Math.min(at ?? along(LINES.bottom, x), line - 0.012);
  const h = line - bottom;
  return [[inner, line], [W - 0.012, line], [W - 0.018, line - h * 0.45], [W - 0.03, bottom + Math.min(0.03, h * 0.3)], [W - 0.06, bottom], [inner, bottom]];
}

/** Whether a point [z, y] is inside a closed outline. */
export function inside(poly, [pz, py]) {
  let hit = false;
  for (let i = 0, j = poly.length - 1; i < poly.length; j = i++) {
    const [zi, yi] = poly[i], [zj, yj] = poly[j];
    if ((yi > py) !== (yj > py) && pz < (zj - zi) * (py - yi) / (yj - yi) + zi) hit = !hit;
  }
  return hit;
}

/** A straight path from the first section to the last that passes through
 *  every one of them: [[x0, y0, z], [x1, y1, z]], or null. */
export function pathThrough(xs, sectionAt) {
  const secs = xs.map(sectionAt);
  const zs = secs.flat().map(([z]) => z);
  const zlo = Math.min(...zs), zhi = Math.max(...zs);
  for (const fz of [0.5, 0.4, 0.6, 0.3, 0.7, 0.2, 0.8, 0.1, 0.9]) {
    const z = zlo + (zhi - zlo) * fz;
    const span = (sec) => {
      const ys = [];
      for (let y = Math.min(...sec.map((p) => p[1])); y <= Math.max(...sec.map((p) => p[1])); y += 0.002) if (inside(sec, [z, y])) ys.push(y);
      return ys.length ? [Math.min(...ys), Math.max(...ys)] : null;
    };
    const a = span(secs[0]), b = span(secs.at(-1));
    if (!a || !b) continue;
    const fs = [0.5, 0.4, 0.6, 0.3, 0.7, 0.2, 0.8, 0.1, 0.9, 0.05, 0.95];
    for (const f0 of fs) for (const f1 of fs) {
      const y0 = a[0] + (a[1] - a[0]) * f0, y1 = b[0] + (b[1] - b[0]) * f1;
      const ok = xs.every((x, i) => inside(secs[i], [z, y0 + (y1 - y0) * (x - xs[0]) / (xs.at(-1) - xs[0])]));
      if (ok) return [[xs[0], y0, z], [xs.at(-1), y1, z]];
    }
  }
  return null;
}
