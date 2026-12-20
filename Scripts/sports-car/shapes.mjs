// Smooth shapes for the sports car's small parts, as rings of points for
// cage.mjs: seats, dash, console, mirrors, spokes. Nothing here is a box.
// A ring runs anticlockwise seen from before the first ring, looking down
// the body (for one that runs toward the tail: top, left, bottom, right).

const add = (a, b) => a.map((v, i) => v + b[i]);
const mul = (a, k) => a.map((v) => v * k);
const unit = (a) => mul(a, 1 / Math.hypot(...a));
const cross = (a, b) => [a[1] * b[2] - a[2] * b[1], a[2] * b[0] - a[0] * b[2], a[0] * b[1] - a[1] * b[0]];
const round = (r) => r.map((p) => p.map((v) => +v.toFixed(5)));

/** A rounded-square ring of `m` points: half sizes a (along u) and b (along
 *  v), `power` 2 an ellipse and higher squarer. Starts at +v, turns to +u. */
export const loop = (c, u, v, a, b, m = 12, power = 3) => round(Array.from({ length: m }, (_, j) => {
  const t = j * 2 * Math.PI / m, s = Math.sin(t), k = Math.cos(t);
  const p = (w) => Math.sign(w) * Math.abs(w) ** (2 / power);
  return add(c, add(mul(u, a * p(s)), mul(v, b * p(k))));
}));

/** A seat along its side profile: the cushion back to the headrest, its
 *  sides rolling up into bolsters. `z` is its middle. */
export function seat(z, { proud = 0, wide = 1, bolster = 1 } = {}) {
  // x, y on the side profile, half width, thickness, bolster height
  const P = [[.215, .262, .165, .05, .00], [.190, .288, .205, .085, .02], [.06, .276, .222, .10, .05], [-.09, .258, .228, .10, .065], [-.205, .252, .228, .105, .07],
    [-.290, .300, .230, .105, .075], [-.345, .42, .238, .10, .080], [-.390, .56, .242, .095, .085], [-.425, .69, .222, .085, .060], [-.446, .775, .150, .075, .012],
    [-.458, .835, .125, .07, .004], [-.470, .895, .115, .065, 0], [-.478, .925, .085, .045, 0]];
  return P.map(([x, y, w0, t, h], i) => {
    const a = P[Math.max(0, i - 1)], b = P[Math.min(P.length - 1, i + 1)];
    const along = unit([b[0] - a[0], b[1] - a[1], 0]), n = cross([0, 0, 1], along).map((v) => -v); // toward the one sitting
    const w = w0 * wide, B = h * bolster, at = (s, o) => add([x, y, z + s * w], mul(n, o + proud));
    const half = [at(0, 0), at(.42, .002), at(.68, .25 * B), at(.86, B), at(1, .75 * B), at(1, -.45 * t), at(.72, -t), at(0, -t)];
    return round([...half, ...half.slice(1, -1).reverse().map(([p, q, r]) => [p, q, 2 * z - r])]);
  });
}

/** The dash, from one door to the other, higher over the driver's dials. */
export function dash() {
  const S = [[.48, .800], [.60, .790], [.675, .752], [.69, .715], [.63, .672], [.53, .645], [.45, .635], [.40, .648], [.365, .680], [.345, .718], [.350, .768], [.395, .797]];
  const hood = (z) => .050 * Math.exp(-(((z + .28) / .13) ** 4));
  return [-.60, -.585, -.50, -.40, -.28, -.16, -.06, .10, .28, .46, .585, .60].map((z, i, all) => {
    const end = i === 0 || i === all.length - 1 ? .8 : 1;
    return round(S.map(([x, y]) => { const u = Math.max(0, (y - .70) / .10); return [.50 + (x - .50) * end - .045 * hood(z) / .05 * (x < .4 ? 1 : 0), .655 + (y - .655) * end + hood(z) * u, z]; }));
  });
}

/** The bridge between the seats, climbing to the dash. */
export const console_ = () => [[.46, .665, .060, .15], [.40, .655, .085, .19], [.31, .575, .090, .17], [.20, .455, .085, .11], [.02, .405, .085, .085], [-.16, .400, .088, .085], [-.26, .395, .084, .08], [-.285, .385, .07, .06]]
  .map(([x, top, w, h]) => loop([x, top - h, 0], [0, 0, 1], [0, 1, 0], w, h, 12, 4));

/** A mirror's housing: a teardrop, blunt at the glass. `k` +1 left, -1 right. */
export const mirror = (c, k) => [[.125, .15, .010], [.110, .45, .008], [.065, .82, .004], [0, 1, 0], [-.045, 1.0, 0], [-.060, .95, 0]]
  .map(([x, s, up]) => loop([c[0] + x, c[1] - up, c[2] + .012 * k * (1 - s)], [0, 0, 1], [0, 1, 0], .096 * s, .049 * s, 12, 2.6));

/** One wheel spoke lying flat (y the wheel's outside), from the hub out to
 *  the rim, `lean` degrees round by the time it gets there. */
export function spoke(w, lean) {
  const A = lean * Math.PI / 180;
  return [[.045, .026, .020, w - .040], [.075, .022, .019, w - .034], [.13, .0145, .016, w - .030], [.19, .0130, .014, w - .030], [.232, .016, .014, w - .026], [.246, .019, .012, w - .026]].map(([r, half, deep, y], i) => {
    const t = A * Math.min(1, Math.max(0, (r - .05) / .18)), out = [Math.cos(t), 0, -Math.sin(t)], side = [-Math.sin(t), 0, -Math.cos(t)];
    return loop([out[0] * r, y - deep, out[2] * r], mul(side, -1), [0, 1, 0], half, deep, 8, 4);
  });
}

/** The smallest that holds a size: a rounded body along x, for tanks and
 *  tubs whose corners show. */
export const pod = (x0, x1, c, a, b, power = 4) => [[0, .72], [.04, .94], [.16, 1], [.84, 1], [.96, .94], [1, .72]]
  .map(([t, s]) => loop([x1 + (x0 - x1) * t, c[0], c[1]], [0, 0, 1], [0, 1, 0], a * s, b * s, 12, power));

/** A flat plate across the car, its corners round and its edges eased. */
export const plate = (x0, x1, c, a, b, power = 7) => [[0, .97], [.2, 1], [.8, 1], [1, .97]]
  .map(([t, s]) => loop([x1 + (x0 - x1) * t, c[0], c[1]], [0, 0, 1], [0, 1, 0], a * s, b * s, 16, power));

/** A tub's side sill: high at the bulkheads, scooped low at the door. */
export const sill = (z) => [[.98, .455, .9], [.95, .455, 1], [.75, .43, 1], [.45, .375, 1], [.0, .365, 1], [-.35, .41, 1], [-.59, .49, 1], [-.62, .49, .9]]
  .map(([x, top, s]) => loop([x, (top + .10) / 2, z], [0, 0, 1], [0, 1, 0], .055 * s, (top - .10) / 2 * s, 12, 5));

/** An open luggage tub: up its outside, over a round rim and down inside. */
export const tub = (x, y0, y1, a, b) => [[y0, .86], [y0 + .02, .95], [y1 - .015, 1], [y1, .985], [y1, .95], [y1 - .015, .925], [y0 + .045, .88], [y0 + .03, .80]]
  .map(([y, s]) => loop([x, y, 0], [0, 0, 1], [1, 0, 0], a * s, b * s, 16, 6));
