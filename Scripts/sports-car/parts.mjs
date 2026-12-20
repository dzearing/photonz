// Every piece of the sports car as model_solid steps, in the order a viewer
// watches it built: chassis, suspension and brakes, engine, wheels, interior,
// body, glass, lights. Each piece carries its look (what it is made of when
// finished) and how it arrives (where from), read by Scripts/sports-car-reel.mjs.
//
// Sizes are metres (Scripts/sports-car/geometry.mjs has the axes).

import { CAR, flatRing } from "./geometry.mjs";
import { loop, seat, dash, console_, mirror, spoke, pod, plate, sill } from "./shapes.mjs";
import { PANELS, LINES } from "./panels.mjs";
import { hit, topOf, noseOf, tailOf } from "./surface.mjs";

// What each piece is made of when the car is finished (the materials wash).
export const LOOKS = {
  paint: { material: "car-paint", color: "#8C0710", finish: { color: "#8C0710", flake: 0.35, gloss: 1 } },
  carbon: { material: "carbon-fiber", finish: { weave: 0.004 } },
  satinBlack: { material: "anodized-aluminum", color: "#1B1C1F" },
  black: { material: "soft-touch-plastic", color: "#101113" },
  chrome: { material: "chrome" },
  alloy: { material: "brushed-aluminum" },
  wheel: { material: "anodized-aluminum", color: "#83868C" },
  barrel: { material: "anodized-aluminum", color: "#26272A" },
  rubber: { material: "rubber", color: "#101112" },
  glass: { material: "tinted-glass", finish: { tint: 0.3 } },
  sideGlass: { material: "tinted-glass", finish: { tint: 0.5 } },
  lens: { material: "clear-glass", color: "#EEF2F6" },
  caliper: { material: "glossy-plastic", color: "#F2B705" },
  disc: { material: "brushed-aluminum" },
  exhaust: { material: "polished-steel" },
  tip: { material: "chrome" },
  leather: { material: "soft-touch-plastic", color: "#B0622C" },
  insert: { material: "fabric", color: "#1D1D20" },
  dash: { material: "fabric", color: "#1A1B1E" },
  spring: { material: "glossy-plastic", color: "#F2B705" },
  drl: { material: "light", color: "#EAF2FF", finish: { color: "#EAF2FF", brightness: 5 } },
  lamp: { material: "light", color: "#F4F7FF", finish: { color: "#F4F7FF", brightness: 12, beam: 1 } },
  screen: { material: "light", color: "#7FB4FF", finish: { color: "#7FB4FF", brightness: 1.2 } },
  tail: { material: "light", color: "#FF1408", finish: { color: "#FF1408", brightness: 3 } },
  engine: { material: "brushed-aluminum" },
  camCover: { material: "glossy-plastic", color: "#B01018" },
  heat: { material: "gold" },
  carpet: { material: "fabric", color: "#2F3136" },
  bay: { material: "soft-touch-plastic", color: "#26282C" },
  screenWash: { material: "glossy-plastic", color: "#2F6FD0" },
};

const pieces = [];
/** One piece: `steps` make it (in its own part), `arrange` may copy it. */
function piece(name, group, look, from, steps, arrange) {
  pieces.push({ name, group, look, from, steps, arrange });
}
/** One smooth piece from rings (shapes.mjs). */
function body3(name, group, look, from, rings, arrange, extra = {}) {
  pieces.push({ name, group, look, from, rings, arrange, ...extra });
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

// +z is the car's right
const SIDES = [["R", 1], ["L", -1]];
const mz = (s, pts) => pts.map(([x, y, z]) => [x, y, z * s]);

// ---- chassis -----------------------------------------------------------

export function chassis() {
  const G = "Chassis", up = [0, 0.7, 0];
  piece("Floor pan", G, "carbon", up, box([-0.62, 0.10, -0.58], [0.98, 0.135, 0.58]));
  for (const [s, k] of SIDES) body3(`Tub side ${s}`, G, "carbon", [0, 0, 0.6 * k], sill(0.53 * k));
  body3("Front bulkhead", G, "carbon", up, plate(0.91, 0.98, [0.37, 0], 0.50, 0.235));
  body3("Firewall", G, "carbon", up, plate(-0.62, -0.57, [0.50, 0], 0.50, 0.365));
  piece("Tunnel", G, "carbon", up, box([-0.555, 0.135, -0.10], [0.90, 0.30, 0.10], 0.02));
  for (const [s, k] of SIDES) piece(`Front rail ${s}`, G, "alloy", [0.6, 0, 0], box([0.98, 0.22, 0.40 * k], [1.66, 0.34, 0.48 * k], 0.014));
  piece("Front crossmember", G, "alloy", up, box([1.46, 0.17, -0.40], [1.54, 0.215, 0.40], 0.012));
  for (const [s, k] of SIDES) {
    piece(`Rear frame low ${s}`, G, "alloy", [-0.6, 0, 0], tube([[-0.62, 0.17, 0.42 * k], [-1.45, 0.22, 0.42 * k], [-2.04, 0.38, 0.42 * k]], 0.02));
    piece(`Rear frame high ${s}`, G, "alloy", [-0.6, 0, 0], tube([[-0.62, 0.62, 0.42 * k], [-1.2, 0.62, 0.42 * k], [-2.04, 0.55, 0.42 * k]], 0.02));
  }
  piece("Rear crossmember", G, "alloy", [-0.35, 0, 0], tube([[-2.04, 0.38, -0.42], [-2.04, 0.55, -0.42], [-2.04, 0.55, 0.42], [-2.04, 0.38, 0.42]], 0.02));
  for (const [s, k] of SIDES) {
    body3(`Radiator ${s}`, G, "satinBlack", [0.6, 0, 0], [[0, .85], [.12, 1], [.88, 1], [1, .85]].map(([t, q]) => [0, 1, 2, 3, 4, 5, 6, 7].map((j) => { const a = j * Math.PI / 4, c = (v) => Math.sign(v) * Math.abs(v) ** 0.4; return [+(1.93 - 0.05 * t).toFixed(4), +(0.31 + 0.115 * q * c(Math.cos(a))).toFixed(4), +(0.50 * k + 0.15 * q * c(Math.sin(a))).toFixed(4)]; })));
    piece(`Crash tube ${s}`, G, "alloy", [0.6, 0, 0], tube([[1.66, 0.28, 0.44 * k], [1.98, 0.28, 0.40 * k]], 0.026));
  }
  piece("Crash beam", G, "alloy", [0.6, 0, 0], tube([[1.95, 0.28, -0.50], { curve: [[2.06, 0.28, -0.25], [2.06, 0.28, 0.25], [1.95, 0.28, 0.50]] }], 0.024));
  piece("Roll hoop", G, "alloy", up, tube([[-0.53, 0.14, -0.43], [-0.53, 0.90, -0.40], { curve: [[-0.53, 1.0, -0.33], [-0.53, 1.0, 0.33], [-0.53, 0.90, 0.40]] }, [-0.53, 0.14, 0.43]], 0.022));
}

// ---- suspension, steering and brakes ------------------------------------

function corner(label, X, k, front) {
  const G = `Suspension ${label}`, out = [0, 0, 0.5 * k], z = (v) => v * k;
  const inner = front ? 0.36 : 0.47, upperInner = front ? 0.40 : 0.47, spread = front ? 0.20 : 0.22;
  body3(`Upright ${label}`, G, "alloy", out, [[.530, .020, .016], [.520, .030, .024], [.47, .028, .024], [.41, .055, .034], [.345, .066, .040], [.28, .055, .034], [.225, .030, .024], [.185, .034, .026], [.175, .022, .018]]
    .map(([y, a, b]) => loop([X, y, z(0.70)], [1, 0, 0], [0, 0, 1], a, b, 12, 2.6)));
  piece(`Lower arm ${label}`, G, "satinBlack", out, tube([[X + spread, 0.20, z(inner)], [X, 0.195, z(0.68)], [X - spread, 0.20, z(inner)]], 0.016));
  piece(`Upper arm ${label}`, G, "satinBlack", out, tube([[X + 0.16, 0.50, z(upperInner)], [X, 0.50, z(0.665)], [X - 0.16, 0.50, z(upperInner)]], 0.014));
  // the coilover: front between the arms, rear behind the drive shaft
  const cx = front ? X : X - 0.11, cz = front ? 0.50 : 0.61;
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

/** A part of one bank of the V, along the engine: rings [x, half width across
 *  the bank, half depth along it, squareness] round the place (u along the
 *  bank, v across it), leaning out to side `k`. */
const bank = (k, u, v, rings) => {
  const r = Math.SQRT1_2, c = [0.50 + r * u - r * v, k * (0.12 + r * u + r * v)];
  return rings.map(([x, a, b, power = 4]) => loop([x, c[0], c[1]], [0, -k * r, r], [0, r, k * r], a, b, 12, power));
};

export function engine() {
  const G = "Engine", drop = [0, 1.1, 0];
  body3("Sump", G, "alloy", drop, [[-0.755, .12, .030], [-0.775, .145, .042], [-0.96, .150, .046], [-1.02, .165, .062], [-1.30, .165, .062], [-1.335, .150, .052], [-1.35, .12, .036]]
    .map(([x, a, b]) => loop([x, 0.245 - b, 0], [0, 0, 1], [0, 1, 0], a, b, 12, 4)));
  for (let i = 0; i < 7; i++) if (i === 0) piece("Sump fin 1", G, "alloy", drop, tube([[-1.05, 0.135, -0.12], { curve: [[-1.05, 0.112, -0.08], [-1.05, 0.112, 0.08], [-1.05, 0.135, 0.12]] }], 0.006, {}, 8), [{ do: "copy", part: "Sump fin 1", by: [-0.038, 0, 0], copies: 6 }]);
  // the block: a cast V, its webs standing proud between the cylinders
  const half = [[0, .505], [.045, .545], [.115, .492], [.182, .425], [.205, .365], [.182, .305], [.172, .250], [0, .236]];
  const section = (x, w) => [...half, ...half.slice(1, -1).reverse().map(([z, y]) => [-z, y])].map(([z, y]) => [x, +y.toFixed(4), +(z * (y < .42 ? w : 1)).toFixed(4)]);
  body3("Engine block", G, "engine", drop, [[-0.722, .90], [-0.735, 1], ...[0, 1, 2, 3, 4].flatMap((i) => { const x = -0.76 - 0.1425 * i; return i < 4 ? [[x, 1.06], [x - .022, 1.06], [x - .042, .90], [x - .10, .90]] : [[x, 1.06]]; }), [-1.365, 1], [-1.378, .90]].map(([x, w]) => section(x, w)));
  for (const [s, k] of SIDES) {
    const r = Math.SQRT1_2, at = (u, v) => [0.50 + r * u - r * v, k * (0.12 + r * u + r * v)], out = [0, 0.6, 0.5 * k];
    // a head that swells round each cylinder, and a crowned cover over the cams
    body3(`Cylinder head ${s}`, G, "engine", out, bank(k, 0.10, 0, [[-0.742, .070, .085], [-0.752, .080, .100], ...[0, 1, 2, 3].flatMap((i) => { const x = -0.80 - 0.14 * i; return [[x + .028, .084, .104], [x - .028, .084, .104], ...(i < 3 ? [[x - .052, .072, .100], [x - .088, .072, .100]] : [])]; }), [-1.348, .080, .100], [-1.358, .070, .085]]));
    body3(`Cam cover ${s}`, G, "camCover", out, bank(k, 0.222, 0, [[-0.762, .055, .022, 3], [-0.772, .070, .034, 3], ...Array.from({ length: 13 }, (_, i) => [-0.80 - 0.0417 * i, .074, i % 2 ? .0355 : .042, 3]), [-1.328, .070, .034, 3], [-1.338, .055, .022, 3]]));
    // round coils in a row along the crown, and the loom that feeds them
    const [cy, cz] = at(0.252, 0), coil = `Coil ${s} 1`;
    piece(coil, G, "dash", [0, 0.5, 0], lathe([0, 0, 0], 0.014, [[-0.0135, 0], [0.010, 0], [0.010, 0.012], [0.005, 0.016], [0.005, 0.030], { arc: [[0.002, 0.036], [-0.004, 0.038]] }, [-0.0135, 0.038]]),
      [{ do: "rotate", part: coil, center: [0, 0, 0], angle: 45 * k, axis: [1, 0, 0] }, { do: "move", part: coil, by: [-0.842, +cy.toFixed(4), +cz.toFixed(4)] }, { do: "copy", part: coil, by: [-0.14, 0, 0], copies: 3 }]);
    const [ly, lz] = at(0.280, -0.024);
    piece(`Coil loom ${s}`, G, "dash", [0, 0.5, 0], tube([[-0.80, ly, lz], [-1.30, ly, lz], { curve: [[-1.34, ly, lz], [-1.36, ly - 0.03, lz * 0.9], [-1.37, ly - 0.10, lz * 0.8]] }], 0.007, {}, 8));
    // the cam drives behind round caps at the front of each bank
    const [hy, hz] = at(0.20, 0.034), [iy, iz] = at(0.20, -0.034), cap = `Cam cap ${s}1`;
    piece(cap, G, "alloy", out, tube([[-0.745, hy, hz], [-0.728, hy, hz]], 0.028, {}, 20), [{ do: "copy", part: cap, by: [0, +(iy - hy).toFixed(4), +(iz - hz).toFixed(4)], copies: 1 }]);
    // fuel rail and its injectors, in the valley
    piece(`Fuel rail ${s}`, G, "chrome", [0, 0.5, 0], tube([[-0.80, 0.668, 0.118 * k], [-1.31, 0.668, 0.118 * k]], 0.009));
    const inj = `Injector ${s} 1`;
    piece(inj, G, "spring", [0, 0.5, 0], tube([[-0.85, 0.668, 0.116 * k], [-0.85, 0.615, 0.078 * k]], 0.0075, {}, 8), [{ do: "copy", part: inj, by: [-0.14, 0, 0], copies: 3 }]);
  }
  body3("Intake plenum", G, "carbon", drop, [[-0.765, .045, .034], [-0.785, .066, .050], ...[0, 1, 2, 3].flatMap((i) => { const x = -0.8825 - 0.13 * i; return [[x + .036, .080, .057], [x - .036, .080, .057], ...(i < 3 ? [[x - .065, .070, .051]] : [])]; }), [-1.325, .066, .050], [-1.345, .045, .034]]
    .map(([x, a, b]) => loop([x, 0.605, 0], [0, 0, 1], [0, 1, 0], a, b, 12, 3.4)));
  const trumpet = [[-0.004, 0], [0.004, 0], [0.004, 0.08], { curve: [[0.004, 0.12], [0.012, 0.135], [0.018, 0.14]] }, [0.012, 0.14], { curve: [[0.007, 0.135], [-0.002, 0.12], [-0.002, 0.08]] }, [-0.002, 0.004], [-0.004, 0.004]];
  for (let i = 0; i < 8; i++) {
    const x = -0.85 - 0.065 * i, zz = i % 2 ? -0.040 : 0.040;
    piece(`Intake trumpet ${i + 1}`, G, "chrome", [0, 0.6, 0], lathe([x, 0.654, zz], 0.024, trumpet));
  }
  piece("Oil filler cap", G, "dash", [0, 0.5, 0], lathe([0, 0, 0], 0.014, [[-0.0135, 0], [0.008, 0], [0.011, 0.004], [0.011, 0.014], { arc: [[0.009, 0.019], [0.003, 0.020]] }, [-0.0135, 0.020]]),
    [{ do: "rotate", part: "Oil filler cap", center: [0, 0, 0], angle: 45, axis: [1, 0, 0] }, { do: "move", part: "Oil filler cap", by: [-0.775 - 0.07 + 0.14 * -3.5 + 0.0, 0.676, 0.296] }]);
  for (const [s, k] of SIDES) {
    for (let i = 0; i < 4; i++) {
      const x = -0.82 - 0.14 * i, lane = 0.17 + 0.04 * i;
      piece(`Header ${s}${i + 1}`, `Exhaust`, "exhaust", [0, 0.4, 0.4 * k], tube([
        [x, 0.51, 0.235 * k], { curve: [[x, 0.46, 0.33 * k], [x, 0.44, 0.36 * k], [x - 0.02, 0.40, 0.36 * k]] },
        [x - 0.02, lane + 0.05, 0.36 * k], { curve: [[x - 0.02, lane, 0.36 * k], [x - 0.04, lane, 0.36 * k], [x - 0.08, lane, 0.36 * k]] },
        [-1.42, lane, 0.36 * k]], 0.018));
    }
    piece(`Collector ${s}`, "Exhaust", "exhaust", [-0.35, 0, 0], lathe([0, 0, 0], 0.03, [[-0.029, 0], [0.040, 0], { curve: [[0.040, 0.10], [0.012, 0.14], [0.012, 0.22]] }, [-0.029, 0.22]]),
      [{ do: "rotate", part: `Collector ${s}`, center: [0, 0, 0], angle: 90, axis: [0, 0, 1] }, { do: "move", part: `Collector ${s}`, by: [-1.40, 0.23, 0.36 * k] }]);
    piece(`Exhaust pipe ${s}`, "Exhaust", "exhaust", [0, 0.6, 0], tube([[-1.61, 0.23, 0.36 * k], { curve: [[-1.70, 0.23, 0.36 * k], [-1.74, 0.40, 0.34 * k], [-1.84, 0.42, 0.30 * k]] }], 0.04));
  }
  body3("Muffler", "Exhaust", "exhaust", [0, 0.9, 0], pod(-2.02, -1.82, [0.44, 0], 0.38, 0.095, 5));
  for (const z of [-0.24, -0.12, 0.12, 0.24]) {
    piece(`Exhaust tip ${z > 0 ? "R" : "L"}${Math.abs(z) > 0.2 ? 2 : 1}`, "Exhaust", "tip", [-0.5, 0, 0], lathe([0, 0, 0], 0.036, [[-0.004, 0], [0.004, 0], [0.004, 0.16], [-0.004, 0.16]]),
      [{ do: "rotate", part: `Exhaust tip ${z > 0 ? "R" : "L"}${Math.abs(z) > 0.2 ? 2 : 1}`, center: [0, 0, 0], angle: 90, axis: [0, 0, 1] },
       { do: "move", part: `Exhaust tip ${z > 0 ? "R" : "L"}${Math.abs(z) > 0.2 ? 2 : 1}`, by: [-1.99, 0.472, z] }]);
  }
  // a gold heat shield curved over the muffler, beaded across
  const over = (r, up) => Array.from({ length: 11 }, (_, i) => { const a = (20 + 14 * i) * Math.PI / 180; return [+(-1.92 + 0.118 * r * Math.cos(a)).toFixed(4), +(0.452 + 0.104 * r * Math.sin(a) + up + (i % 2 ? 0.003 : 0)).toFixed(4)]; });
  piece("Heat shield", "Exhaust", "heat", [0, 0.5, 0], prismZ([...over(1, 0.004), ...over(1, 0).reverse()], -0.36, 0.36));
  piece("Clutch housing", "Drivetrain", "alloy", [0, 0.9, 0], tube([[-1.375, 0.33, 0], [-1.40, 0.33, 0]], 0.185));
  body3("Gearbox", "Drivetrain", "alloy", [0, 0.9, 0], [[-1.398, .170, .170, 2], [-1.42, .170, .170, 2], [-1.47, .140, .146, 2.4], ...[0, 1, 2, 3].flatMap((i) => { const x = -1.50 - 0.058 * i, w = 1 - 0.05 * i; return [[x, .144 * w, .146 * w, 3], [x - .012, .144 * w, .146 * w, 3], [x - .022, .126 * w, .130 * w, 3], [x - .046, .126 * w, .130 * w, 3]]; }), [-1.745, .112, .112, 2.6], [-1.775, .085, .085, 2.2], [-1.782, .060, .060, 2]]
    .map(([x, a, b, power]) => loop([x, 0.33, 0], [0, 0, 1], [0, 1, 0], a, b, 12, power)));
  for (const [s, k] of SIDES) {
    piece(`Drive shaft ${s}`, "Drivetrain", "alloy", [0, 0, 0.4 * k], tube([[CAR.rearAxle, 0.345, 0.16 * k], [CAR.rearAxle, 0.345, 0.66 * k]], 0.022));
    // the joint's rubber gaiter, in three rolls
    piece(`Shaft gaiter ${s}`, "Drivetrain", "rubber", [0, 0, 0.4 * k], lathe([0, 0, 0], 0.03, [[-0.006, 0], [0.026, 0], { arc: [[0.030, 0.010], [0.020, 0.020]] }, { arc: [[0.023, 0.028], [0.014, 0.036]] }, { arc: [[0.016, 0.043], [0.006, 0.050]] }, [-0.006, 0.050]]),
      [{ do: "rotate", part: `Shaft gaiter ${s}`, center: [0, 0, 0], angle: 90 * k, axis: [1, 0, 0] }, { do: "move", part: `Shaft gaiter ${s}`, by: [CAR.rearAxle, 0.345, 0.225 * k] }]);
  }
  piece("Pulley 1", "Engine", "alloy", [0, 0.8, 0], tube([[-0.70, 0.36, 0.08], [-0.66, 0.36, 0.08]], 0.06));
  piece("Pulley 2", "Engine", "alloy", [0, 0.8, 0], tube([[-0.70, 0.30, -0.09], [-0.66, 0.30, -0.09]], 0.045));
}

// ---- wheels --------------------------------------------------------------

export function wheels() {
  // the tread carries three grooves round it
  const tyre = (w) => [[-0.046, -w + 0.017], [-0.02, -w], { arc: [[0.03, -w - 0.002], [0.043, -w + 0.012]] },
    ...[-0.5, 0, 0.5].flatMap((g) => { const y = g * w; return [[0.045, y - 0.006], [0.038, y - 0.004], [0.038, y + 0.004], [0.045, y + 0.006]]; }),
    [0.045, w - 0.012], { arc: [[0.03, w + 0.002], [-0.02, w]] }, [-0.046, w - 0.017]];
  for (const [axle, X, track, w] of [["F", CAR.frontAxle, CAR.frontTrack, 0.122], ["R", CAR.rearAxle, CAR.rearTrack, 0.152]]) {
    for (const [s, k] of SIDES) {
      const label = `${axle}${s}`, G = `Wheel ${label}`, from = [0, 0, 0.9 * k];
      const place = [
        { do: "rotate", part: G, center: [0, 0, 0], angle: 90 * k, axis: [1, 0, 0] },
        { do: "move", part: G, by: [X, CAR.wheelR, k * track] },
      ];
      piece(`Tyre ${label}`, G, "rubber", from, lathe([0, 0, 0], 0.30, tyre(w)));
      piece(`Rim ${label}`, G, "barrel", from, lathe([0, 0, 0], 0.24, [[-0.010, -w + 0.012], [0.014, -w + 0.012], [0.014, w - 0.030], [0.004, w - 0.030], [0.000, -w + 0.030], [-0.010, -w + 0.030]]));
      piece(`Rim lip ${label}`, G, "wheel", from, lathe([0, 0, 0], 0.25, [[-0.010, w - 0.034], [0.006, w - 0.034], [0.012, w - 0.012], { arc: [[0.009, w - 0.006], [0.004, w - 0.008]] }, [-0.004, w - 0.022], [-0.010, w - 0.026]]));
      piece(`Hub ${label}`, G, "barrel", from, lathe([0, 0, 0], 0.03, [[-0.029, w - 0.10], [0.030, w - 0.10], [0.030, w - 0.045], { arc: [[0.022, w - 0.034], [0.006, w - 0.031]] }, [-0.029, w - 0.031]]));
      piece(`Wheel nut ${label}`, G, "caliper", from, [{ draw: "polygon", on: "air", points: [0, 1, 2, 3, 4, 5].map((i) => [0.026 * Math.cos(i * Math.PI / 3), w - 0.034, 0.026 * Math.sin(i * Math.PI / 3)]) }, { pushPull: "last", distance: 0.022 }]);
      // five pairs of spokes, each pair opening from the hub to the rim
      body3(`Spoke ${label} 1`, G, "wheel", from, spoke(w, 15), [{ do: "copy", part: `Spoke ${label} 1`, center: [0, 0, 0], angle: 72, copies: 4 }]);
      body3(`Spoke ${label} 6`, G, "wheel", from, spoke(w, -15), [{ do: "copy", part: `Spoke ${label} 6`, center: [0, 0, 0], angle: 72, copies: 4 }, ...place]);
    }
  }
}

// ---- interior -------------------------------------------------------------

export function interior() {
  const G = "Interior", drop = [0, 0.9, 0];
  for (const [s, k] of SIDES) {
    const own = k < 0 ? "Driver seat" : "Passenger seat";
    body3(`Seat ${s}`, own, "leather", drop, seat(0.27 * k));
    body3(`Seat insert ${s}`, own, "insert", drop, seat(0.27 * k, { proud: 0.007, wide: 0.46, bolster: 0 }));
  }
  body3("Centre console", G, "dash", drop, console_());
  piece("Gear selector", G, "chrome", drop, cylinderY(0.10, 0, 0.020, 0.40, 0.425));
  for (let i = 0; i < 3; i++) piece(`Pedal ${i + 1}`, G, "alloy", drop, box([0.72, 0.17, -0.24 - 0.09 * i], [0.745, 0.31, -0.18 - 0.09 * i], 0.005));
  piece("Steering column", G, "alloy", drop, tube([[0.21, 0.71, -0.28], [0.34, 0.70, -0.28]], 0.02));
  body3("Dashboard", G, "dash", drop, dash());
  piece("Instrument display", G, "screen", drop, [{ followPath: { profile: [[-0.003, 0.715], [0.003, 0.715], [0.003, 0.79], [-0.003, 0.79]].map(([z, y]) => [z, y]), path: [[0.268, 0, -0.39], { curve: [[0.282, 0, -0.34], [0.282, 0, -0.22], [0.268, 0, -0.17]] }] } }]);
  piece("Centre display", G, "screen", drop, box([0.322, 0.660, -0.085], [0.332, 0.760, 0.085], 0.003));
  // the steering wheel, made lying flat then stood up facing the driver
  const SW = "Steering wheel";
  const stand = [
    { do: "rotate", part: SW, center: [0, 0, 0], angle: 70, axis: [0, 0, 1] },
    { do: "move", part: SW, by: [0.18, 0.72, -0.28] },
  ];
  piece("Wheel rim", SW, "dash", drop, lathe([0, 0, 0], 0.175, ngon(0.016, 12)));
  piece("Wheel hub", SW, "carbon", drop, cylinderY(0, 0, 0.05, 0.001, 0.04));
  piece("Wheel spoke 1", SW, "alloy", drop, box([-0.012, 0.01, 0.04], [0.012, 0.03, 0.162]));
  piece("Wheel spoke 2", SW, "alloy", drop, box([-0.012, 0.01, -0.162], [0.012, 0.03, -0.04]));
  piece("Wheel spoke 3", SW, "alloy", drop, box([-0.162, 0.01, -0.012], [-0.04, 0.03, 0.012]), stand);
}

// ---- body -------------------------------------------------------------------
//
// The outer body is separate panels cut from one smooth skin (panels.mjs,
// fit.mjs): each arrives on its own. Here are the pieces behind and round
// them: ducts with depth, lamps inside their openings, mirrors, splitter.

/** The wall of an opening: from its edge on the skin, in to its floor. */
function duct(name, group, look, from, key, shift, d, sideK, points = 32, inset = 0.011) {
  const line = LINES[key], k = sideK;
  const at = ([a, b]) => d === "top" ? hit([a, 3, b * k], [0, -1, 0]) : d === "side" ? hit([a, b, 3 * k], [0, 0, -k]) : d === "front" ? hit([5, b, a * k], [-1, 0, 0]) : hit([-5, b, a * k], [1, 0, 0]);
  const mid = line.points.reduce((m, p) => [m[0] + p[0] / line.points.length, m[1] + p[1] / line.points.length], [0, 0]);
  const grown = line.points.map(([a, b]) => { const l = Math.hypot(a - mid[0], b - mid[1]); return [a + (a - mid[0]) / l * 0.004, b + (b - mid[1]) / l * 0.004]; });
  const edge = grown.map(at).map((h) => h.at.map((v, i) => +(v - h.facing[i] * inset).toFixed(5)));
  // about two dozen points hold an outline with round corners
  const few = edge.filter((_, i) => i % Math.max(1, Math.round(edge.length / points)) === 0);
  const back = few.map((p) => p.map((v, i) => +(v + shift[i]).toFixed(5)));
  const ring = (pts) => [pts[0], { through: pts.slice(1) }];
  piece(name, group, look, from, [
    { surface: "loft", curves: [{ path: ring(few), closed: true }, { path: ring(back), closed: true }], as: "wall" },
    { thicken: "wall", thickness: 0.002 }]);
}

export function body() {
  for (const [name, p] of Object.entries(PANELS)) pieces.push({ name, group: p.group, look: p.look ?? "paint", panel: p, from: FROM[name.replace(/ [LR]$/, "")]?.(/ L$/.test(name) ? -1 : 1) ?? null });
  for (const [axle, X, wide] of [["F", CAR.frontAxle, 0.74], ["R", CAR.rearAxle, 0.64]]) for (const [s, k] of SIDES) {
    // a wheel house: one shell curved over the tyre from edge to edge. Its
    // outer edge follows the skin 16 mm in from it, its crown the arch, and it
    // rolls down round the tyre's inner side, clear of arms, spring and shaft.
    const front = axle === "F", low = front ? 0.30 : 0.345, inner = front ? 0.630 : 0.672;
    const angles = Array.from({ length: 23 }, (_, i) => (-24 + i * (228 / 22)) * Math.PI / 180);
    const place = (a, r, z) => { const x = X + r * Math.cos(a), y = CAR.wheelR + r * Math.sin(a); return [x, r < 0.39 || a < 0.3 || a > 2.84 ? y : Math.min(y, (topOf(x, z * k) ?? 9) - 0.014), z * k].map((v) => +v.toFixed(4)); };
    const skinZ = angles.map((a) => { const [x, y] = place(a, 0.402, 0); return Math.abs(hit([x, y, 3 * k], [0, 0, -k])?.at[2] ?? 0.90); });
    const edges = [(i) => [0.401, Math.max(0.80, skinZ[i] - 0.016)], (i) => [0.404, (Math.max(0.80, skinZ[i] - 0.016) + inner) / 2 + 0.02], () => [0.396, inner + 0.030], () => [0.374, inner + 0.006], () => [low, inner]];
    piece(`Wheel house ${axle}${s}`, front ? "Front end" : "Rear end", "black", [0, 0.5, 0], [
      { surface: "loft", curves: edges.map((e) => { const pts = angles.map((a, i) => place(a, ...e(i))); return { path: [pts[0], { through: pts.slice(1) }], closed: false }; }), as: "shell" },
      { thicken: "shell", thickness: 0.003 }]);
  }
  // under the bonnet: a trimmed bay with a luggage well sunk in it, and under
  // the engine cover a trimmed frame round the engine, so nothing shows past
  // either but what is meant to
  const down = [0, 0.6, 0];
  duct("Front bay wall", "Front end", "bay", down, "bonnet", [0, -0.047, 0], "top", 1, 48);
  duct("Luggage well", "Front end", "carpet", down, "well", [0, -0.145, 0], "top", 1, 32, 0.052);
  duct("Engine bay wall", "Rear end", "bay", down, "engineBay", [0, -0.30, 0], "top", 1, 32, 0.052);
  for (const [i, z] of [[1, -0.46], [2, 0.46]]) piece(`Filler cap ${i}`, "Front end", i === 1 ? "screenWash" : "spring", down, lathe([1.02, +(topOf(1.02, z) - 0.062).toFixed(4), z], 0.02, [[-0.0195, 0], [0.012, 0], [0.016, 0.004], [0.016, 0.016], { arc: [[0.013, 0.021], [0.006, 0.022]] }, [-0.0195, 0.022]]));
  for (const [s, k] of SIDES) {
    duct(`Side duct ${s}`, "Front end", "black", [0.6, 0, 0], "mouthSide", [-0.09, 0, 0], "front", k);
    duct(`Intake duct ${s}`, "Rear end", "black", [0, 0, 0.6 * k], "intake", [-0.03, 0, -0.10 * k], "side", k);
    for (let i = 0; i < 2; i++) { const y = 0.245 + 0.045 * i; piece(`Side duct blade ${s}${i + 1}`, "Front end", "carbon", [0.6, 0, 0], blade((z) => [noseOf(y, z * k) - 0.030, y, z * k], 0.34, 0.69, 0.004, 0.016)); }
    for (let i = 0; i < 3; i++) { const y = 0.495 + 0.06 * i; piece(`Intake strake ${s}${i + 1}`, "Rear end", "carbon", [0, 0, 0.6 * k], [{ followPath: { profile: [[-0.003, -0.022], [0.003, -0.022], [0.003, 0.022], [-0.003, 0.022]].map(([a, b]) => [b, a]), path: [[-0.64, y, strake(-0.64, y, k)], [-0.90, y + 0.012, strake(-0.90, y, k)]] } }]); }
    // the mirror, a teardrop on a slim blade from the top of the door
    const c = [0.50, 0.868, 0.995 * k], foot = topOf(0.52, 0.83 * k);
    piece(`Mirror arm ${s}`, `Door ${s}`, "carbon", [0, 0, 0.6 * k], [{ followPath: { profile: [[-0.030, -0.006], [0.030, -0.006], [0.030, 0.006], [-0.030, 0.006]], path: [[0.50, foot - 0.006, 0.83 * k], { curve: [[0.50, foot + 0.035, 0.85 * k], [0.505, 0.846, 0.89 * k], [0.505, 0.853, 0.935 * k]] }] } }]);
    body3(`Mirror ${s}`, `Door ${s}`, "paint", [0, 0, 0.6 * k], mirror(c, k));
    piece(`Mirror glass ${s}`, `Door ${s}`, "chrome", [0, 0, 0.6 * k], [{ draw: "polygon", on: "air", points: Array.from({ length: 24 }, (_, i) => { const t = i * Math.PI / 12; return [c[0] - 0.0615, c[1] + 0.039 * Math.cos(t), c[2] + 0.084 * Math.sin(t)]; }) }, { pushPull: "last", distance: 0.004 }]);
  }
  duct("Mouth duct", "Front end", "black", [0.6, 0, 0], "mouth", [-0.10, 0, 0], "front", 1);
  for (let i = 0; i < 2; i++) { const y = 0.245 + 0.045 * i; piece(`Mouth blade ${i + 1}`, "Front end", "carbon", [0.6, 0, 0], blade((z) => [noseOf(y, z) - 0.030, y, z], -0.22, 0.22, 0.004, 0.016)); }
  // the splitter follows the nose, standing a little ahead of it
  const lip = Array.from({ length: 61 }, (_, i) => { const z = -0.78 + 0.026 * i; return [+((noseOf(0.16, z) ?? 2.0) + 0.030 - 0.028 * (Math.abs(z) / 0.78) ** 4).toFixed(4), 0.127, +z.toFixed(4)]; });
  piece("Front splitter", "Front end", "carbon", [0.6, 0, 0], [{ draw: "polygon", on: "air", points: [...lip, [1.80, 0.127, 0.80], [1.80, 0.127, -0.80]] }, { pushPull: "last", distance: -0.012 }]);
  for (let i = 0; i < 4; i++) { const y = 0.648 + 0.028 * i; piece(`Rear grille blade ${i + 1}`, "Rear end", "carbon", [-0.6, 0, 0], blade((z) => [tailOf(y, z) + 0.026, y, z], -0.56, 0.56, 0.004, 0.012)); }
  piece("Rear undertray", "Rear end", "black", [-0.6, 0, 0], prismZ([[-0.62, 0.118], [-1.60, 0.118], [-1.76, 0.165], [-1.76, 0.170], [-1.60, 0.124], [-0.62, 0.124]], -0.62, 0.62));
  duct("Rear grille duct", "Rear end", "black", [-0.6, 0, 0], "rearGrille", [0.06, 0, 0], "rear", 1);
  for (let i = 0; i < 5; i++) { const z = -0.5 + 0.25 * i; piece(`Diffuser fin ${i + 1}`, "Rear end", "black", [-0.6, 0, 0], prismZ([[-1.70, 0.22], [-2.11, 0.325], [-2.14, 0.235], [-1.98, 0.185], [-1.78, 0.175]], z - 0.005, z + 0.005)); }
}

/** A thin blade run across the car through at(z), from z0 to z1. */
function blade(at, z0, z1, thick, deep) {
  const pts = Array.from({ length: 9 }, (_, i) => at(z0 + (z1 - z0) * i / 8).map((v) => +v.toFixed(4)));
  return [{ followPath: { profile: [[-deep, -thick / 2], [deep, -thick / 2], [deep, thick / 2], [-deep, thick / 2]], path: [pts[0], { through: pts.slice(1) }] } }];
}
const strake = (x, y, k) => +((hit([x, y, 3 * k], [0, 0, -k])?.at[2] ?? 0.9 * k) - 0.034 * k).toFixed(4);

// Where each panel comes from, clear of everything already there.
const FROM = {
  "Front bumper": () => [0.8, 0, 0], Bonnet: () => [0.15, 0.8, 0], "Front fender": (k) => [0, 0.05, 0.8 * k], "Door skin": (k) => [0, 0, 0.8 * k], "Door card": (k) => [0, 0, 0.8 * k], "Door handle": (k) => [0, 0, 0.8 * k],
  "Side window": (k) => [0, 0, 0.8 * k], "Window seal": (k) => [0, 0, 0.8 * k], "Front bay trim": () => [0, 0.6, 0], "Luggage floor": () => [0, 0.6, 0], "Engine bay trim": () => [0, 0.6, 0], "Engine glass": () => [0, 0.8, 0], "Side skirt": (k) => [0, 0, 0.8 * k], "Rear quarter": (k) => [0, 0.05, 0.8 * k], "Roof and pillars": () => [0, 0.8, 0], "Engine cover": () => [0, 0.8, 0], "Rear deck": () => [-0.2, 0.8, 0],
  "Tail panel": () => [-0.8, 0, 0], "Rear bumper": () => [-0.8, 0, 0], Diffuser: () => [-0.8, 0, 0], Windscreen: () => [0.2, 0.8, 0], "Headlight cover": () => [0.3, 0.5, 0], "Headlight floor": () => [0.3, 0.5, 0],
  "Tail light": () => [-0.6, 0, 0], "Tail light housing": () => [-0.6, 0, 0], "Exhaust surround": () => [-0.6, 0, 0], "Intake floor": (k) => [0, 0, 0.6 * k], "Side duct floor": () => [0.6, 0, 0], "Mouth floor": () => [0.6, 0, 0], "Rear grille floor": () => [-0.6, 0, 0],
};

// ---- lights -------------------------------------------------------------------

export function lights() {
  for (const [s, k] of SIDES) {
    const G = `Headlight ${s}`, up = [0.3, 0.5, 0];
    duct(`Headlight housing ${s}`, G, "black", up, "lamp", [-0.01, -0.065, 0], "top", k);
    // a blade of light just under the cover, and two lamps in chrome rings
    // looking ahead of the car, a little up and out
    const in3 = (x, z, d) => { const h = hit([x, 3, z * k], [0, -1, 0]); return h.at.map((v, i) => +(v - h.facing[i] * d).toFixed(4)); };
    const run = [[2.015, .640], [1.955, .745], [1.86, .772], [1.76, .786], [1.71, .796]].map(([x, z]) => in3(x, z, 0.020));
    piece(`Daytime light ${s}`, G, "drl", up, [{ followPath: { profile: [[-0.006, -0.003], [0.006, -0.003], [0.006, 0.003], [-0.006, 0.003]], path: [run[0], { through: run.slice(1) }] } }]);
    [[1.945, .683, 1], [1.855, .715, 2]].forEach(([x, z, n]) => {
      const c = in3(x, z, 0.040), stand = (part) => [{ do: "rotate", part, center: [0, 0, 0], angle: -72, axis: [0, 0, 1] }, { do: "rotate", part, center: [0, 0, 0], angle: -4 * k, axis: [0, 1, 0] }, { do: "move", part, by: c }];
      piece(`Lamp ring ${s}${n}`, G, "chrome", up, lathe([0, 0, 0], 0.028, [[-0.003, -0.014], [0.003, -0.014], [0.005, 0.010], [0.001, 0.012]]), stand(`Lamp ring ${s}${n}`));
      piece(`Lamp ${s}${n}`, G, "lamp", up, lathe([0, 0, 0], 0.011, [[-0.0105, -0.010], [0.012, -0.010], { arc: [[0.006, 0.004], [-0.0105, 0.008]] }]), stand(`Lamp ${s}${n}`));
    });
  }
}

/** Groups inside groups, the way a car is assembled. */
export const TREE = { Doors: ["Door L", "Door R"], Headlights: ["Headlight L", "Headlight R"], Seats: ["Driver seat", "Passenger seat"],
  Body: ["Front end", "Headlights", "Doors", "Sides", "Cabin", "Rear end"], Cockpit: ["Interior", "Seats", "Steering wheel"], Wheels: ["Wheel FL", "Wheel FR", "Wheel RL", "Wheel RR"],
  Running: ["Suspension FL", "Suspension FR", "Suspension RL", "Suspension RR", "Brakes FL", "Brakes FR", "Brakes RL", "Brakes RR", "Steering"], Power: ["Engine", "Exhaust", "Drivetrain"] };

/** Every piece, in build order. */
export function allPieces(only) {
  pieces.length = 0;
  const groups = { chassis, suspension, engine, wheels, interior, lights, body };
  for (const [name, make] of Object.entries(groups)) if (!only || only.includes(name)) {
    const before = pieces.length;
    make();
    for (let i = before; i < pieces.length; i++) pieces[i].stage = name;
  }
  return pieces;
}
