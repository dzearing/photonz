// The shut lines of the sports car and the panels they part. Each line is one
// curve drawn clear of the body and cast onto it; each panel is its own copy
// of the skin (skin.mjs), cut along just the lines round it, with everything
// past them taken out, and given a wall. Two neighbours are cut along the
// same line, so the gap between them is the cut's own and they lie flush.
//
// `from` is where a line is cast from: "side" (z 2, points [x, y]), "top"
// (y 3, points [x, z]), "front" / "rear" (x 4 / -4, points [z, y]). Lines on
// one side of the car are written for the left (+z) and mirrored for the
// right; `through` lines cut both sides at once.

import { CAR } from "./geometry.mjs";
import { spline } from "./shell.mjs";

// ---- drawing helpers --------------------------------------------------------

/** A smooth open line through `points`, sampled evenly enough to cast well. */
function smooth(points, steps = 6) {
  const out = [], n = points.length;
  const at = (i) => points[Math.max(0, Math.min(n - 1, i))];
  for (let i = 0; i < n - 1; i++) for (let k = 0; k < steps; k++) {
    const t = k / steps, [a, b, c, d] = [at(i - 1), at(i), at(i + 1), at(i + 2)];
    out.push([0, 1].map((j) => 0.5 * (2 * b[j] + (c[j] - a[j]) * t + (2 * a[j] - 5 * b[j] + 4 * c[j] - d[j]) * t * t + (3 * b[j] - a[j] - 3 * c[j] + d[j]) * t ** 3)));
  }
  return [...out, points.at(-1)];
}

/** A closed or open outline of straight runs with round corners: corners are
 *  [x, y, radius]. */
function rounded(corners, closed = true) {
  const out = [], n = corners.length;
  corners.forEach(([x, y, r = 0], i) => {
    if (!r || (!closed && (i === 0 || i === n - 1))) { out.push([x, y]); return; }
    const a = corners[(i + n - 1) % n], b = corners[(i + 1) % n];
    const unit = (p) => { const d = Math.hypot(p[0] - x, p[1] - y); return [(p[0] - x) / d, (p[1] - y) / d, d]; };
    const u = unit(a), v = unit(b);
    const half = Math.acos(Math.max(-1, Math.min(1, u[0] * v[0] + u[1] * v[1]))) / 2;
    const back = Math.min(r / Math.tan(half), u[2] * 0.48, v[2] * 0.48);
    const p = [x + u[0] * back, y + u[1] * back], q = [x + v[0] * back, y + v[1] * back];
    for (let k = 0; k <= 7; k++) { // a round through p and q, tangent to both sides
      const t = k / 7, w = Math.sin(half);
      const s = (1 - t) ** 2 + 2 * t * (1 - t) * w + t * t;
      out.push([0, 1].map((j) => ((1 - t) ** 2 * p[j] + 2 * t * (1 - t) * w * [x, y][j] + t * t * q[j]) / s));
    }
  });
  return out;
}

const circle = (cx, cy, r, n = 48) => Array.from({ length: n }, (_, i) => [cx + r * Math.cos(i * 2 * Math.PI / n), cy + r * Math.sin(i * 2 * Math.PI / n)]);

// ---- the lines --------------------------------------------------------------

// The car's long line, seen from above: from the bonnet's front corner, along
// its edge, past the windscreen and the side window's foot, and on down the
// engine cover to the tail.
const LONG = [[2.06, .46], [1.95, .525], [1.80, .565], [1.60, .59], [1.28, .625], [1.00, .665], [.80, .735], [.60, .785], [.35, .80], [.02, .808],
              [-.32, .818], [-.55, .81], [-.75, .775], [-1.0, .725], [-1.36, .675], [-1.72, .645], [-2.0, .63], [-2.3, .62]];
export const longAt = (x) => spline(LONG, x);
const along = (x0, x1, n = 40) => Array.from({ length: n + 1 }, (_, i) => { const x = x0 + (x1 - x0) * i / n; return [x, longAt(x)]; });

const COWL = 0.80, REAR_ROOF = -0.66, DECK = -1.58;
// a line across the car from above, bowed `bow` forward at the middle
const across = (x, bow, z = 1.1) => Array.from({ length: 25 }, (_, i) => { const t = -1 + i / 12; return [x + bow * (1 - t * t), t * z]; });
const cowlAt = (z) => COWL + 0.10 * (1 - (z / 0.735) ** 2);

export const LINES = {
  bonnet: { from: "top", closed: true, points: (() => {
    const side = along(COWL, 2.02, 26);            // back to front on the left
    const front = Array.from({ length: 13 }, (_, i) => { const t = 1 - i / 6; return [2.02 + 0.075 * (1 - t * t), longAt(2.02) * t]; });
    const back = Array.from({ length: 13 }, (_, i) => { const z = longAt(COWL) * (-1 + i / 6); return [cowlAt(z), z]; });
    return [...side, ...front.slice(1), ...side.slice(0, -1).reverse().map(([x, z]) => [x, -z]), ...back.slice(1, -1)];
  })() },
  long: { from: "top", pair: true, points: along(2.06, -2.3, 70) },
  cowl: { from: "top", points: Array.from({ length: 25 }, (_, i) => { const z = 1.1 * (-1 + i / 12); return [cowlAt(Math.max(-0.75, Math.min(0.75, z))), z]; }) },
  rearRoof: { from: "top", points: across(REAR_ROOF, -0.10) },
  deck: { from: "top", points: across(DECK, -0.05) },
  // seen from the side
  nose: { from: "side", through: true, points: smooth([[1.50, .46], [1.68, .505], [1.86, .560], [2.02, .640], [2.12, .80]]) },
  tail: { from: "side", through: true, points: smooth([[-1.52, .50], [-1.74, .56], [-1.93, .70], [-2.005, .86], [-2.02, 1.1]]) },
  tailSplit: { from: "side", through: true, points: [[-1.5, .565], [-2.4, .565]] },
  diffuser: { from: "side", through: true, points: [[-1.5, .40], [-2.4, .40]] },
  skirt: { from: "side", pair: true, points: smooth([[1.12, .235], [.80, .245], [0, .262], [-.70, .285], [-1.15, .30]]) },
  // under the sill, turning out to the flank at each wheel arch
  sill: { from: "bottom", pair: true, points: rounded([[1.015, 1.1], [1.015, .80, .04], [-.972, .80, .04], [-.972, 1.1]], false) },
  // its foot is the skirt's own line, a little below which this one turns
  door: { from: "side", pair: true, points: rounded([[.70, 1.0], [.765, .66, .3], [.735, .19], [-.27, .19], [-.30, .36, .12], [-.545, .63, .10], [-.46, 1.0]], false) },
  archFront: { from: "side", pair: true, closed: true, points: circle(CAR.frontAxle, CAR.wheelR, 0.388) },
  archRear: { from: "side", pair: true, closed: true, points: circle(CAR.rearAxle, CAR.wheelR, 0.392) },
  // openings
  screen: { from: "top", closed: true, points: rounded([[.775, .655, .05], [.20, .505, .06], [.235, 0], [.20, -.505, .06], [.775, -.655, .05], [.86, 0]].map(([x, z, r]) => [x, z, r ?? .9])) },
  window: { from: "side", pair: true, closed: true, points: rounded([[.585, .812, .015], ...smooth([[.56, .825], [.42, .884], [.22, .960], [.00, 1.004], [-.22, 1.014], [-.40, .995]]).slice(1), [-.515, .945, .05], [-.465, .872, .03]]) },
  lamp: { from: "top", pair: true, closed: true, points: rounded([[2.045, .600, .02], [1.955, .790, .03], [1.66, .815, .02], [1.80, .690, .05]]) },
  intake: { from: "side", pair: true, closed: true, points: rounded([[-.60, .655, .02], [-.865, .70, .03], [-.93, .60, .03], [-.80, .44, .03], [-.66, .42, .03]]) },
  mouth: { from: "front", closed: true, points: rounded([[.25, .345, .03], [.215, .20, .03], [-.215, .20, .03], [-.25, .345, .03]]) },
  mouthSide: { from: "front", pair: true, closed: true, points: rounded([[.30, .335, .03], [.69, .385, .03], [.735, .30, .03], [.64, .195, .03], [.335, .20, .03]]) },
  rearGrille: { from: "rear", closed: true, points: rounded([[.62, .755, .03], [.55, .625, .03], [-.55, .625, .03], [-.62, .755, .03]]) },
  tailLamp: { from: "rear", closed: true, points: rounded([[.76, .845, .012], [.75, .800, .012], [-.75, .800, .012], [-.76, .845, .012]]) },
  handle: { from: "side", pair: true, closed: true, points: rounded([[-.40, .722, .008], [-.205, .712, .008], [-.205, .690, .008], [-.40, .700, .008]]) },
  doorCard: { from: "side", pair: true, closed: true, points: rounded([[.70, .74, .03], [.70, .345, .06], [-.28, .36, .08], [-.50, .64, .08], [-.43, .755, .03]]) },
  // the seal that carries a side window on its door: it laps the glass's foot
  // above and the door card's top below, behind the body's own edge
  seal: { from: "side", pair: true, closed: true, points: rounded([[.600, .715, .01], [.600, .822, .01], [.555, .836, .02], ...smooth([[.30, .846], [.0, .862], [-.25, .876]]), [-.470, .892, .02], [-.470, .730, .02]]) },
  well: { from: "top", closed: true, points: rounded([[1.70, .30, .07], [1.13, .345, .07], [1.13, -.345, .07], [1.70, -.30, .07]]) },
  engineBay: { from: "top", closed: true, points: rounded([[-.80, .47, .06], [-1.54, .47, .08], [-1.54, -.47, .08], [-.80, -.47, .06]]) },
  engineGlass: { from: "top", closed: true, points: rounded([[-.885, .435, .03], [-1.535, .36, .03], [-1.535, -.36, .03], [-.885, -.435, .03]]) },
  plate: { from: "rear", closed: true, points: rounded([[.30, .52, .03], [.26, .43, .03], [-.26, .43, .03], [-.30, .52, .03]]) },
};
for (let i = 0; i < 5; i++) {
  const x = -.93 - .125 * i, w = .40 - .018 * i;
  LINES[`slot${i + 1}`] = { from: "top", closed: true, points: rounded([[x, w, .018], [x - .06, w - .012, .018], [x - .06, -w + .012, .018], [x, -w, .018]]) };
}

// ---- the panels -------------------------------------------------------------
//
// The first line is one that parts the skin by itself: a line that parts it
// only together with others is refused while nothing is parted yet.
// `lines` with a trailing " L"/" R" is one side of a pair; `keep` is a place
// the panel lies near (the piece of the cut skin nearest it, of at least `min` and at most `max` m2, is the panel);
// `box` [x0, x1, y0, y1, z0, z1] holds the whole panel: the skin past it is
// dropped before any cut, so a cut works out only what it crosses.

const boxOf = (k, x0, x1, y0, y1, z0, z1) => (k > 0 ? [x0, x1, y0, y1, z0, z1] : [x0, x1, y0, y1, -z1, -z0]);
const SIDE = (s, k) => ({
  [`Front fender ${s}`]: { group: `Front end`, lines: [`archFront ${s}`, "nose", `long ${s}`, `door ${s}`, `skirt ${s}`, `lamp ${s}`], box: boxOf(k, .70, 2.15, .20, .90, .40, 1.05), min: 0.3, keep: [1.25, .78, .86 * k] },
  [`Door skin ${s}`]: { group: `Door ${s}`, lines: [`archFront ${s}`, `long ${s}`, `door ${s}`, `skirt ${s}`, `handle ${s}`], box: boxOf(k, -.62, .82, .20, .88, .70, 1.05), min: 0.4, keep: [.1, .55, .9 * k] },
  [`Side skirt ${s}`]: { group: `Sides`, lines: [`archFront ${s}`, `archRear ${s}`, `skirt ${s}`, `sill ${s}`], box: boxOf(k, -1.05, 1.1, .10, .34, .72, 1.05), min: 0.1, keep: [.03, .18, .91 * k], look: "carbon" },
  [`Rear quarter ${s}`]: { group: `Rear end`, lines: [`archRear ${s}`, "tail", `long ${s}`, `door ${s}`, `skirt ${s}`, `intake ${s}`], box: boxOf(k, -2.05, -.40, .24, 1.0, .60, 1.05), min: 0.4, keep: [-1.36, .86, .93 * k] },
});

export const PANELS = {
  "Front bumper": { group: "Front end", lines: ["bonnet", "archFront R", "archFront L", "nose", "lamp R", "lamp L", "mouth", "mouthSide R", "mouthSide L"], box: [1.45, 2.4, .10, .70, -1.1, 1.1], min: 0.3, keep: [2.2, .42, 0] },
  Bonnet: { group: "Front end", lines: ["bonnet"], box: [.75, 2.15, .45, .85, -.75, .75], keep: [1.4, .68, 0] },
  ...SIDE("R", 1), ...SIDE("L", -1),
  "Roof and pillars": { group: "Cabin", lines: ["cowl", "long R", "long L", "rearRoof", "screen", "window R", "window L"], box: [-.85, .95, .70, 1.25, -.85, .85], min: 0.8, keep: [-.2, 1.14, 0] },
  "Engine cover": { group: "Rear end", lines: ["rearRoof", "long R", "long L", "deck", "slot1", "slot2", "slot3", "slot4", "slot5"], box: [-1.70, -.60, .80, 1.15, -.85, .85], min: 0.5, keep: [-1.2, .95, .48] },
  "Rear deck": { group: "Rear end", lines: ["deck", "long R", "long L", "tail"], box: [-2.08, -1.55, .80, 1.0, -.70, .70], keep: [-1.8, .9, 0] },
  "Tail panel": { group: "Rear end", lines: ["archRear R", "archRear L", "tail", "tailSplit", "rearGrille", "tailLamp"], box: [-2.3, -1.65, .54, 1.0, -1.05, 1.05], min: 0.15, keep: [-2.15, .90, 0] },
  "Rear bumper": { group: "Rear end", lines: ["archRear R", "archRear L", "tail", "tailSplit", "diffuser", "plate"], box: [-2.3, -1.5, .38, .60, -1.1, 1.1], min: 0.1, keep: [-2.04, .48, 0] },
  Diffuser: { group: "Rear end", lines: ["archRear R", "archRear L", "tail", "diffuser"], box: [-2.3, -1.5, .10, .42, -1.1, 1.1], keep: [-2.1, .36, 0], look: "carbon" },
  // glass and lamp covers: the same skin, so they sit flush in their openings
  Windscreen: { group: "Cabin", lines: ["screen"], box: [.15, .95, .70, 1.15, -.75, .75], keep: [.5, .93, 0], look: "glass" },
  "Side window R": { group: "Door R", lines: ["window R"], box: [-.55, .65, .80, 1.12, .50, .85], keep: [0, .93, .7], look: "sideGlass" },
  "Side window L": { group: "Door L", lines: ["window L"], box: [-.55, .65, .80, 1.12, -.85, -.50], keep: [0, .93, -.7], look: "sideGlass" },
  "Headlight cover R": { group: "Headlight R", lines: ["lamp R"], box: [1.6, 2.1, .50, .80, .55, .90], keep: [1.85, .62, .73], look: "lens" },
  "Headlight cover L": { group: "Headlight L", lines: ["lamp L"], box: [1.6, 2.1, .50, .80, -.90, -.55], keep: [1.85, .62, -.73], look: "lens" },
  "Tail light": { group: "Rear end", lines: ["tailLamp"], box: [-2.3, -2.05, .78, .88, -.80, .80], keep: [-2.16, .82, 0], look: "tail" },
};

// What lies behind an opening: the same outline cut from the skin and carried
// in by `shift`, so a lamp, a duct or a door has depth and not a flat plate.
const BEHIND = (name, group, line, keep, box, shift, look) => { PANELS[name] = { group, lines: [line], keep, box, shift, look, behind: true }; };
for (const [s, k] of [["R", 1], ["L", -1]]) {
  BEHIND(`Door card ${s}`, `Door ${s}`, `doorCard ${s}`, [.1, .55, .9 * k], boxOf(k, -.62, .82, .26, .88, .70, 1.05), [0, 0, -.045 * k], "leather");
  BEHIND(`Window seal ${s}`, `Door ${s}`, `seal ${s}`, [.06, .80, .80 * k], boxOf(k, -.55, .68, .66, .95, .50, 1.05), [0, -.012, -.018 * k], "black");
  PANELS[`Door handle ${s}`] = { group: `Door ${s}`, lines: [`handle ${s}`], keep: [-.3, .7, .93 * k], box: boxOf(k, -.45, -.15, .66, .75, .80, 1.05), look: "carbon" };
  BEHIND(`Headlight floor ${s}`, `Headlight ${s}`, `lamp ${s}`, [1.85, .62, .73 * k], boxOf(k, 1.6, 2.1, .50, .80, .55, .90), [-.01, -.065, 0], "black");
  BEHIND(`Intake floor ${s}`, "Rear end", `intake ${s}`, [-.76, .57, .94 * k], boxOf(k, -1.0, -.5, .38, .74, .80, 1.05), [-.03, 0, -.10 * k], "black");
  BEHIND(`Side duct floor ${s}`, "Front end", `mouthSide ${s}`, [2.17, .28, .52 * k], boxOf(k, 1.9, 2.4, .15, .42, .25, .80), [-.09, 0, 0], "black");
}
BEHIND("Mouth floor", "Front end", "mouth", [2.24, .27, 0], [1.9, 2.4, .15, .40, -.30, .30], [-.10, 0, 0], "black");
BEHIND("Tail light housing", "Rear end", "tailLamp", [-2.16, .82, 0], [-2.3, -2.0, .78, .88, -.80, .80], [.02, 0, 0], "black");
BEHIND("Exhaust surround", "Rear end", "plate", [-2.13, .48, 0], [-2.3, -1.9, .40, .56, -.36, .36], [.05, 0, 0], "black");
BEHIND("Rear grille floor", "Rear end", "rearGrille", [-2.13, .69, 0], [-2.3, -2.0, .58, .80, -.7, .7], [.06, 0, 0], "black");

// The trims of the two bays: the lid's own outline carried down under it, with
// a hole where the luggage well or the engine is; and glass under the louvres.
PANELS["Front bay trim"] = { group: "Front end", lines: ["bonnet", "well"], keep: [1.4, .72, 0], min: 0.7, max: 1.4, box: [.75, 2.15, .45, .85, -.75, .75], shift: [0, -.052, 0], look: "bay", behind: true };
BEHIND("Luggage floor", "Front end", "well", [1.4, .72, 0], [1.0, 1.85, .55, .85, -.45, .45], [0, -.192, 0], "carpet");
Object.assign(PANELS["Luggage floor"], { min: 0.2, max: 0.6 });
PANELS["Engine bay trim"] = { group: "Rear end", lines: ["rearRoof", "long R", "long L", "deck", "engineBay"], keep: [-1.15, .95, 0], min: 0.2, max: 0.55, box: [-1.70, -.60, .80, 1.15, -.85, .85], shift: [0, -.056, 0], look: "bay", behind: true };
BEHIND("Engine glass", "Rear end", "engineGlass", [-1.2, .95, 0], [-1.70, -.70, .80, 1.15, -.60, .60], [0, -.014, 0], "sideGlass");

/** A line as a drawn path, standing clear of the body, for `R` mirrored. */
export function pathOf(key) {
  const [, name, side] = key.match(/^(\S+)(?: ([LR]))?$/), line = LINES[name], k = side === "L" ? -1 : 1;
  const place = { side: ([x, y]) => [x, y, 2 * k], top: ([x, z]) => [x, 3, z * k], bottom: ([x, z]) => [x, -1, z * k], front: ([z, y]) => [4, y, z * k], rear: ([z, y]) => [-4, y, z * k] }[line.from];
  const along3 = { side: [0, 0, -k], top: [0, -1, 0], bottom: [0, 1, 0], front: [-1, 0, 0], rear: [1, 0, 0] }[line.from];
  const points = line.points.map(place).map((p) => p.map((v) => +v.toFixed(5)));
  return { path: points, closed: !!line.closed, along: along3, through: !!line.through };
}
