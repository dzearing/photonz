// Every piece of the sports car as model_solid steps, in the order a viewer
// watches it built: chassis, suspension and brakes, engine, wheels, interior,
// body, glass, lights. Each piece carries its look (what it is made of when
// finished) and how it arrives (where from), read by Scripts/sports-car-reel.mjs.
//
// Sizes are metres (Scripts/sports-car/geometry.mjs has the axes).

import { CAR, flatRing } from "./geometry.mjs";
import { shellHalf, ring, shellStations, stationsBy, domeHalf, spline, SHELL_CREASES, CANOPY, COVER } from "./shell.mjs";

// What each piece is made of when the car is finished (the materials wash).
export const LOOKS = {
  paint: { material: "glossy-plastic", color: "#3A0205" },
  carbon: { material: "glossy-plastic", color: "#121315" },
  satinBlack: { material: "anodized-aluminum", color: "#161719" },
  chrome: { material: "polished-steel" },
  alloy: { material: "brushed-aluminum" },
  wheel: { material: "anodized-aluminum", color: "#2B2D31" },
  // rubber renders grey when dark (its subsurface is mixed toward white), so
  // the tyres wear black gloss until that is fixed: see the audit's gaps
  rubber: { material: "glossy-plastic", color: "#0A0A0B" },
  glass: { material: "clear-glass", color: "#1A1F24" },
  lens: { material: "clear-glass", color: "#EEF2F6" },
  caliper: { material: "glossy-plastic", color: "#B08A10" },
  disc: { material: "ceramic", color: "#3B3C3F" },
  exhaust: { material: "polished-steel" },
  tip: { material: "polished-steel" },
  cabin: { material: "fabric", color: "#1C1C1E" },
  insert: { material: "velvet", color: "#5A0A0E" },
  dash: { material: "soft-touch-plastic", color: "#1E1F22" },
  spring: { material: "glossy-plastic", color: "#B08A10" },
  drl: { material: "frosted-glass", color: "#F4F7FF" },
  tail: { material: "glossy-plastic", color: "#8E0A10" },
  engine: { material: "brushed-aluminum" },
  camCover: { material: "glossy-plastic", color: "#3A0205" },
  heat: { material: "gold" },
};

const pieces = [];
/** One piece: `steps` make it (in its own part), `arrange` may copy it. */
function piece(name, group, look, from, steps, arrange) {
  pieces.push({ name, group, look, from, steps, arrange });
}

// ---- shapes as steps ---------------------------------------------------

/** A box from corner a to corner b. */
function box(a, b, soften) {
  const [x0, y0, z0] = a, [x1, y1, z1] = b;
  const steps = [
    { draw: "rectangle", on: "ground", center: [(x0 + x1) / 2, 0, (z0 + z1) / 2], width: Math.abs(x1 - x0), height: Math.abs(z1 - z0) },
    { pushPull: "last", distance: Math.abs(y1 - y0) },
  ];
  if (Math.min(y0, y1) > 0) steps.push({ move: "last", by: [0, Math.min(y0, y1), 0], whole: true });
  if (soften) steps.push({ soften: "all", size: soften });
  return steps;
}

/** A solid swept along x from x0 to x1 (x1 > x0) with a section of [z, y] points. */
const prismX = (zy, x0, x1) => [{ followPath: { profile: zy.map(([z, y]) => [z, y]), path: [[x0, 0, 0], [x1, 0, 0]] } }];
/** A solid swept along z from z0 to z1 (z1 > z0) with a section of [x, y] points. */
const prismZ = (xy, z0, z1) => [{ followPath: { profile: xy.map(([x, y]) => [-x, y]), path: [[0, 0, z0], [0, 0, z1]] } }];
/** A polygon of n sides round (0, 0): a tube's section. A true circle is cut
 *  into 96 sides at the renderer's standard detail, and a model past 400,000
 *  triangles is thinned with holes in it, so thin tubes use 8 to 16 sides. */
export const ngon = (r, n) => Array.from({ length: n }, (_, i) => [r * Math.cos((i + 0.5) * 2 * Math.PI / n), r * Math.sin((i + 0.5) * 2 * Math.PI / n)]);
/** A round tube along a path. */
const tube = (path, r, extra = {}, sides = 12) => [{ followPath: { profile: r > 0.05 ? { circle: { radius: r } } : ngon(r, sides), path, ...extra } }];
/** A solid of revolution round an upright axis through c: profile [out from r, up]. */
const lathe = (c, r, profile) => [{ followPath: { profile, path: flatRing(c, r), closed: true } }];
/** A cylinder round an upright axis from y0 to y1. */
function cylinderY(cx, cz, r, y0, y1) {
  const steps = [{ draw: "circle", on: "ground", center: [cx, 0, cz], radius: r }, { pushPull: "last", distance: y1 - y0 }];
  if (y0 > 0) steps.push({ move: "last", by: [0, y0, 0], whole: true });
  return steps;
}

const SIDES = [["L", 1], ["R", -1]];
const mz = (s, pts) => pts.map(([x, y, z]) => [x, y, z * s]);

// ---- chassis -----------------------------------------------------------

export function chassis() {
  const G = "Chassis", up = [0, 0.7, 0];
  piece("Floor pan", G, "carbon", up, box([-0.62, 0.10, -0.58], [0.98, 0.135, 0.58]));
  for (const [s, k] of SIDES) piece(`Tub side ${s}`, G, "carbon", [0, 0, 0.6 * k], box([-0.62, 0.135, 0.48 * k], [0.98, 0.42, 0.58 * k], 0.01));
  piece("Front bulkhead", G, "carbon", up, box([0.90, 0.135, -0.48], [0.98, 0.60, 0.48]));
  piece("Firewall", G, "carbon", up, box([-0.62, 0.135, -0.48], [-0.555, 0.86, 0.48]));
  piece("Tunnel", G, "carbon", up, box([-0.555, 0.135, -0.10], [0.90, 0.30, 0.10], 0.02));
  for (const [s, k] of SIDES) piece(`Front rail ${s}`, G, "alloy", [0.6, 0, 0], box([0.98, 0.22, 0.40 * k], [1.66, 0.34, 0.48 * k]));
  piece("Front crossmember", G, "alloy", up, box([1.46, 0.17, -0.40], [1.54, 0.215, 0.40]));
  for (const [s, k] of SIDES) {
    piece(`Rear frame low ${s}`, G, "alloy", [-0.6, 0, 0], tube([[-0.62, 0.16, 0.42 * k], [-2.04, 0.16, 0.42 * k]], 0.02));
    piece(`Rear frame high ${s}`, G, "alloy", [-0.6, 0, 0], tube([[-0.62, 0.62, 0.42 * k], [-1.2, 0.62, 0.42 * k], [-2.04, 0.55, 0.42 * k]], 0.02));
  }
  piece("Rear crossmember", G, "alloy", [-0.35, 0, 0], tube([[-2.04, 0.16, -0.42], [-2.04, 0.55, -0.42], [-2.04, 0.55, 0.42], [-2.04, 0.16, 0.42]], 0.02));
  piece("Roll hoop", G, "alloy", up, tube([[-0.53, 0.14, -0.43], [-0.53, 0.90, -0.40], { curve: [[-0.53, 1.0, -0.33], [-0.53, 1.0, 0.33], [-0.53, 0.90, 0.40]] }, [-0.53, 0.14, 0.43]], 0.022));
}

// ---- suspension, steering and brakes ------------------------------------

function corner(label, X, k, front) {
  const G = `Suspension ${label}`, out = [0, 0, 0.5 * k], z = (v) => v * k;
  const inner = front ? 0.36 : 0.47, upperInner = front ? 0.40 : 0.47, spread = front ? 0.20 : 0.22;
  piece(`Upright ${label}`, G, "alloy", out, box([X - 0.05, 0.20, z(0.66)], [X + 0.05, 0.52, z(0.74)], 0.012));
  piece(`Lower arm ${label}`, G, "satinBlack", out, tube([[X + spread, 0.20, z(inner)], [X, 0.195, z(0.68)], [X - spread, 0.20, z(inner)]], 0.016));
  piece(`Upper arm ${label}`, G, "satinBlack", out, tube([[X + 0.16, 0.50, z(upperInner)], [X, 0.50, z(0.665)], [X - 0.16, 0.50, z(upperInner)]], 0.014));
  // the coilover: front between the arms, rear behind the drive shaft
  const cx = front ? X : X - 0.11, cz = front ? 0.52 : 0.63;
  const top = front ? 0.57 : 0.60;
  piece(`Damper ${label}`, G, "alloy", [0, 0.6, 0], cylinderY(cx, z(cz), 0.024, 0.215, 0.46));
  piece(`Damper rod ${label}`, G, "chrome", [0, 0.6, 0], cylinderY(cx, z(cz), 0.009, 0.46, top));
  piece(`Spring ${label}`, G, "spring", [0, 0.6, 0], tube({ helix: { center: [cx, 0.25, z(cz)], radius: 0.046, rise: top - 0.29, turns: 6 } }, 0.0075, {}, 8));
}

function brake(label, X, k) {
  const G = `Brakes ${label}`;
  const at = (made) => made; // built flat at the origin, stood up by arrange
  const arrangeWheel = (name) => [
    { do: "rotate", part: name, center: [0, 0, 0], angle: 90 * k, axis: [1, 0, 0] },
    { do: "move", part: name, by: [X, CAR.wheelR, k * (X > 0 ? CAR.frontTrack : CAR.rearTrack)] },
  ];
  piece(`Disc ${label}`, G, "disc", [0, 0, 0.5 * k], at(lathe([0, 0, 0], 0.145, [[-0.045, -0.045], [0.045, -0.045], [0.045, -0.013], [-0.045, -0.013]])), arrangeWheel(`Disc ${label}`));
  piece(`Disc hat ${label}`, G, "alloy", [0, 0, 0.5 * k], lathe([0, 0, 0], 0.07, [[-0.03, -0.013], [0.03, -0.013], [0.03, 0.0], [-0.03, 0.0]]), arrangeWheel(`Disc hat ${label}`));
  // the caliper straddles the disc on an arc near the top and toward the back
  const a0 = (k > 0 ? 200 : 290) * Math.PI / 180, a1 = (k > 0 ? 260 : 350) * Math.PI / 180, am = (a0 + a1) / 2, rp = 0.18;
  const P = (a) => [rp * Math.sin(a), 0, rp * Math.cos(a)];
  // fitted from above and behind, the way it slides over a real disc
  piece(`Caliper ${label}`, G, "caliper", k > 0 ? [-0.25, 0.21, 0] : [-0.2, 0.25, 0], [{ followPath: {
    profile: [[-0.03, -0.07], [0.035, -0.07], [0.035, 0.012], [-0.03, 0.012], [-0.03, -0.006], [0.015, -0.006], [0.015, -0.052], [-0.03, -0.052]],
    path: [P(a0), { arc: [P(am), P(a1)] }] } }], arrangeWheel(`Caliper ${label}`));
}

export function suspension() {
  for (const [s, k] of SIDES) {
    corner(`F${s}`, CAR.frontAxle, k, true);
    brake(`F${s}`, CAR.frontAxle, k);
  }
  piece("Steering rack", "Steering", "alloy", [0, 0.6, 0], tube([[CAR.frontAxle + 0.12, 0.40, -0.30], [CAR.frontAxle + 0.12, 0.40, 0.30]], 0.026));
  for (const [s, k] of SIDES) piece(`Tie rod F${s}`, "Steering", "chrome", [0, 0, 0.5 * k], tube([[CAR.frontAxle + 0.12, 0.40, 0.30 * k], [CAR.frontAxle + 0.05, 0.40, 0.66 * k]], 0.011));
  const fx = CAR.frontAxle + 0.28;
  piece("Front anti-roll bar", "Steering", "spring", [0, 0.6, 0], tube([[fx - 0.06, 0.30, -0.62], [fx, 0.38, -0.46], [fx, 0.38, 0.46], [fx - 0.06, 0.30, 0.62]], 0.014));
  for (const [s, k] of SIDES) {
    corner(`R${s}`, CAR.rearAxle, k, false);
    brake(`R${s}`, CAR.rearAxle, k);
  }
}

// ---- engine and drivetrain ----------------------------------------------

export function engine() {
  const G = "Engine", drop = [0, 1.1, 0];
  piece("Sump", G, "alloy", drop, box([-1.35, 0.14, -0.16], [-0.75, 0.24, 0.16], 0.015));
  piece("Engine block", G, "engine", drop, box([-1.38, 0.24, -0.20], [-0.72, 0.44, 0.20], 0.015));
  const d = [Math.SQRT1_2, Math.SQRT1_2], p = [Math.SQRT1_2, -Math.SQRT1_2];
  for (const [s, k] of SIDES) {
    const B = [0.12, 0.50];
    const at = (u, v) => [k * (B[0] + d[0] * u + p[0] * v), B[1] + d[1] * u + p[1] * v];
    const head = [at(0, 0.08), at(0.20, 0.08), at(0.20, -0.08), at(0, -0.08)];
    const cover = [at(0.20, 0.07), at(0.255, 0.065), at(0.255, -0.065), at(0.20, -0.07)];
    const order = (pts) => (k > 0 ? pts : [...pts].reverse());
    piece(`Cylinder head ${s}`, G, "engine", [0, 0.6, 0.5 * k], prismX(order(head), -1.36, -0.74));
    piece(`Cam cover ${s}`, G, "camCover", [0, 0.6, 0.5 * k], prismX(order(cover), -1.33, -0.77));
    // a row of four coil packs on each cam cover, made once and copied
    const c = at(0.255, 0);
    piece(`Coil pack ${s} 1`, G, "dash", [0, 0.5, 0], box([-0.86, c[1] - 0.01, c[0] - 0.025], [-0.82, c[1] + 0.035, c[0] + 0.025]), [{ do: "copy", part: `Coil pack ${s} 1`, by: [-0.14, 0, 0], copies: 3 }]);
  }
  piece("Intake plenum", G, "carbon", drop, box([-1.32, 0.56, -0.06], [-0.78, 0.66, 0.06], 0.02));
  const trumpet = [[-0.004, 0], [0.004, 0], [0.004, 0.08], { curve: [[0.004, 0.12], [0.012, 0.135], [0.018, 0.14]] }, [0.012, 0.14], { curve: [[0.007, 0.135], [-0.002, 0.12], [-0.002, 0.08]] }, [-0.002, 0.004], [-0.004, 0.004]];
  for (let i = 0; i < 8; i++) {
    const x = -0.85 - 0.065 * i, zz = i % 2 ? -0.045 : 0.045;
    piece(`Intake trumpet ${i + 1}`, G, "chrome", [0, 0.6, 0], lathe([x, 0.66, zz], 0.024, trumpet));
  }
  for (const [s, k] of SIDES) {
    for (let i = 0; i < 4; i++) {
      const x = -0.82 - 0.14 * i, lane = 0.17 + 0.04 * i;
      piece(`Header ${s}${i + 1}`, `Exhaust`, "exhaust", [0, 0.4, 0.4 * k], tube([
        [x, 0.50, 0.255 * k], { curve: [[x, 0.46, 0.33 * k], [x, 0.44, 0.36 * k], [x - 0.02, 0.40, 0.36 * k]] },
        [x - 0.02, lane + 0.05, 0.36 * k], { curve: [[x - 0.02, lane, 0.36 * k], [x - 0.04, lane, 0.36 * k], [x - 0.08, lane, 0.36 * k]] },
        [-1.42, lane, 0.36 * k]], 0.018));
    }
    piece(`Collector ${s}`, "Exhaust", "exhaust", [-0.35, 0, 0], tube([[-1.40, 0.23, 0.36 * k], [-1.62, 0.23, 0.36 * k]], 0.068));
    piece(`Exhaust pipe ${s}`, "Exhaust", "exhaust", [0, 0.6, 0], tube([[-1.62, 0.23, 0.36 * k], { curve: [[-1.70, 0.23, 0.36 * k], [-1.74, 0.30, 0.34 * k], [-1.83, 0.31, 0.30 * k]] }], 0.04));
  }
  piece("Muffler", "Exhaust", "exhaust", [0, 0.9, 0], box([-2.0, 0.24, -0.38], [-1.82, 0.44, 0.38], 0.04));
  for (const z of [-0.24, -0.12, 0.12, 0.24]) {
    piece(`Exhaust tip ${z > 0 ? "L" : "R"}${Math.abs(z) > 0.2 ? 2 : 1}`, "Exhaust", "tip", [-0.5, 0, 0], lathe([0, 0, 0], 0.036, [[-0.004, 0], [0.004, 0], [0.004, 0.22], [-0.004, 0.22]]),
      [{ do: "rotate", part: `Exhaust tip ${z > 0 ? "L" : "R"}${Math.abs(z) > 0.2 ? 2 : 1}`, center: [0, 0, 0], angle: 90, axis: [0, 0, 1] },
       { do: "move", part: `Exhaust tip ${z > 0 ? "L" : "R"}${Math.abs(z) > 0.2 ? 2 : 1}`, by: [-2.0, 0.33, z] }]);
  }
  // a gold heat shield over the muffler
  piece("Heat shield", "Exhaust", "heat", [0, 0.5, 0], box([-2.02, 0.45, -0.38], [-1.80, 0.457, 0.38]));
  piece("Clutch housing", "Drivetrain", "alloy", [0, 0.9, 0], tube([[-1.38, 0.33, 0], [-1.47, 0.33, 0]], 0.17));
  piece("Gearbox", "Drivetrain", "alloy", [0, 0.9, 0], box([-1.78, 0.20, -0.16], [-1.47, 0.46, 0.16], 0.03));
  for (const [s, k] of SIDES) piece(`Drive shaft ${s}`, "Drivetrain", "alloy", [0, 0, 0.4 * k], tube([[CAR.rearAxle, 0.345, 0.16 * k], [CAR.rearAxle, 0.345, 0.66 * k]], 0.022));
  piece("Pulley 1", "Engine", "alloy", [0, 0.8, 0], tube([[-0.70, 0.36, 0.08], [-0.66, 0.36, 0.08]], 0.06));
  piece("Pulley 2", "Engine", "alloy", [0, 0.8, 0], tube([[-0.70, 0.30, -0.09], [-0.66, 0.30, -0.09]], 0.045));
}

// ---- wheels --------------------------------------------------------------

export function wheels() {
  const tyre = (w) => [[-0.046, -w + 0.017], [-0.02, -w], { arc: [[0.03, -w - 0.002], [0.043, -w + 0.012]] }, [0.045, w - 0.012], { arc: [[0.03, w + 0.002], [-0.02, w]] }, [-0.046, w - 0.017]];
  for (const [axle, X, track, w] of [["F", CAR.frontAxle, CAR.frontTrack, 0.122], ["R", CAR.rearAxle, CAR.rearTrack, 0.152]]) {
    for (const [s, k] of SIDES) {
      const label = `${axle}${s}`, G = `Wheel ${label}`, from = [0, 0, 0.9 * k];
      const place = [
        { do: "rotate", part: G, center: [0, 0, 0], angle: 90 * k, axis: [1, 0, 0] },
        { do: "move", part: G, by: [X, CAR.wheelR, k * track] },
      ];
      piece(`Tyre ${label}`, G, "rubber", from, lathe([0, 0, 0], 0.30, tyre(w)));
      piece(`Rim ${label}`, G, "wheel", from, lathe([0, 0, 0], 0.24, [[-0.015, -w + 0.012], [0.014, -w + 0.012], [0.014, w - 0.022], [0.022, w - 0.022], [0.022, w - 0.008], [-0.015, w - 0.008]]));
      piece(`Hub ${label}`, G, "wheel", from, cylinderY(0, 0, 0.075, 0.001, w - 0.03));
      piece(`Wheel nut ${label}`, G, "chrome", from, [{ draw: "polygon", on: "air", points: [0, 1, 2, 3, 4, 5].map((i) => [0.038 * Math.cos(i * Math.PI / 3), w - 0.03, 0.038 * Math.sin(i * Math.PI / 3)]) }, { pushPull: "last", distance: 0.03 }]);
      piece(`Spoke ${label} 1`, G, "wheel", from, [
        { draw: "polygon", on: "air", points: [[0.07, w - 0.035, -0.02], [0.232, w - 0.05, -0.013], [0.232, w - 0.05, 0.013], [0.07, w - 0.035, 0.02]] },
        { pushPull: "last", distance: -0.03 }], [{ do: "copy", part: `Spoke ${label} 1`, center: [0, 0, 0], angle: 36, copies: 9 }, ...place]);
    }
  }
}

// ---- interior -------------------------------------------------------------

export function interior() {
  const G = "Interior", drop = [0, 0.9, 0];
  for (const [s, k] of SIDES) {
    const c = 0.27 * k;
    piece(`Seat base ${s}`, G, "cabin", drop, box([-0.42, 0.15, c - 0.19], [0.05, 0.27, c + 0.19], 0.04));
    const back = [[-0.40, 0.26], [-0.31, 0.28], [-0.41, 0.86], [-0.49, 0.86]];
    piece(`Seat back ${s}`, G, "cabin", drop, prismZ(back, c - 0.15, c + 0.15));
    for (const side of [-1, 1]) {
      const z0 = c + side * 0.15;
      piece(`Bolster ${s}${side > 0 ? "a" : "b"}`, G, "insert", drop, prismZ([[-0.40, 0.26], [-0.25, 0.30], [-0.36, 0.74], [-0.46, 0.74]], Math.min(z0, z0 + side * 0.05), Math.max(z0, z0 + side * 0.05)));
    }
  }
  piece("Centre console", G, "carbon", drop, box([-0.30, 0.30, -0.09], [0.38, 0.44, 0.09], 0.02));
  for (let i = 0; i < 3; i++) piece(`Pedal ${i + 1}`, G, "alloy", drop, box([0.72, 0.17, 0.18 + 0.09 * i], [0.745, 0.31, 0.24 + 0.09 * i]));
  piece("Steering column", G, "alloy", drop, tube([[0.21, 0.71, 0.28], [0.31, 0.674, 0.28]], 0.02));
  piece("Dashboard", G, "dash", drop, prismZ([[0.62, 0.55], [0.62, 0.78], [0.40, 0.81], [0.30, 0.74], [0.34, 0.62], [0.45, 0.55]], -0.58, 0.58));
  piece("Instrument binnacle", G, "dash", drop, box([0.30, 0.78, 0.15], [0.42, 0.85, 0.41], 0.02));
  // the steering wheel, made lying flat then stood up facing the driver
  const SW = "Steering wheel";
  const stand = [
    { do: "rotate", part: SW, center: [0, 0, 0], angle: 70, axis: [0, 0, 1] },
    { do: "move", part: SW, by: [0.18, 0.72, 0.28] },
  ];
  piece("Wheel rim", SW, "dash", drop, lathe([0, 0, 0], 0.175, ngon(0.016, 12)));
  piece("Wheel hub", SW, "carbon", drop, cylinderY(0, 0, 0.05, 0.001, 0.04));
  piece("Wheel spoke 1", SW, "alloy", drop, box([-0.012, 0.01, 0.04], [0.012, 0.03, 0.162]));
  piece("Wheel spoke 2", SW, "alloy", drop, box([-0.012, 0.01, -0.162], [0.012, 0.03, -0.04]));
  piece("Wheel spoke 3", SW, "alloy", drop, box([-0.162, 0.01, -0.012], [-0.04, 0.03, 0.012]), stand);
}

// ---- body -------------------------------------------------------------------
//
// The outer body is one smooth shell from nose to tail, made as a cage of
// rings (sports-car/shell.mjs); the engine cover and the glass canopy are two
// more. Everything else on the body (splitter, intakes, diffuser, spoiler,
// mirrors) is a hard part placed on the shell's surface, read from the same
// sections the shell is made through.

/** The shell's top at (x, |z|), along the section's top points. */
export function shellTop(x, z) {
  const half = shellHalf(x).slice(0, 6);
  const az = Math.abs(z);
  for (let i = 0; i < half.length - 1; i++) {
    const [z0, y0] = half[i], [z1, y1] = half[i + 1];
    if (az >= z0 && az <= z1) return y0 + (y1 - y0) * (az - z0) / (z1 - z0);
  }
  return half.at(-1)[1];
}
/** The shell's flank at (x, y): how far out it is, along the side's points. */
export function shellSide(x, y) {
  const side = shellHalf(x).slice(5, 9);
  for (let i = 0; i < side.length - 1; i++) {
    const [z0, y0] = side[i], [z1, y1] = side[i + 1];
    if (y <= y0 && y >= y1) return z0 + (z1 - z0) * (y0 - y) / (y0 - y1);
  }
  return side.at(-1)[0];
}

const cagePiece = (name, group, look, from, xs, halfAt, extra = {}) =>
  pieces.push({ name, group, look, from, cage: { rings: xs.map((x) => [x, ring(halfAt(x))]), ...extra } });

export function body() {
  const G = "Body";
  // the shell closes over the car in place, from a little larger (keyed in the reel)
  cagePiece("Shell", G, "paint", null, shellStations(), shellHalf, { creases: SHELL_CREASES, levels: [1, 2] });
  cagePiece("Engine cover", G, "paint", null, stationsBy(-0.62, -1.78, () => 0.145), (x) => domeHalf(COVER, x), { creases: { last: 0.7 }, levels: [1, 3] });
  for (let i = 0; i < 5; i++) {
    const x = -0.98 - 0.15 * i, y = spline(COVER.roof, x), half = spline(COVER.half, x) - 0.24;
    piece(`Louvre ${i + 1}`, G, "satinBlack", [0, 0.5, 0], box([x - 0.035, y - 0.014, -half], [x + 0.035, y + 0.008, half], 0.006));
  }
  piece("Front splitter", G, "carbon", [0.6, 0, 0], box([1.85, 0.135, -0.60], [2.31, 0.155, 0.60], 0.004));
  piece("Front intake", G, "satinBlack", [0.6, 0, 0], box([2.20, 0.18, -0.46], [2.285, 0.30, 0.46], 0.012));
  piece("Intake blade 1", G, "carbon", [0.6, 0, 0], box([2.28, 0.215, -0.44], [2.292, 0.223, 0.44]), [{ do: "copy", part: "Intake blade 1", by: [0, 0.04, 0], copies: 1 }]);
  piece("Diffuser", G, "carbon", [-0.6, 0, 0], prismZ([[-1.75, 0.125], [-2.22, 0.26], [-2.22, 0.275], [-1.75, 0.14]], -0.80, 0.80));
  piece("Diffuser fin 1", G, "carbon", [-0.6, 0, 0], prismZ([[-1.80, 0.135], [-2.21, 0.26], [-2.21, 0.12], [-1.92, 0.12]], -0.606, -0.594), [{ do: "copy", part: "Diffuser fin 1", by: [0, 0, 0.3], copies: 4 }]);
  piece("Rear grille", G, "satinBlack", [-0.6, 0, 0], box([-2.185, 0.36, -0.74], [-2.10, 0.74, 0.74], 0.012));
  piece("Grille slat 1", G, "carbon", [-0.6, 0, 0], box([-2.20, 0.40, -0.72], [-2.18, 0.412, 0.72]), [{ do: "copy", part: "Grille slat 1", by: [0, 0.055, 0], copies: 5 }]);
  piece("Rear spoiler", G, "carbon", [0, 0.6, 0], prismZ([[-1.90, 0.895], [-2.08, 0.925], [-2.215, 0.955], [-2.215, 0.937], [-2.08, 0.905], [-1.90, 0.880]], -0.84, 0.84));
  for (const [s, k] of SIDES) {
    const zz = (a, b) => [Math.min(a * k, b * k), Math.max(a * k, b * k)];
    // the sill blade under the doors, the intake in the scoop ahead of the rear wheel
    piece(`Sill blade ${s}`, G, "carbon", [0, 0, 0.6 * k], box([-0.92, 0.095, Math.min(0.78 * k, 0.925 * k)], [0.86, 0.17, Math.max(0.78 * k, 0.925 * k)], 0.008));
    const iz = shellSide(-0.6, 0.45);
    piece(`Side intake ${s}`, G, "satinBlack", [0, 0, 0.6 * k], box([-0.92, 0.22, Math.min((iz - 0.07) * k, (iz + 0.012) * k)], [-0.32, 0.62, Math.max((iz - 0.07) * k, (iz + 0.012) * k)], 0.014));
    piece(`Intake strake ${s} 1`, G, "carbon", [0, 0, 0.6 * k], box([-0.90, 0.30, Math.min((iz - 0.01) * k, (iz + 0.022) * k)], [-0.34, 0.314, Math.max((iz - 0.01) * k, (iz + 0.022) * k)]), [{ do: "copy", part: `Intake strake ${s} 1`, by: [0, 0.08, 0], copies: 3 }]);
    // the mirror on a slim arm from the top of the door
    const dz = shellTop(0.42, 0.80);
    piece(`Mirror arm ${s}`, G, "carbon", [0, 0, 0.6 * k], prismZ([[0.38, dz - 0.03], [0.46, dz - 0.03], [0.45, dz + 0.07], [0.41, dz + 0.07]], ...zz(0.78, 0.93)));
    piece(`Mirror ${s}`, G, "paint", [0, 0, 0.6 * k], box([0.34, dz + 0.05, Math.min(0.93 * k, 1.07 * k)], [0.50, dz + 0.14, Math.max(0.93 * k, 1.07 * k)], 0.035));
    piece(`Mirror glass ${s}`, G, "chrome", [0, 0, 0.6 * k], box([0.335, dz + 0.065, Math.min(0.93 * k, 1.05 * k)], [0.342, dz + 0.125, Math.max(0.93 * k, 1.05 * k)]));
  }
}

// ---- glass and lights ---------------------------------------------------------

export function glass() {
  cagePiece("Canopy", "Glass", "glass", null, stationsBy(0.82, -0.62, () => 0.12), (x) => domeHalf(CANOPY, x), { levels: [1, 3] });
}

export function lights() {
  const G = "Lights";
  for (const [s, k] of SIDES) {
    // a slim blade along the top of each front corner, following the nose's taper
    const a = [1.97, 0.81], b = [2.19, 0.62];
    const at = ([x, z], lift) => [x, shellTop(x, z) + lift, z * k];
    const lamp = (lift, w, t) => [{ followPath: { profile: [[-w, 0], [w, 0], [w * 0.8, t], [-w * 0.8, t]], path: [at(a, lift), at(b, lift)] } }];
    piece(`Headlamp ${s}`, G, "satinBlack", [0, 0.3, 0], lamp(-0.012, 0.05, 0.024));
    piece(`Daytime light ${s}`, G, "drl", [0, 0.3, 0], lamp(0.008, 0.042, 0.007));
    piece(`Headlamp lens ${s}`, G, "lens", [0, 0.3, 0], lamp(0.004, 0.046, 0.018));
  }
  piece("Tail light", G, "tail", [-0.5, 0, 0], box([-2.20, 0.765, -0.80], [-2.16, 0.792, 0.80], 0.006));
  piece("Tail lens", G, "lens", [-0.5, 0, 0], box([-2.207, 0.76, -0.81], [-2.20, 0.797, 0.81]));
}

/** Every piece, in build order. */
export function allPieces(only) {
  pieces.length = 0;
  const groups = { chassis, suspension, engine, wheels, interior, body, glass, lights };
  for (const [name, make] of Object.entries(groups)) if (!only || only.includes(name)) {
    const before = pieces.length;
    make();
    for (let i = before; i < pieces.length; i++) pieces[i].stage = name;
  }
  return pieces;
}
