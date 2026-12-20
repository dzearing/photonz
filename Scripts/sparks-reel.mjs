// "Skipping light": one bead of light hops across twelve landings on a dark
// set, winds up the tall column and comes to rest on it. Made twice, for the
// before and after of the Trail and Burst effects (task
// sparks-bursts-and-glowing-trails-belong-to-a-pie):
//
//   node Scripts/sparks-reel.mjs balls    the trail and sparks keyed ball by ball
//   node Scripts/sparks-reel.mjs sparks   the same shot with one set_sparks call
//
// Drives the probe (Scripts/probe-app.sh). Prints the calls, keys and seconds
// the trail and the bursts took, and leaves the document open; pass an .mp4
// path after the mode to export it.
import { connect, idOf } from "./reel-mcp.mjs";

const [mode = "sparks", out] = process.argv.slice(2);
const p = await connect("skipping-light");
const T = Date.now(), stamp = (...a) => console.log(((Date.now() - T) / 1000).toFixed(1).padStart(6), ...a);
const W = 1920, H = 1080, FPS = 30, LENGTH = 13, BEAT = 0.5;
const HALF = Math.tan(17 * Math.PI / 180), EYE = 1.5 / HALF, SWEEP = 0, STAND = 0.21 + SWEEP * 3, unit = 3 / H;
const r5 = (v) => +v.toFixed(5), sec = (t) => +t.toFixed(4);
const sub = (a, b) => a.map((v, i) => v - b[i]), add = (a, b) => a.map((v, i) => v + b[i]);
let seed = 7; const rnd = (a, b) => { seed = (seed * 1103515245 + 12345) % 2147483648; return a + (b - a) * seed / 2147483648; };

// The room, in metres: x across, y up, z toward the camera.
const FLOOR = -0.42;
const plinths = [
  { x: -1.22, z: 1.75, h: 0.34, r: 0.17 }, { x: -0.86, z: 2.35, h: 0.20, r: 0.15 }, { x: -0.62, z: 1.35, h: 0.74, r: 0.16 },
  { x: -0.18, z: 2.30, h: 0.40, r: 0.15 }, { x: 0.24, z: 1.55, h: 1.02, r: 0.15 }, { x: 0.62, z: 2.40, h: 0.26, r: 0.15 },
  { x: 0.92, z: 1.50, h: 0.58, r: 0.17 }, { x: 1.20, z: 1.95, h: 0.40, r: 0.15 },
];
const BEAD = 0.021, top = (i) => [plinths[i].x, FLOOR + plinths[i].h + (i === 4 ? -0.008 : -0.032), plinths[i].z];
// Beat by beat: where it lands. The last is the top of the column.
const landings = [[2, 0], [3, 1], [4, 3], [6, 2], [7, 3], [8, 5], [10, 6], [11, 7], [12, 5], [14, 3], [15, 1], [20, 4]]
  .map(([beat, i]) => ({ t: beat * BEAT, at: top(i) }));
const START = [-2.2, 0.75, 2.2];
const ease = (u) => u * u * (3 - 2 * u);
function light(t) {
  if (t <= 0) return START;
  const n = landings.findIndex((l) => t < l.t);
  if (n < 0) return landings.at(-1).at;
  const a = n ? landings[n - 1] : { t: 0, at: START }, b = landings[n], u = (t - a.t) / (b.t - a.t);
  if (n < landings.length - 1) {
    const rise = n ? 0.20 + 0.10 * (b.t - a.t) : 0.1;
    return [0, 1, 2].map((i) => a.at[i] + (b.at[i] - a.at[i]) * u + (i === 1 ? 4 * rise * u * (1 - u) : 0));
  }
  // twice round the column, rising, then in over its top
  const c = b.at, d = sub(a.at, c), r0 = Math.hypot(d[0], d[2]), a0 = Math.atan2(d[2], d[0]);
  const w = ease(Math.min(1, u / 0.9)), q = Math.min(1, u * 3.2), r = (r0 + (0.30 - r0) * ease(q)) * (1 - ease(Math.max(0, (u - 0.74) / 0.26)));
  const ang = a0 + w * 2 * Math.PI * 2.1, y = a.at[1] + (c[1] + 0.16 - a.at[1]) * ease(Math.min(1, u / 0.82)) - 0.16 * Math.max(0, (u - 0.82) / 0.18) ** 2;
  return [c[0] + r * Math.cos(ang), y, c[2] + r * Math.sin(ang)];
}
/** The canvas box and depth that put a solid of `size` metres about `c`. */
function placed(c, size) {
  let x0 = 1e9, x1 = -1e9, y0 = 1e9, y1 = -1e9;
  for (const i of [-1, 1]) for (const j of [-1, 1]) for (const k of [-1, 1]) {
    const q = [c[0] + i * size[0] / 2, c[1] + j * size[1] / 2, c[2] + k * size[2] / 2], f = H / 2 / HALF / (EYE - q[2]);
    x0 = Math.min(x0, W / 2 + q[0] * f); x1 = Math.max(x1, W / 2 + q[0] * f); y0 = Math.min(y0, H / 2 - q[1] * f); y1 = Math.max(y1, H / 2 - q[1] * f);
  }
  return { x: r5(x0), y: r5(y0), width: r5(x1 - x0), height: r5(y1 - y0), depth: r5((c[2] - size[2] / 2 - STAND) / unit) };
}
const frame = ({ x, y, width, height }) => ({ x, y, width, height });
/** Every frame worked out, then only the keys a straight run between them needs. */
function baked(t0, t1, read, eps) {
  const all = []; for (let i = 0; ; i++) { const t = Math.min(t1, t0 + i / FPS); all.push({ t, v: read(t) }); if (t >= t1) break; }
  const keep = new Set([0, all.length - 1]), stack = [[0, all.length - 1]];
  while (stack.length) {
    const [a, b] = stack.pop(); let far = 0, at = -1;
    for (let i = a + 1; i < b; i++) {
      const f = (all[i].t - all[a].t) / (all[b].t - all[a].t), d = Math.hypot(...all[i].v.map((x, k) => x - all[a].v[k] - (all[b].v[k] - all[a].v[k]) * f));
      if (d > far) { far = d; at = i; }
    }
    if (far > eps) { keep.add(at); stack.push([a, at], [at, b]); }
  }
  return [...keep].sort((x, y) => x - y).map((i) => all[i]);
}

let calls = 0, keys = 0;
const made = await p.must("new_video", { width: W, height: H, seconds: LENGTH });
const doc = made.video.id;
const must = (tool, args = {}) => { calls++; return p.must(tool, { document: doc, ...args }); };
stamp("document", JSON.stringify(made).slice(0, 200));
await must("set_light", { on: true, kind: "spot", angle: 118, altitude: 58, softness: 0.8, cone: 70, strength: 0.02, haze: 0, dust: 0, floor: "glossy", floorColor: "#1B1D27", shadowColor: "#0B0C12", environment: "overcast", environmentStrength: 0.055 });
await must("set_playhead", { seconds: 0 });
const wall = idOf(await must("add_shape", { shape: "rectangle", frame: { x: -900, y: -700, width: W + 1800, height: H + 1400 }, fill: "#23242E", name: "Wall" }));
await must("trim", { clip: wall, toSeconds: LENGTH });
for (const [i, q] of plinths.entries()) {
  const f = placed([q.x, FLOOR + q.h / 2, q.z], [2 * q.r, q.h, 2 * q.r]);
  const a = await must("model_solid", { name: `Plinth ${i + 1}`, color: i === 4 ? "#9C948A" : "#7C7784", material: "ceramic", frame: frame(f),
    steps: [{ draw: "circle", on: "ground", center: [0, 0, 0], radius: q.r }, { pushPull: "last", distance: q.h }, { bevel: "last", width: 0.008 }].slice(0, 2) });
  await must("set_layer", { layer: idOf(a), depth: f.depth });
  await must("trim", { clip: idOf(a), toSeconds: LENGTH });
}
stamp("plinths");
const ball = (at, r) => [{ draw: "rectangle", on: "ground", center: [at[0], 0, at[2]], width: 2 * r, height: 2 * r }, { pushPull: "last", distance: 2 * r }, { move: "last", by: [0, at[1] - r + 1e-9, 0], whole: true }, { smooth: "last" }];
const glow = async (layer, color, size, brightness) => {
  await must("run_command", { command: "add_effect", arguments: { layers: [layer], kind: "glow" } });
  await must("set_effect", { layer, effect: 0, color, size, opacity: 100, brightness });
};
// the bead
const size = [2 * BEAD, 2 * BEAD, 2 * BEAD], f0 = placed(light(0), size), HUE = "#FFB648";
const bead = idOf(await must("model_solid", { name: "Bead", color: "#FFFFFF", material: "frosted-glass", frame: frame(f0), steps: ball([0, 0.1, 0], BEAD) }));
await must("trim", { clip: bead, toSeconds: LENGTH });
const path = baked(0, LENGTH, light, 1.5e-3).map(({ t, v }) => ({ t, f: placed(v, size) }));
const key = (property, value) => must("set_keys", { layer: bead, property, replace: true, keys: path.map((q) => ({ seconds: sec(q.t), value: value(q), curve: "Linear" })) });
await key("position", (q) => ({ x: r5(q.f.x + q.f.width / 2 - f0.width / 2), y: r5(q.f.y + q.f.height / 2 - f0.height / 2) }));
await key("scale", (q) => r5(q.f.width / f0.width * 100));
await key("depth", (q) => q.f.depth);
await glow(bead, HUE, 40, 24);
await must("set_camera", { seconds: 0, swing: -5, tip: 8, zoom: 106 });
await must("set_camera", { seconds: LENGTH, swing: 5, tip: 7, zoom: 114, curve: "Ease in out" });
// 120 beats a minute from 0:00, its biggest moment under the last landing
await must("place_music_preset", { preset: "tense-epic", seconds: LENGTH, peakSeconds: landings.at(-1).t });
stamp("bead, camera and music,", path.length, "keys of its own path");

const before = { calls, t: Date.now() };
if (mode === "sparks") {
  const said = await must("set_sparks", { layer: bead, trail: { amount: 10 }, burst: { amount: 14, at: landings.map((l) => l.t) } });
  stamp(JSON.stringify(said).slice(0, 700));
} else {
  // As the light ad did it: ten balls that follow late, and fourteen that are
  // thrown again at every other landing, each keyed on its own.
  const TAIL = 10, SPARK = 14, box = [5, 1.7, 2.4], mid = [0, FLOOR + 0.87, 1.9], fb = placed(mid, box), home = mid;
  const speck = (q) => [{ draw: "rectangle", on: "ground", center: [q[0], 0, q[2]], width: 0.0004, height: 0.0004 }, { pushPull: "last", distance: 0.0004 }, { move: "last", by: [0, q[1], 0], whole: true }];
  const corner = (s) => mid.map((v, i) => v + s * (box[i] / 2 - 0.0004));
  const trail = idOf(await must("model_solid", { name: "Trail", color: HUE, material: "ceramic", frame: frame(fb), part: "Corner A", steps: speck(corner(-1)) }));
  await must("trim", { clip: trail, toSeconds: LENGTH });
  await must("model_solid", { layer: trail, part: "Corner B", steps: speck(corner(1)) });
  for (let k = 0; k < TAIL + SPARK; k++) {
    const tail = k < TAIL;
    await must("model_solid", { layer: trail, part: `${tail ? "Tail" : "Spark"} ${k}`, steps: ball(home, tail ? 0.0085 * (1 - k / (TAIL + 2)) : rnd(0.0024, 0.005)) });
  }
  await must("set_layer", { layer: trail, ...fb });
  await glow(trail, HUE, 0, 8);
  const partKeys = (part, property, k) => { keys += k.length; return must("key_part", { layer: trail, part, property, keys: k, replace: true }); };
  for (const c of ["Corner A", "Corner B"]) await partKeys(c, "opacity", [{ seconds: 0, value: 0 }]);
  for (let k = 0; k < TAIL; k++) {
    const lag = 0.03 * (k + 1);
    await partKeys(`Tail ${k}`, "move", baked(0, LENGTH, (t) => sub(light(t - lag), home), 2e-3).map(({ t, v }) => ({ seconds: sec(t), value: v.map(r5), curve: "Linear" })));
  }
  for (let k = 0; k < SPARK; k++) {
    const mv = [{ seconds: 0, value: [0, 0, 0], curve: "Hold" }], sh = [{ seconds: 0, value: 0, curve: "Hold" }]; let free = 0;
    for (const [i, q] of landings.entries()) {
      if (q.t < free) continue;
      const a = rnd(0, 2 * Math.PI), v = rnd(0.26, 0.67), dir = [Math.cos(a) * v, Math.abs(Math.sin(a)) * v + 0.13, Math.sin(a) * v * 0.6], life = rnd(0.28, 0.45);
      for (let j = 0; j <= 8; j++) {
        const w = life * j / 8, d = (1 - Math.exp(-4.5 * w)) / 4.5, at = add(q.at, [dir[0] * d * 2, dir[1] * d * 2 - 0.56 * w * w, dir[2] * d * 2]);
        mv.push({ seconds: sec(q.t + w), value: sub(at, home).map(r5), curve: j === 8 ? "Hold" : "Linear" });
      }
      sh.push({ seconds: sec(q.t), value: 100, curve: "Hold" }, { seconds: sec(q.t + life), value: 0, curve: "Hold" }); free = q.t + life + 0.04;
    }
    await partKeys(`Spark ${k + TAIL}`, "move", mv); await partKeys(`Spark ${k + TAIL}`, "opacity", sh);
  }
}
stamp(`MEASURED ${mode}: ${calls - before.calls} calls, ${keys} keys, ${((Date.now() - before.t) / 1000).toFixed(2)} s; document ${doc}, bead ${bead}`);
if (out && out !== "-") { await p.call("export", { document: doc, path: out, format: "mp4" }, 1_800_000); stamp("exported", out); }
p.close();
