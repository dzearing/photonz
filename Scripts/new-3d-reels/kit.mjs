// What the films in this folder share: shapes as model_solid steps, parts with
// their own materials, keys, and shooting. Every call goes to the probe, the
// way an agent works (Scripts/reel-mcp.mjs). Metres, y up.
//
//   node Scripts/new-3d-reels/<film>.mjs build <folder>
//   node Scripts/new-3d-reels/<film>.mjs film <folder> [--frames 1,4.5] [--export draft|final]
import { cpSync, mkdirSync, writeFileSync, existsSync } from "node:fs";
import path from "node:path";
import { connect } from "../reel-mcp.mjs";
import { buildRings } from "../sports-car/cage.mjs";

export const W = 1920, H = 1080;
export const rad = (d) => d * Math.PI / 180;

// ---- shapes -------------------------------------------------------------

export const box = (a, b, soften) => {
  const x0 = Math.min(a[0], b[0]), x1 = Math.max(a[0], b[0]), y0 = Math.min(a[1], b[1]), y1 = Math.max(a[1], b[1]), z0 = Math.min(a[2], b[2]), z1 = Math.max(a[2], b[2]);
  const steps = [
    { draw: "polygon", on: "air", points: [[x0, y0, z0], [x0, y0, z1], [x1, y0, z1], [x1, y0, z0]].map((p) => p) },
    { pushPull: "last", distance: 0 },
  ];
  // anticlockwise seen from above faces up: drawn at the foot, pulled up
  steps[0].points = [[x0, y0, z1], [x1, y0, z1], [x1, y0, z0], [x0, y0, z0]];
  steps[1].distance = y1 - y0;
  if (soften) steps.push({ soften: "all", size: soften });
  return steps;
};
/** A box drawn at its top and pulled down, so "last" is its underside (to shell a lid). */
export const lidBox = ([x0, y0, z0], [x1, y1, z1]) => [{ draw: "polygon", on: "air", points: [[x0, y1, z0], [x1, y1, z0], [x1, y1, z1], [x0, y1, z1]] }, { pushPull: "last", distance: y1 - y0 }];
/** A crescent [u, v], anticlockwise: a disc of radius `r` with one of `q` r, `off` along +u, taken out. */
export const crescent = (r, cu, cv, off, q = .86, n = 24) => {
  const b = r * q, u = (off * off + r * r - b * b) / (2 * off), v = Math.sqrt(r * r - u * u), a0 = Math.atan2(v, u), a1 = Math.atan2(v, u - off), out = [];
  for (let i = 0; i <= n; i++) { const a = a0 + (2 * Math.PI - 2 * a0) * i / n; out.push([cu + r * Math.cos(a), cv + r * Math.sin(a)]); }
  for (let i = 1; i < n; i++) { const a = 2 * Math.PI - a1 - (2 * Math.PI - 2 * a1) * i / n; out.push([cu + off + b * Math.cos(a), cv + b * Math.sin(a)]); }
  return out;
};
/** `pts` run anticlockwise (`sign` 1) or clockwise (-1) as [u, v], whichever way they came: an outline drawn the other way is pulled the other way. */
const wound = (pts, sign) => pts.reduce((a, [u, v], i) => { const [p, q] = pts[(i + 1) % pts.length]; return a + u * q - p * v; }, 0) * sign > 0 ? pts : [...pts].reverse();
/** An outline in the x, y plane pulled from z0 to z1 (points anticlockwise seen from +z). */
export const slab = (xy, z0, z1) => [{ draw: "polygon", on: "air", points: wound(xy, 1).map(([x, y]) => [x, y, z0]) }, { pushPull: "last", distance: z1 - z0 }];
/** An outline in the y, z plane pulled from x0 to x1 (points [z, y], anticlockwise seen from +x: z runs left). */
export const slabX = (zy, x0, x1) => [{ draw: "polygon", on: "air", points: wound(zy, -1).map(([z, y]) => [x0, y, z]) }, { pushPull: "last", distance: x1 - x0 }];
/** An outline in the x, z plane pulled from y0 to y1 (points [x, z], anticlockwise seen from above: z runs down). */
export const slabY = (xz, y0, y1) => [{ draw: "polygon", on: "air", points: wound(xz, -1).map(([x, z]) => [x, y0, z]) }, { pushPull: "last", distance: y1 - y0 }];

/** Turned on a lathe about an axis through `c`: `profile` [radius, along]
 *  points, closed. A sweep's `across` is to the right of its path and its `up`
 *  starts as world up, so an upright axis carries radius across and a level one
 *  carries it up (toward the middle, from the ring's foot). */
export const lathe = (profile, c = [0, 0, 0], axis = "y") => {
  const r0 = Math.max(...profile.flatMap((p) => Array.isArray(p) ? [p[0]] : (p.arc ?? p.curve).map((q) => q[0]))), s = Math.SQRT1_2;
  const at = axis === "y" ? (a) => [c[0] + r0 * Math.sin(a), c[1], c[2] + r0 * Math.cos(a)]
    : axis === "z" ? (a) => [c[0] + r0 * Math.sin(a), c[1] - r0 * Math.cos(a), c[2]] : (a) => [c[0], c[1] - r0 * Math.cos(a), c[2] - r0 * Math.sin(a)];
  const path = [at(0), ...[1, 2, 3, 4].map((i) => ({ arc: [at((i - 0.5) * Math.PI / 2), at(i * Math.PI / 2)] }))];
  const map = (p) => { if (!Array.isArray(p)) return p.arc ? { arc: p.arc.map(map) } : { curve: p.curve.map(map) }; const out = Math.max(p[0], 0.001) - r0; return (axis === "y" ? [out, p[1]] : [p[1], -out]).map((v) => +v.toFixed(5)); };
  return [{ followPath: { profile: profile.map(map), path, closed: true } }];
};
export const disc = (r, a, b, c = [0, 0, 0], axis = "y", bevel = 0) => lathe(bevel
  ? [[0, a], [r - bevel, a], [r, a + bevel], [r, b - bevel], [r - bevel, b], [0, b]] : [[0, a], [r, a], [r, b], [0, b]], c, axis);
export const ring = (inner, outer, a, b, c = [0, 0, 0], axis = "y", bevel = 0) => lathe(bevel
  ? [[inner, a + bevel], [inner + bevel, a], [outer - bevel, a], [outer, a + bevel], [outer, b - bevel], [outer - bevel, b], [inner + bevel, b], [inner, b - bevel]]
  : [[inner, a], [outer, a], [outer, b], [inner, b]], c, axis);
export const tube = (path, r, extra = {}) => [{ followPath: { profile: { circle: { radius: r } }, path, ...extra } }];
/** A gear's outline: [u, v] points, anticlockwise. */
export const gear = (teeth, root, tip, fat = 0.5) => Array.from({ length: teeth }, (_, i) => {
  const s = 2 * Math.PI / teeth, a = i * s;
  return [[root, -0.5 * fat - 0.16], [tip, -0.5 * fat + 0.08], [tip, 0.5 * fat - 0.08], [root, 0.5 * fat + 0.16]].map(([r, t]) => [r * Math.cos(a + t * s), r * Math.sin(a + t * s)]);
}).flat();

// ---- a model --------------------------------------------------------------

/** Builds `pieces` ({ name, group, steps | rings, arrange }) into one layer. */
export async function build({ photonz, document, layer, name, frame, pieces, seconds, log }) {
  const { call } = photonz;
  let failed = 0, calls = 0; const parts = {};
  const spare = (await call("new_video", { width: 320, height: 180, seconds: 2 })).json.video.id;
  const scratch = async (a) => (await call("model_solid", { document: spare, ...a })).json;
  await call("set_playhead", { document, seconds: 0 });
  const send = async (a) => {
    calls++;
    const answer = (await call("model_solid", { document, ...(layer ? { layer } : { name, frame }), ...a })).json;
    if (!layer) { layer = answer.layer; await call("trim", { document, clip: layer, toSeconds: seconds }).catch(() => {}); }
    for (const part of answer.parts ?? []) parts[part.name] = { group: part.group, bounds: part.bounds, faces: part.faces };
    return answer;
  };
  for (const p of pieces) {
    try {
      if (p.rings) { await buildRings({ send, scratch, name: p.name, group: p.group, rings: p.rings, creases: p.creases ?? [], levels: p.levels ?? [2, 3] }); if (p.arrange) await send({ arrange: p.arrange }); }
      else await send({ part: p.name, ...(p.group ? { group: p.group } : {}), steps: p.steps, ...(p.arrange ? { arrange: p.arrange } : {}) });
    } catch (e) { failed++; log(`FAILED ${p.name}: ${e.message.slice(-420)}`); }
  }
  log(`built ${Object.keys(parts).length} parts in ${calls} calls, ${failed} failed`);
  return { layer, parts };
}

/** What a film script works with: the probe, the document, keys and frames. */
export async function studio(film) {
  const [mode, folder, ...args] = process.argv.slice(2);
  const valueOf = (name) => { const i = args.indexOf(name); return i >= 0 ? args[i + 1] : undefined; };
  const out = path.resolve(folder ?? `/tmp/${film}`); mkdirSync(out, { recursive: true });
  let lines = 0;
  const log = (...a) => ++lines > 40 ? (lines === 41 && console.log("more lines left out")) : console.log(new Date().toISOString().slice(11, 19), ...a);
  const photonz = await connect(film), { call } = photonz;
  const kit = {
    mode, out, args, valueOf, log, photonz, call,
    /** The file as it is on disk now: opening a path still open in a window answers with that window, however old. */
    async open(file) { const fresh = path.join(out, "open", `${Date.now()}-${file}`); cpSync(path.join(out, file), fresh, { recursive: true }); const document = (await call("open_document", { path: fresh })).json.id; return { document, info: (await call("read_document", { document })).json }; },
    async save(document, file) { await call("run_command", { document, command: "save_as", arguments: { path: path.join(out, file) } }); },
    key: (document, layer) => async (part, property, keys, extra = {}) => {
      await call("key_part", { document, layer, part, property, keys: keys.map((k) => Array.isArray(k) ? { seconds: k[0], value: k[1], ...(k[2] ? { curve: k[2] } : {}) } : k), replace: true, ...extra })
        .catch((e) => log(`key ${part} ${property}: ${e.message.slice(-260)}`));
    },
    /** A part made of `look` from the first frame: { material, color, finish }. */
    dress: (key) => async (part, look) => {
      await key(part, "material", [[0, look.material]], look.finish ? { finish: look.finish } : {});
      if (look.color) await key(part, "color", [[0, look.color]]);
    },
    async shoot(document, seconds, name, maxSize = W) {
      const t = Date.now(), { image } = await call("video_frame", { document, seconds, maxSize });
      writeFileSync(path.join(out, `${name}.png`), Buffer.from(image.data, "base64")); return Date.now() - t;
    },
    async finish(document, file) {
      for (const s of valueOf("--frames")?.split(",").map(Number) ?? []) log(`frame ${s} in ${await kit.shoot(document, s, `f-${s.toFixed(2).padStart(5, "0")}`, Number(valueOf("--size") ?? W))} ms`);
      const kind = valueOf("--export"); if (!kind) return;
      const to = path.join(out, `${file}${kind === "draft" ? "-draft" : ""}.mp4`), t = Date.now();
      await call("export", { document, format: "mp4", path: to, ...(kind === "draft" ? { draft: true, size: valueOf("--res") ?? "480p" } : { size: "1080p", quality: "high" }) }, 10_800_000);
      log(`exported ${to} in ${Math.round((Date.now() - t) / 1000)} s`);
    },
    exists: (file) => existsSync(path.join(out, file)),
  };
  return kit;
}
/** Where a place on a standing model (its own metres) is in the room, for a
 *  camera stop: `box` the model's bounds, `middle` its flight stop, `scale`
 *  canvas points a metre. */
export const placer = ({ box, middle, scale }) => ([x, y, z]) => ({
  x: middle.x + scale * (x - (box.min[0] + box.max[0]) / 2), y: middle.y - scale * (y - (box.min[1] + box.max[1]) / 2), z: middle.z + scale * (z - (box.min[2] + box.max[2]) / 2),
});
