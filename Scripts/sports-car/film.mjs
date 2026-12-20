// When everything happens in the sports car film, in seconds, and how the car
// turns and the camera looks. Read by Scripts/sports-car-reel.mjs.
//
// Empty stage, chassis and running gear, body, the finish washing on; then
// everything that opens opens, the car is seen once all the way round, and it
// all closes as the car comes to rest straight on from the front.

export const LENGTH = 69;

/** The unit a part comes in with: a wheel, a door or a lamp arrives whole. */
export const unitOf = (name, v) => (/^Wheel [FR][LR]$|^Steering wheel$|^Door [LR]$|^Headlight [LR]$|seat$/.test(v.group) ? v.group : name);

// The body closes in this order, left and right together.
const CLOSE = [/^Wheel house|undertray/, /^Front bay wall|^Luggage|^Engine bay wall|duct|Mouth floor|blade|strake|Grille floor|grille floor|Intake floor|Exhaust surround/i, /^Headlight/, /^Front fender/, /^Front bumper/, /^Front splitter/, /^Front bay trim|^Filler cap/, /^Side skirt/, /^Rear quarter/, /^Rear bumper/, /^Diffuser/, /^Tail panel/, /^Tail light/,
  /^Engine bay trim/, /^Rear deck/, /^Roof/, /^Windscreen/, /^Door/, /^Engine cover|^Engine glass/, /^Bonnet/];
const BODY = [24.6, 39.0];
const STAGES = { chassis: [0.9, 6.2, 1.0], suspension: [6.0, 11.4, 0.95], engine: [11.2, 17.4, 0.95], wheels: [17.4, 20.4, 1.6], interior: [20.4, 24.8, 1.0] };

/** unit -> { start, run, from } */
export function ARRIVALS(units) {
  const list = new Map(), here = (test) => [...units].filter(([u, v]) => test(u, v));
  const lay = (found, [t0, t1], run) => found.forEach(([u, v], i) => list.set(u, { start: t0 + (found.length > 1 ? (t1 - run - t0) * i / (found.length - 1) : 0), run, from: v.from ?? [0, 0.6, 0] }));
  for (const [stage, [t0, t1, run]] of Object.entries(STAGES)) lay(here((u, v) => v.stage === stage), [t0, t1], run);
  const body = here((u, v) => v.stage === "body" || v.stage === "lights"), run = 1.5, step = (BODY[1] - run - BODY[0]) / (CLOSE.length - 1);
  CLOSE.forEach((name, i) => {
    const found = body.filter(([u]) => !list.has(u) && name.test(u));
    // a set of many small pieces ripples in; a pair lands together
    found.forEach(([u, v], j) => list.set(u, { start: BODY[0] + i * step + (found.length > 4 ? 0.5 * j / found.length : 0), run, from: v.from ?? [0, 0.6, 0] }));
  });
  return list;
}

export const WASH = { from: 39.4, to: 43.4, run: 1.3 };

// Once round with everything open: from when the last lid is up to when the
// first starts down.
export const ROUND = { from: 46.4, to: 60.7 };
// What opens, about which edge, when: starts, open, starts back, shut.
const DOOR = (k) => ({ from: [0.72, 0.25, 0.88 * k], to: [0.60, 0.95, 0.70 * k] });
const COVER = { hinge: { from: [-0.62, 1.12, 0], to: [-0.62, 1.12, 1] }, angle: -36, at: [44.6, 46.4, ROUND.to, 62.3] };
export const OPENINGS = {
  "Door R": { hinge: DOOR(1), angle: 42, at: [43.4, 45.2, 61.4, 63.1] },
  "Door L": { hinge: DOOR(-1), angle: -42, at: [43.4, 45.2, 61.4, 63.1] },
  Bonnet: { hinge: { from: [0.78, 0.72, 0], to: [0.78, 0.72, 1] }, angle: 38, at: [44.1, 45.8, 62.0, 63.7] },
  "Engine cover": COVER,
  "Engine glass": COVER, // it lies under the cover's louvres and lifts with it
};
// Lit before the car comes round, so the camera crosses the beams.
// Dipped once it has come round, so the flare goes with the beam and the last
// shot is the car's.
export const LAMPS = { at: 45.6, run: 0.8, dip: 64.4, dipRun: 2.2, dipped: "#6A6A6A" };

// The car turns on the floor one way, all film long: slowly while it is
// built, once round while it is open, and to rest facing the camera. The
// turn's speed eases between these, in degrees a second.
const EARLY = [[0, 50], [14.5, 24], [29, -12], [39, -40], [44, -51.5]];
const ease = (t) => t * t * (3 - 2 * t);
const speeds = (round) => [[44, -2.5], [45.4, -4], [48.8, round], [57.4, round], [60.4, -13.2], [65.2, 0], [LENGTH, 0]];
const speedAt = (list, t) => { const i = Math.max(1, list.findIndex(([s]) => s >= t)), [a, u] = list[i - 1], [b, v] = list[i]; return u + (v - u) * ease((t - a) / (b - a)); };
/** Where the car has turned to at `t`, from 44 s on, going round at `round`. */
function turnedTo(t, round) { let a = EARLY.at(-1)[1]; for (let s = 44; s < t - 1e-6; s += 0.01) a += speedAt(speeds(round), s + 0.005) * 0.01; return a; }
// as fast as brings it to rest straight on: nose at the camera
const REST = -450, at0 = turnedTo(LENGTH, 0), ROUND_SPEED = (REST - at0) / (turnedTo(LENGTH, -1) - at0) * -1;
const LATE = Array.from({ length: 42 }, (_, i) => 44.5 + i * 0.5).map((t) => [t, +turnedTo(t, ROUND_SPEED).toFixed(3)]);
export const SWING = [...EARLY, ...LATE, [LENGTH, REST]];
export const STOPS = [
  { seconds: 0, tip: 24, fill: 0.95 }, { seconds: 6, tip: 24, fill: 0.95 },
  { seconds: 14.5, tip: 26, near: [-1.0, 0.45, 0.1], width: 2.9 }, { seconds: 20.5, tip: 20, fill: 0.92 },
  { seconds: 29, tip: 14, near: [1.25, 0.45, 0.5], width: 3.1 }, { seconds: 36, tip: 14, fill: 0.86 },
  { seconds: 46.5, tip: 18, fill: 0.84 }, { seconds: 54, tip: 20, fill: 0.86 }, { seconds: 60.4, tip: 17, fill: 0.88 },
  { seconds: 64.6, tip: 14, fill: 0.93 }, { seconds: LENGTH, tip: 11.5, fill: 0.97 },
];
