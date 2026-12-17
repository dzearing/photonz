// The sports car's outer body as smooth (subdivision) bodies: the shell from
// nose to tail, the glass canopy and the engine cover. Each is a ring of
// points per station along the car; Scripts/sports-car-reel.mjs draws the
// first ring, pushes it the car's length, smooths it, cuts it into as many
// rings as there are stations and moves every cage point onto its place.
//
// A smooth surface sits inside its cage, so `cageFor` moves the cage points
// out until the surface passes through the drawn ones (the surface point of
// a cage point on a fine quad grid is the 1-4-1 average of it and its
// neighbours each way).
//
// Axes as in geometry.mjs: x along the car (+x the nose), y up, z across (+z
// the car's left).

import { CAR } from "./geometry.mjs";

/** A smooth value through keys [x, v] (Catmull-Rom, clamped at the ends). */
export function spline(keys, x) {
  const k = [...keys].sort((a, b) => a[0] - b[0]);
  if (x <= k[0][0]) return k[0][1];
  if (x >= k.at(-1)[0]) return k.at(-1)[1];
  let i = 0;
  while (x > k[i + 1][0]) i++;
  const [x0, y0] = k[i], [x1, y1] = k[i + 1];
  const h = x1 - x0, t = (x - x0) / h;
  const slope = (j) => {
    const a = k[Math.max(0, j - 1)], b = k[Math.min(k.length - 1, j + 1)];
    return (b[1] - a[1]) / (b[0] - a[0]);
  };
  const m0 = slope(i) * h, m1 = slope(i + 1) * h;
  const t2 = t * t, t3 = t2 * t;
  return (2 * t3 - 3 * t2 + 1) * y0 + (t3 - 2 * t2 + t) * m0 + (-2 * t3 + 3 * t2) * y1 + (t3 - t2) * m1;
}

// The design, as lines along the car (metres).
export const SHELL = {
  nose: 2.28, tail: -2.18,
  // the centre of the top: a wedge bonnet, the cockpit dipping under the
  // canopy, the deck behind it under the engine cover, a raised tail
  centre: [[2.28, 0.33], [2.12, 0.45], [1.85, 0.58], [1.3, 0.71], [0.95, 0.74], [0.78, 0.75], [0.62, 0.60],
           [-0.50, 0.60], [-0.66, 0.78], [-1.2, 0.84], [-1.75, 0.88], [-2.18, 0.875]],
  // the crown of the fenders, seen from the side: high over each wheel, a
  // waist at the door, the rear haunch the highest
  crown: [[2.28, 0.35], [2.12, 0.50], [1.85, 0.66], [1.3, 0.81], [0.8, 0.80], [0.25, 0.78], [-0.45, 0.84],
          [-1.0, 0.94], [-1.36, 0.97], [-1.8, 0.95], [-2.18, 0.895]],
  // half the width in plan: a nose tapering to a point, a waist at the door, full hips
  width: [[2.28, 0.50], [2.18, 0.72], [2.02, 0.87], [1.7, 0.955], [1.3, 0.975], [0.6, 0.95], [0.1, 0.93],
          [-0.6, 0.95], [-1.36, 0.99], [-1.9, 0.97], [-2.18, 0.88]],
  // the underside along the side sills
  sill: [[2.28, 0.22], [2.0, 0.17], [1.0, 0.13], [-1.0, 0.13], [-1.8, 0.21], [-2.18, 0.33]],
  // how far the flank scoops in ahead of the rear wheel (the side intake)
  scoop: [[0.05, 0], [-0.25, 0.05], [-0.75, 0.085], [-0.92, 0.03], [-1.0, 0]],
};

const ARCH_R = 0.395; // a 5 cm gap round a 0.345 tyre: the wheels fill the arches

/** How high the arch is at x: its edge over a wheel, null between them. */
export function archAt(x, sill = 0.18) {
  for (const axle of [CAR.frontAxle, CAR.rearAxle]) {
    const dx = Math.abs(x - axle);
    if (dx < ARCH_R) return CAR.wheelR + Math.sqrt(ARCH_R * ARCH_R - dx * dx);
    // past the circle the edge runs down to the sill on a short flare
    if (dx < ARCH_R + 0.09) return CAR.wheelR + (sill - CAR.wheelR) * Math.pow((dx - ARCH_R) / 0.09, 0.7);
  }
  return null;
}

/** The shell's section at x: its left half from the top centre round to the
 *  bottom centre, as [z, y] (z >= 0). */
export function shellHalf(x) {
  const W = spline(SHELL.width, x), crown = spline(SHELL.crown, x), c = spline(SHELL.centre, x);
  const sill = spline(SHELL.sill, x), scoop = x < 0.05 && x > -1.0 ? spline(SHELL.scoop, x) : 0;
  const arch = archAt(x, sill + 0.05);
  const low = arch ?? sill + 0.05;
  const zc = W - 0.15; // where the crown is
  const top = (z) => c + (crown - c) * Math.pow(z / zc, 2.2);
  const belt = Math.max(crown - 0.13, low + 0.06); // the widest point
  const mid = (belt + low) / 2;
  return [
    [0, c], [0.33 * zc, top(0.33 * zc)], [0.66 * zc, top(0.66 * zc)], [zc, crown],
    [W - 0.035, crown - 0.045], [W, belt],
    [W - 0.012 - scoop, mid], [W - 0.04 - scoop * 0.6, low + 0.012],
    [W - 0.13, arch ? low : sill + 0.01],
    [Math.min(0.6, W - 0.22), arch ? low - 0.02 : sill], [Math.min(0.3, (W - 0.22) / 2), Math.min(sill, 0.16)], [0, Math.min(sill, 0.16)],
  ];
}

/** A whole ring from its left half: the right half mirrored, no point twice. */
export function ring(half) {
  const right = half.slice(1, -1).map(([z, y]) => [-z, y]).reverse();
  return [...half, ...right];
}

// The canopy: dark glass from the windscreen's foot over the cockpit; the
// engine cover carries the same section on to the tail.
export const CANOPY = {
  roof: [[0.82, 0.74], [0.55, 0.95], [0.25, 1.09], [0.0, 1.14], [-0.30, 1.15], [-0.62, 1.10]],
  base: [[0.82, 0.70], [0.0, 0.70], [-0.62, 0.70]],
  half: [[0.82, 0.50], [0.5, 0.63], [0.0, 0.67], [-0.62, 0.64]],
};
export const COVER = {
  roof: [[-0.62, 1.10], [-1.0, 1.03], [-1.4, 0.97], [-1.78, 0.93]],
  base: [[-0.62, 0.70], [-1.78, 0.80]],
  half: [[-0.62, 0.64], [-1.2, 0.57], [-1.78, 0.46]],
};

/** A canopy-like section: a rounded top over sides that lean in (tumblehome). */
export function domeHalf(spec, x) {
  const top = spline(spec.roof, x), base = spline(spec.base, x), b = spline(spec.half, x);
  const t = b - Math.min(0.13, (top - base) * 0.5); // half width at the top
  const h = top - base;
  return [
    [0, top], [0.45 * t, top - 0.012], [0.85 * t, top - 0.04], [t + 0.04, top - 0.11 * Math.min(1, h / 0.3)],
    [b - 0.005, base + h * 0.35], [b, base], [0.5 * b, base - 0.02], [0, base - 0.02],
  ];
}

/** Stations from x0 to x1, closer where `dense(x)` says. */
export function stationsBy(x0, x1, step) {
  const xs = [x0];
  const dir = Math.sign(x1 - x0);
  while (dir * (x1 - xs.at(-1)) > 1e-9) {
    const next = xs.at(-1) + dir * step(xs.at(-1));
    xs.push(dir * (x1 - next) < step(next) * 0.4 ? x1 : next);
  }
  return xs.map((v) => +v.toFixed(4));
}

/** Stations for the shell: every 6.5 cm round a wheel, 16 cm elsewhere. */
export function shellStations() {
  const near = (x) => Math.min(Math.abs(x - CAR.frontAxle), Math.abs(x - CAR.rearAxle)) < ARCH_R + 0.08;
  const end = (x) => x > 1.95 || x < -1.98;
  return stationsBy(SHELL.nose, SHELL.tail, (x) => (near(x) || near(x - 0.065) || end(x) ? 0.065 : 0.16));
}

/**
 * Cage points for a surface through `rings` (each [x, [[z, y]...]] with the
 * same count), so the smooth surface passes near every given point: the
 * points are moved out by what the surface falls short, a few times over.
 * Returns [[x, y, z]...] per ring.
 */
export function cageFor(rings) {
  const T = rings.map(([x, pts]) => pts.map(([z, y]) => [x, y, z]));
  const n = T.length, m = T[0].length;
  let P = T.map((r) => r.map((p) => [...p]));
  const limit = (P) => P.map((r, i) => r.map((p, j) => {
    const across = (q) => q.map((v, k) => (r[(j + m - 1) % m][k] + 4 * v + r[(j + 1) % m][k]) / 6);
    const a = across(p);
    // along the car the stations are close and the lines smooth: only the
    // section is pushed out, so a sharp change (an arch) does not ring
    return a;
  }));
  for (let it = 0; it < 12; it++) {
    const L = limit(P);
    P = P.map((r, i) => r.map((p, j) => p.map((v, k) => {
      // x stays where the station is; only the section is pushed out
      if (k === 0) return T[i][j][0];
      return v + 0.8 * (T[i][j][k] - L[i][j][k]);
    })));
  }
  return P;
}

/** The creases a body keeps crisp: `along` runs the length of the car at a
 *  section point (and its mirror), `first`/`last` round the end rings. */
export const SHELL_CREASES = { along: [[3, 0.7], [5, 0.5], [7, 0.8]], first: 0.9, last: 0.75 };
