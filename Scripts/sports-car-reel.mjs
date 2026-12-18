#!/usr/bin/env node
// A reel of an original sports car being built in the modeler, start to
// finish (task a-reel-of-a-highly-detailed-sports-car-being-bui). Every piece
// is made by model_solid on the probe, one undo each, the way an agent makes
// it; the parts are then keyed on the timeline so the car assembles in the
// order a viewer can follow, and the materials wash over the clay at the end.
//
//   node Scripts/sports-car-reel.mjs <out-folder> [--only chassis,wheels] [--scale 0.5]
//        [--no-keys] [--frames 2,10,30] [--export draft|final] [--views]
//
// The plan, storyboard and gaps are in the task's audit
// (queue/audits/2026-12-17-sports-car-build-reel.json).

import { mkdirSync, writeFileSync } from "node:fs";
import path from "node:path";
import { connect } from "./reel-mcp.mjs";
import { allPieces, LOOKS } from "./sports-car/parts.mjs";

const args = process.argv.slice(2);
const valueOf = (name) => { const i = args.indexOf(name); return i >= 0 ? args[i + 1] : undefined; };
const valued = ["--only", "--scale", "--frames", "--export", "--length"];
const out = path.resolve(args.find((a, i) => !a.startsWith("--") && !valued.includes(args[i - 1])) ?? "/tmp/sports-car");
mkdirSync(out, { recursive: true });
const only = valueOf("--only")?.split(",");
const S = Number(valueOf("--scale") ?? 1);
const W = Math.round(1920 * S), H = Math.round(1080 * S);
const LENGTH = Number(valueOf("--length") ?? 44);
// the car is built in grey primer before the finish washes on (soft-touch
// plastic, the usual clay, renders near white under this light: its
// subsurface is mixed toward white; anodized metal shows noisy reflections)
const CLAY = "#3C3F44", CLAY_MATERIAL = "glossy-plastic";
// the car turns on the floor as on a turntable, from its rear three-quarter
// past its side to its front three-quarter; the camera starts high, looking
// into the engine bay while the chassis and mechanicals go in, and comes down
// for the finished car. How high it looks from is the CAMERA's tip, never the
// car's own: keyed on the car it leaned it 26 to 8 degrees against the floor
// and hung its far tyres over it (the user, 2026-12-17: "its wheels are not
// cemented on the ground"; watch_video now names that as floor 2).
const SWING = [52, -72], HEIGHT = [26, 8], FILL = [1, 0.82];

const log = (...a) => console.log(new Date().toISOString().slice(11, 19), ...a);
const photonz = await connect("sports-car");
const { call } = photonz;
const made = (await call("new_video", { width: W, height: H, seconds: LENGTH })).json;
const doc = made.video?.id ?? made.document ?? made.id;
const on = (extra) => ({ document: doc, ...extra });

// ---- build -----------------------------------------------------------------

const pieces = allPieces(only);
let layer;
const parts = new Map(); // name -> { group, look, from, stage, center }
const timing = [];
async function model(args) {
  const t = Date.now();
  const answer = (await call("model_solid", on({ ...(layer ? { layer } : { name: "Sports car", color: CLAY, material: CLAY_MATERIAL, frame: { x: W * 0.1, y: H * 0.1, width: W * 0.8, height: H * 0.8 } }), ...args }))).json;
  timing.push(Date.now() - t);
  if (!layer) {
    layer = answer.layer;
    // a modelled solid comes onto a video 5 s long: play it the whole film
    await call("trim", on({ clip: layer, toSeconds: LENGTH }));
  }
  return answer;
}

// ---- smooth bodies (the shell, the canopy, the engine cover) -----------------
//
// The first ring is drawn where the body starts, pushed the body's length and
// smoothed; one loop cut makes as many rings as there are stations; then
// every cage point moves onto its place (cageFor in sports-car/shell.mjs).
// Cage answers leave their points out over 400, so the order a cut numbers
// its new points in is read from the same cut of two made in a scratch
// document: a cut appends `count` points per ring edge, ring edge by ring edge.

import { cageFor } from "./sports-car/shell.mjs";
let scratch;
const near = (a, b) => Math.abs(a - b) < 1e-3;
const cagesOf = (r) => r.cages ?? r.body?.cages ?? [];
async function cutOrder(first, x0, length, name) {
  if (!scratch) scratch = (await call("new_video", { width: 320, height: 180, seconds: 2 })).json.video.id;
  const steps = [{ draw: "polygon", on: "air", points: first.map(([z, y]) => [x0, y, z]) }, { pushPull: "last", distance: -length }, { smooth: "last" }];
  const a1 = (await call("model_solid", { document: scratch, name: `probe ${name}`, part: name, steps })).json;
  const cage = cagesOf(a1).at(-1);
  const base = cage.points;
  const a = base.findIndex((q) => near(q[0], x0));
  const b = base.findIndex((q, i) => i !== a && near(q[1], base[a][1]) && near(q[2], base[a][2]));
  const a2 = (await call("model_solid", { document: scratch, layer: a1.layer, part: name, steps: [{ cage: cage.id, do: "loopCut", edge: [a, b], count: 2 }] })).json;
  const cut = cagesOf(a2).at(-1).points;
  // each ring edge's first new point lies a third of the way from its u
  const edges = [];
  for (let k = 0; base.length + 2 * k + 1 < cut.length; k++) {
    const p1 = cut[base.length + 2 * k];
    const u = base.findIndex((q) => near(q[1], p1[1]) && near(q[2], p1[2]) && Math.abs(Math.abs(q[0] - p1[0]) - length / 3) < 1e-3);
    edges.push(u);
  }
  return { base, edge: [a, b], edges };
}

async function buildCage(p) {
  const { rings, creases = {}, levels = [1, 2] } = p.cage;
  const xs = rings.map(([x]) => x), first = rings[0][1], m = first.length, n = xs.length;
  const x0 = xs[0], length = Math.abs(xs.at(-1) - x0);
  const P = cageFor(rings);
  const order = await cutOrder(first, x0, length, p.name);
  let answer = await model({ part: p.name, group: p.group, steps: [{ draw: "polygon", on: "air", points: first.map(([z, y]) => [x0, y, z]) }, { pushPull: "last", distance: -length }, { smooth: "last" }] });
  const id = cagesOf(answer).at(-1).id;
  const cnt = n - 2;
  answer = await model({ part: p.name, steps: [{ cage: id, do: "loopCut", edge: order.edge, count: cnt }] });
  // where each point is: [ring, section point], and where it stands now
  const { base, edges } = order, N0 = base.length;
  const secOf = (q) => first.findIndex(([z, y]) => near(z, q[2]) && near(y, q[1]));
  const where = base.map((q) => [near(q[0], x0) ? 0 : n - 1, secOf(q)]);
  const now = base.map((q) => q);
  edges.forEach((u, k) => {
    const far = base.findIndex((q, i) => i !== u && near(q[1], base[u][1]) && near(q[2], base[u][2]));
    for (let j = 1; j <= cnt; j++) {
      where[N0 + k * cnt + j - 1] = [where[u][0] === 0 ? j : n - 1 - j, where[u][1]];
      now[N0 + k * cnt + j - 1] = base[u].map((v, d) => v + (base[far][d] - v) * j / (cnt + 1));
    }
  });
  const index = new Map(where.map(([i, j], idx) => [`${i},${j}`, idx]));
  const at = (i, j) => index.get(`${i},${j}`);
  const steps = where.map(([i, j], idx) => ({ cage: id, do: "move", points: [idx], by: P[i][j].map((v, d) => +(v - now[idx][d]).toFixed(5)) }));
  const edgeList = (pairs) => pairs.filter(([a, b]) => a !== undefined && b !== undefined);
  for (const [j, weight] of creases.along ?? []) {
    for (const jj of new Set([j, (m - j) % m])) {
      steps.push({ cage: id, do: "crease", edges: edgeList(xs.slice(1).map((_, i) => [at(i, jj), at(i + 1, jj)])), weight });
    }
  }
  for (const [ring, weight] of [[0, creases.first], [n - 1, creases.last]]) {
    if (weight) steps.push({ cage: id, do: "crease", edges: edgeList(first.map((_, j) => [at(ring, j), at(ring, (j + 1) % m)])), weight });
  }
  steps.push({ cage: id, do: "levels", view: levels[0], render: levels[1] });
  return model({ part: p.name, steps });
}

let failures = 0;
const blendEvery = new Map(); // a mirrored pair blends through the same sections
for (const p of pieces) {
  try {
    let answer;
    if (p.cage) {
      answer = await buildCage(p);
    } else if (p.loft) {
      // stand each section where it goes, then blend through them along a
      // straight path; a blend refused as unsound is undone and tried again
      // through every other section, then through a third of them
      const pair = p.name.replace(/ [LR]$/, "");
      for (const every of [1, 2, 3].filter((n) => n >= (blendEvery.get(pair) ?? 1))) {
        const loft = p.loft.filter((_, i) => i % every === 0 || i === p.loft.length - 1);
        const drawn = await model({ part: p.name, group: p.group, steps: [...loft.map((pts) => ({ draw: "polygon", on: "air", points: pts })), { drawPath: p.through }] });
        const faces = drawn.body.faces;
        const first = faces.find((f) => Math.abs(f.center[0] - loft[0][0][0]) < 0.005) ?? faces[0];
        const pathID = (drawn.paths ?? drawn.body.paths)?.at(-1)?.id;
        try {
          answer = await model({ part: p.name, steps: [{ followPath: { profile: first.id, path: pathID } }] });
          if (every > 1) log(`  ${p.name}: blended through every ${every}th section`);
          blendEvery.set(pair, every);
          break;
        } catch (e) {
          await call("undo", on({}));
          if (every === 3) throw e;
        }
      }
    } else {
      answer = await model({ part: p.name, group: p.group, steps: p.steps, ...(p.arrange ? { arrange: p.arrange } : {}) });
    }
    for (const part of answer.parts ?? []) {
      if (parts.has(part.name)) { parts.get(part.name).bounds = part.bounds; continue; }
      const root = p.name.replace(/ 1$/, "");
      parts.set(part.name, { group: part.group ?? p.group, look: p.look, from: p.from, stage: p.stage, bounds: part.bounds, copyOf: part.name === p.name ? null : root });
    }
    log(`${p.stage.padEnd(10)} ${p.name.padEnd(22)} ${timing.at(-1)} ms  parts ${parts.size}`);
  } catch (e) {
    failures++;
    log(`FAILED ${p.name}: ${e.message.slice(-260)}`);
  }
}
log(`built ${parts.size} parts from ${pieces.length} pieces, ${failures} failed; median call ${timing.sort((a, b) => a - b)[timing.length >> 1]} ms, slowest ${timing.at(-1)} ms`);
writeFileSync(path.join(out, "parts.json"), JSON.stringify([...parts].map(([name, v]) => ({ name, ...v })), null, 1));

// ---- the build, keyed on the timeline -------------------------------------------
//
// Each stage gets a stretch of the film; its parts arrive one after another
// across it, each flying in from where nothing stands in its way (the `from`
// in parts.mjs) and fading up over the first third of its move. Wheels and
// the steering wheel arrive as groups (their parts move as one). Then the
// materials wash over the clay from the nose to the tail.

const STAGES = {
  chassis: [1.2, 6.4], suspension: [6.2, 11.6], engine: [11.4, 17.4], wheels: [17.4, 20.6],
  interior: [20.4, 23.6], body: [23.6, 29.8], glass: [29.6, 31.4], lights: [31.2, 32.6],
};
const WASH = [32.8, 36.6], WASH_RUN = 1.3;
const GROUPED = (name) => /^Wheel [FR][LR]$|^Steering wheel$/.test(name);

function arrivals() {
  const list = [];
  const seenGroups = new Set();
  for (const [name, v] of parts) {
    const unit = GROUPED(v.group) ? v.group : name;
    if (seenGroups.has(unit)) continue;
    seenGroups.add(unit);
    list.push({ unit, stage: v.stage, from: v.from, bounds: v.bounds, group: GROUPED(v.group) });
  }
  for (const [stage, [t0, t1]] of Object.entries(STAGES)) {
    const here = list.filter((a) => a.stage === stage);
    const run = stage === "wheels" ? 1.6 : stage === "body" ? 1.1 : stage === "glass" ? 1.4 : 0.95;
    here.forEach((a, i) => {
      a.start = t0 + (here.length > 1 ? (t1 - run - t0) * i / (here.length - 1) : 0);
      a.run = a.from ? run : 2.4;
    });
  }
  return list;
}

async function keyPart(unit, property, keys, extra = {}) {
  const t = Date.now();
  await call("key_part", on({ layer, part: unit, property, keys, replace: true, ...extra }));
  keyTiming.push(Date.now() - t);
}
const keyTiming = [];

if (!args.includes("--no-keys")) {
  const list = arrivals();
  for (const a of list) {
    const { unit, start, run, from } = a;
    try {
      // the fade runs half the move (all of it for a body closing over the
      // car), and the move starts gently: a fast start reads as a jump
      await keyPart(unit, "opacity", [{ seconds: 0, value: 0, curve: "Hold" }, { seconds: start, value: 0, curve: "Ease in out" }, { seconds: start + run * (from ? 0.5 : 0.9), value: 100 }]);
      if (from) {
        await keyPart(unit, "move", [{ seconds: 0, value: from, curve: "Hold" }, { seconds: start, value: from, curve: "cubic-bezier(0.3, 0.1, 0.2, 1)" }, { seconds: start + run, value: [0, 0, 0] }]);
      } else {
        // a piece that wraps everything closes over it in place, from a little larger
        await keyPart(unit, "size", [{ seconds: 0, value: 106, curve: "Hold" }, { seconds: start, value: 106, curve: "Ease in out" }, { seconds: start + run, value: 100 }]);
      }
      if (a.group && unit.startsWith("Wheel ")) {
        // a wheel spins onto its hub as it slides on, the way a wheel gun seats it
        const b = a.bounds, k = Math.sign((b.min[2] + b.max[2]) / 2) || 1;
        const cx = (b.min[0] + b.max[0]) / 2, cy = (b.min[1] + b.max[1]) / 2;
        await keyPart(unit, "turn", [{ seconds: 0, value: -300 * k, curve: "Hold" }, { seconds: start, value: -300 * k, curve: "cubic-bezier(0.3, 0.1, 0.2, 1)" }, { seconds: start + run, value: 0 }],
          { hinge: { from: [cx, cy, 0], to: [cx, cy, k] } });
      }
    } catch (e) {
      log(`keys FAILED ${unit}: ${e.message.slice(-200)}`);
    }
  }
  log(`keyed ${list.length} arrivals; median key call ${keyTiming.sort((x, y) => x - y)[keyTiming.length >> 1]} ms`);

  // the materials wash over the clay, nose first
  if (!args.includes("--no-wash")) {
    for (const [name, v] of parts) {
      const finish = LOOKS[v.look];
      if (!finish) continue;
      const cx = (v.bounds.min[0] + v.bounds.max[0]) / 2;
      const t = WASH[0] + (WASH[1] - WASH_RUN - WASH[0]) * Math.min(1, Math.max(0, (2.35 - cx) / 4.6));
      try {
        await keyPart(name, "material", [{ seconds: t, value: CLAY_MATERIAL, curve: "Ease in out" }, { seconds: t + WASH_RUN, value: finish.material }]);
        if (finish.color) await keyPart(name, "color", [{ seconds: t, value: CLAY, curve: "Ease in out" }, { seconds: t + WASH_RUN, value: finish.color }]);
      } catch (e) {
        log(`wash FAILED ${name}: ${e.message.slice(-200)}`);
      }
    }
    log("washed");
  }
}

// ---- look ----------------------------------------------------------------------

async function look(name, tip, swing) {
  await call("set_layer", on({ layer, tip: 0, swing }));
  await call("fly_camera", on({ bank: 0, arc: 0, stops: [0, LENGTH].map((seconds) => ({ seconds, layer, tip, fill: 0.8 })) }));
  const { image } = await call("render_picture", on({ maxSize: W }));
  if (image) writeFileSync(path.join(out, `${name}.png`), Buffer.from(image.data, "base64"));
}

// the stage: black, the floor swept up into the wall so no corner or room
// shows, one big soft light high overhead, the studio's soft boxes turned
// behind the camera so the paint carries long highlights, a cool rim from
// behind to draw the roof and the shoulders
const SET = "#000000";
const back = (await call("add_shape", on({ shape: "rectangle", name: "Cyc", fill: SET, frame: { x: 0, y: 0, width: W, height: H }, seconds: 0, lengthSeconds: LENGTH }))).json;
const backID = back.layer ?? back.id ?? back.layers?.[0];
await call("run_command", on({ command: "send_to_back", arguments: { layers: [backID] } })).catch((e) => log("back:", e.message.slice(-160)));
await call("set_light", on({ on: true, kind: "window", angle: 100, altitude: 75, softness: 0.9, strength: 0.75, haze: 0, dust: 0, window: 0, shafts: 0,
  floor: "glossy", floorColor: SET, floorSweep: 1.0, environment: "studio", environmentStrength: 0.35, environmentTurn: 180,
  rim: true, rimAngle: 300, rimAltitude: 30, rimStrength: 0.5, rimColor: "#DCE6FF", shadowColor: "#000000" }))
  .catch((e) => log("light:", e.message.slice(-200)));

// fit the finished model to the frame: the first piece set its scale
await call("set_layer", on({ layer, x: W * 0.1, y: H * 0.2, width: W * 0.8, height: H * 0.6 })).catch((e) => log("frame:", e.message.slice(-200)));
if (args.includes("--views")) {
  // the finished car: at the end of the film, before the camera is keyed
  if (!args.includes("--no-keys")) await call("set_playhead", on({ seconds: LENGTH - 0.1 })).catch((e) => log("playhead:", e.message.slice(-200)));
  for (const [name, tip, swing] of [["view-34", 14, 35], ["view-side", 3, 0], ["view-front34", 12, -62], ["view-rear34", 14, 130], ["view-top", 80, 0]]) {
    await look(name, tip, swing);
  }
  await call("set_layer", on({ layer, swing: -40 }));
}

// the car turns slowly the whole film, never back, planted on the floor; the
// camera looks at its middle and comes down toward the end
if (!args.includes("--no-keys")) {
  await call("set_keys", on({ layer, property: "rotationY", replace: true, keys: [
    { seconds: 0, value: SWING[0], curve: "Linear" }, { seconds: LENGTH, value: SWING[1] }] })).catch((e) => log("swing:", e.message.slice(-200)));
  await call("fly_camera", on({ bank: 0, arc: 0, ease: 0.5, stops: [0, LENGTH].map((seconds, i) => ({ seconds, layer, tip: HEIGHT[i], fill: FILL[i] })) }))
    .catch((e) => log("camera:", e.message.slice(-200)));
}

// frames to judge, at the moments named
const frames = valueOf("--frames")?.split(",").map(Number) ?? [];
for (const s of frames) {
  const { image } = await call("video_frame", on({ seconds: s, maxSize: W }));
  if (image) writeFileSync(path.join(out, `frame-${String(s).padStart(5, "0")}.png`), Buffer.from(image.data, "base64"));
}
const exportKind = valueOf("--export");
if (exportKind) {
  const file = path.join(out, `sports-car-build${exportKind === "draft" ? "-draft" : ""}.mp4`);
  const t = Date.now();
  await call("export", on({ format: "mp4", path: file, ...(exportKind === "draft" ? { draft: true, size: "480p" } : { size: "1080p", quality: "high" }) }), 7_200_000);
  log(`exported ${file} in ${Math.round((Date.now() - t) / 1000)} s`);
  await call("run_command", on({ command: "save_as", arguments: { path: path.join(out, "sports-car-build.photonz") } })).catch((e) => log("save:", e.message.slice(-200)));
}
const info = (await call("read_document", on({}))).json;
log("layer time:", JSON.stringify(info.layers?.find((l) => l.id === layer)?.time));
log("done");
photonz.close();
