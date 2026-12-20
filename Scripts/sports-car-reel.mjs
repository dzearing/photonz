#!/usr/bin/env node
// A reel of an original sports car being built in the modeler, start to
// finish (task a-reel-of-a-highly-detailed-sports-car-being-bui). Every piece
// is made by model_solid on the probe, one undo each, the way an agent makes
// it; the parts are then keyed on the timeline so the car assembles in the
// order a viewer can follow, the materials wash over the clay, the doors and
// lids open and shut, and the lamps come on.
//
//   node Scripts/sports-car-reel.mjs build <folder> [--only chassis,wheels]
//   node Scripts/sports-car-reel.mjs film <folder> [--frames 2,10,30] [--views]
//        [--export draft|final]
//
// `build` leaves car.photonz, parts.json and diary.json (what each call took)
// in the folder; `film` opens that and makes the film, so a take of the film
// never builds the car again. The plan, storyboard, build diary and gaps are in
// queue/audits/2026-12-19-sports-car-build-draft-5.json.

import { execSync } from "node:child_process";
import { existsSync, mkdirSync, readFileSync, writeFileSync } from "node:fs";
import path from "node:path";
import { connect } from "./reel-mcp.mjs";
import { allPieces, LOOKS, TREE } from "./sports-car/parts.mjs";
import { buildRings } from "./sports-car/cage.mjs";
import { buildPanels } from "./sports-car/fit.mjs";
import { ARRIVALS, LENGTH, OPENINGS, WASH, LAMPS, SWING, STOPS, unitOf } from "./sports-car/film.mjs";

const [mode, folder, ...args] = process.argv.slice(2);
const valueOf = (name) => { const i = args.indexOf(name); return i >= 0 ? args[i + 1] : undefined; };
const out = path.resolve(folder ?? "/tmp/sports-car");
mkdirSync(out, { recursive: true });
const W = 1920, H = 1080;
// the car is built in satin grey primer before the finish washes on
const CLAY = "#4A4D52", CLAY_MATERIAL = "glossy-plastic";
// the long bank of light hung over the car (stage)
const BANK = { kind: "box", frame: { x: 760, y: 330, width: 400, height: 20 }, depth: 0.14, height: 0.05, material: "light", color: "#FFFFFF" };
const log = (...a) => console.log(new Date().toISOString().slice(11, 19), ...a);
const photonz = await connect("sports-car");
const { call } = photonz;
const FILE = path.join(out, "car.photonz");
const memory = () => { try { return Math.round(execSync("ps ax -o rss,command | grep 'Photonz Probe.app/Contents/MacOS' | grep -v -e grep -e mcp | sort -rn | head -1").toString().trim().split(/\s+/)[0] / 1024); } catch { return 0; } };
const median = (list) => [...list].sort((a, b) => a - b)[list.length >> 1];

if (mode === "build") await build(); else if (mode === "tidy") await retidy(); else await film();
photonz.close();

// ---- build -----------------------------------------------------------------

async function build() {
  const only = valueOf("--only")?.split(",");
  const made = (await call("new_video", { width: W, height: H, seconds: LENGTH })).json;
  const document = made.video?.id ?? made.id;
  const spare = (await call("new_video", { width: 320, height: 180, seconds: 2 })).json.video.id;
  const scratch = async (a) => (await call("model_solid", { document: spare, ...a })).json;
  let layer;
  const diary = [], parts = {}, redraws = [];
  let stage = "", count = 0;
  const send = async (a) => {
    const t = Date.now();
    const answer = (await call("model_solid", { document, ...(layer ? { layer } : { name: "Sports car", color: CLAY, material: CLAY_MATERIAL, frame: { x: W * 0.1, y: H * 0.2, width: W * 0.8, height: H * 0.6 } }), ...a })).json;
    answer.ms = Date.now() - t;
    if (!layer) { layer = answer.layer; await call("trim", { document, clip: layer, toSeconds: LENGTH }); }
    const kinds = [...new Set([...(a.steps ?? []).map((s) => s.cage ? `cage ${s.do}` : ["cutPanel", "thicken", "followPath", "pushPull", "surface", "soften", "only"].find((k) => k in s)).filter(Boolean), ...(a.arrange ?? []).map((s) => `arrange ${s.do}`)])];
    diary.push({ stage, part: a.part ?? a.arrange?.[0]?.part, kinds, ms: answer.ms });
    return answer;
  };
  const note = (p, answer) => {
    for (const part of answer.parts ?? []) {
      if (parts[part.name]) { parts[part.name].bounds = part.bounds; continue; }
      parts[part.name] = { group: part.group ?? p.group, look: p.look ?? "paint", from: p.from, stage: p.stage, bounds: part.bounds, faces: part.faces };
    }
    count = answer.parts?.length ?? count;
    for (const at of [50, 150]) if (count >= at && !redraws.some((r) => r.at === at)) redraws.push({ at });
  };
  const measure = async (r) => {
    if (r.ms) return;
    const list = [];
    for (let i = 0; i < 4; i++) { await call("set_layer", { document, layer, swing: -30 - i }); const t = Date.now(); await call("render_picture", { document, maxSize: 1920 }); list.push(Date.now() - t); }
    Object.assign(r, { parts: count, ms: median(list), memoryMB: memory() });
    log(`redraw with ${count} parts: ${r.ms} ms, memory ${r.memoryMB} MB`);
  };
  const pieces = allPieces(only), stages = {};
  let failed = 0, panelled = false, report;
  for (const p of pieces) {
    stage = p.stage;
    const t = Date.now();
    try {
      if (p.panel) {
        if (panelled) continue;
        panelled = true;
        report = await buildPanels({ send, scratch, log });
        writeFileSync(path.join(out, "panels.json"), JSON.stringify(report, null, 1));
        const answer = await send({ arrange: [{ do: "hide", part: "Skin" }] });
        for (const q of pieces.filter((q) => q.panel)) note(q, { parts: (answer.parts ?? []).filter((a) => a.name === q.name) });
        failed += pieces.filter((q) => q.panel).length - report.length;
      } else {
        const answer = p.rings
          ? await (async () => { let a = (await buildRings({ send, scratch, name: p.name, group: p.group, rings: p.rings, levels: [1, 2] })).answer; if (p.arrange) a = await send({ arrange: p.arrange }); return a; })()
          : await send({ part: p.name, group: p.group, steps: p.steps, ...(p.arrange ? { arrange: p.arrange } : {}) });
        note(p, answer);
      }
      stages[stage] = (stages[stage] ?? 0) + Date.now() - t;
      for (const r of redraws) await measure(r);
    } catch (e) {
      failed++;
      log(`FAILED ${p.name}: ${e.message.slice(-300)}`);
    }
  }
  if (!only) await tidy(send);
  const last = { at: "all" }; await measure(last); redraws.push(last);
  writeFileSync(path.join(out, "parts.json"), JSON.stringify({ layer, parts }, null, 1));
  const slow = [...diary].sort((a, b) => b.ms - a.ms).slice(0, 8);
  writeFileSync(path.join(out, "diary.json"), JSON.stringify({ stages, redraws, calls: diary.length, medianMS: median(diary.map((d) => d.ms)), slow, diary }, null, 1));
  log(`built ${Object.keys(parts).length} parts in ${diary.length} calls, ${failed} failed; stages ${JSON.stringify(stages)}`);
  log("slowest", slow.map((d) => `${d.part} ${d.kinds.join("+")} ${d.ms} ms`).join("; "));
  await call("run_command", { document, command: "save_as", arguments: { path: FILE } });
}

/** Every panel in its own group, and groups inside groups, the way a car is
 *  put together. */
async function tidy(send) {
  const groups = new Set(allPieces().filter((p) => !p.panel).map((p) => p.group));
  const into = async (parts, name) => {
    const move = groups.has(name) ? { do: "regroup", part: parts, into: name } : { do: "group", part: parts, name };
    await send({ arrange: [move] }).then(() => groups.add(name), (e) => log(`group ${name}: ${e.message.slice(-200)}`));
  };
  const own = {};
  for (const p of allPieces().filter((p) => p.panel)) (own[p.group] ??= []).push(p.name);
  for (const [group, names] of Object.entries(own)) await into(names, group);
  groups.add("Body"); // the skin's own
  for (const [name, inside] of Object.entries(TREE)) await into(inside, name);
}

async function opened() {
  const document = (await call("open_document", { path: FILE })).json.id;
  const info = (await call("read_document", { document })).json;
  return { document, layer: info.layers.find((l) => l.name === "Sports car").id };
}

async function retidy() {
  const { document, layer } = await opened();
  let answer;
  await tidy(async (a) => { answer = (await call("model_solid", { document, layer, ...a })).json; return answer; });
  const kept = JSON.parse(readFileSync(path.join(out, "parts.json"), "utf8"));
  for (const part of answer.parts ?? []) if (kept.parts[part.name]) kept.parts[part.name].bounds = part.bounds;
  writeFileSync(path.join(out, "parts.json"), JSON.stringify(kept, null, 1));
  await call("run_command", { document, command: "save_as", arguments: { path: FILE } });
  log("groups:", [...new Set((answer.parts ?? []).map((p) => p.group))].join(", "));
}

// ---- film ------------------------------------------------------------------

async function film() {
  const { parts } = JSON.parse(readFileSync(path.join(out, "parts.json"), "utf8"));
  delete parts.Skin; // what every panel was cut from, hidden
  for (const p of allPieces()) if (parts[p.name]) Object.assign(parts[p.name], { group: p.group, look: p.look ?? "paint", from: p.from });
  const { document, layer } = await opened();
  await call("trim", { document, clip: layer, toSeconds: LENGTH }).catch(() => {}); // the film's length is the film's to say
  const times = { key: [], frame: [] };
  const key = async (part, property, keys, extra = {}) => {
    const t = Date.now();
    await call("key_part", { document, layer, part, property, keys, replace: true, ...extra }).catch((e) => log(`key ${part} ${property}: ${e.message.slice(-220)}`));
    times.key.push(Date.now() - t);
  };

  // each unit (a part, or a group that comes in whole) flies in and seats
  const LAND = "cubic-bezier(0.3, 0.1, 0.2, 1)";
  const units = new Map();
  for (const [name, v] of Object.entries(parts)) { const u = unitOf(name, v); if (!units.has(u)) units.set(u, { ...v, names: [] }); units.get(u).names.push(name); }
  const missing = [...units.keys()].filter((u) => !ARRIVALS(units).has(u));
  if (missing.length) log("no arrival for", missing.join(", "));
  for (const [unit, { start, run, from }] of ARRIVALS(units)) {
    const v = units.get(unit);
    await key(unit, "opacity", [{ seconds: 0, value: 0, curve: "Hold" }, { seconds: start, value: 0, curve: "Ease in out" }, { seconds: start + run * 0.45, value: 100 }]);
    await key(unit, "move", [{ seconds: 0, value: from, curve: "Hold" }, { seconds: start, value: from, curve: LAND }, { seconds: start + run, value: [0, 0, 0] }]);
    if (/^Wheel [FR]/.test(unit)) {
      // a wheel spins onto its hub as it slides on, the way a wheel gun seats it
      const x = /F[LR]/.test(unit) ? 1.36 : -1.32, k = / .R/.test(unit) ? 1 : -1;
      await key(unit, "turn", [{ seconds: 0, value: -260 * k, curve: "Hold" }, { seconds: start, value: -260 * k, curve: LAND }, { seconds: start + run, value: 0 }], { hinge: { from: [wheelX(v, x), 0.345, 0], to: [wheelX(v, x), 0.345, k] } });
    }
  }
  for (const [unit, o] of Object.entries(OPENINGS)) {
    await key(unit, "turn", [{ seconds: 0, value: 0, curve: "Hold" }, { seconds: o.at[0], value: 0, curve: "Ease in out" }, { seconds: o.at[1], value: o.angle, curve: "Hold" }, { seconds: o.at[2], value: o.angle, curve: "Ease in out" }, { seconds: o.at[3], value: 0 }], { hinge: o.hinge });
  }
  log(`keyed ${units.size} arrivals; median key call ${median(times.key)} ms, memory ${memory()} MB`);
  // the materials wash over the primer, nose first; the lamps stay dark until the end
  for (const [name, v] of Object.entries(parts)) {
    const look = LOOKS[v.look];
    const cx = (v.bounds.min[0] + v.bounds.max[0]) / 2, lamp = look.material === "light" && v.look !== "screen";
    const t = WASH.from + (WASH.to - WASH.run - WASH.from) * Math.min(1, Math.max(0, (2.35 - cx) / 4.6));
    // glass clears in half the time: it passes through a haze on the way
    const run = /glass/.test(look.material) ? WASH.run / 2 : WASH.run;
    const dark = v.look === "tail" ? "#4A0806" : "#34373C";
    await key(name, "material", [{ seconds: t, value: CLAY_MATERIAL, curve: "Ease in out" }, { seconds: t + run, value: lamp ? "glossy-plastic" : look.material, ...(lamp ? { curve: "Hold" } : {}) }, ...(lamp ? [{ seconds: LAMPS.at, value: "glossy-plastic", curve: "Ease in out" }, { seconds: LAMPS.at + LAMPS.run, value: "light" }] : [])], /glass|light/.test(look.material) && look.finish ? { finish: look.finish } : {});
    if (look.color) await key(name, "color", [{ seconds: t, value: CLAY, curve: "Ease in out" }, { seconds: t + run, value: lamp ? dark : look.color }, ...(lamp ? [{ seconds: LAMPS.at, value: dark, curve: "Ease in out" }, { seconds: LAMPS.at + LAMPS.run, value: look.color }, ...(v.look === "lamp" ? [{ seconds: LAMPS.dip, value: look.color, curve: "Ease in out" }, { seconds: LAMPS.dip + LAMPS.dipRun, value: LAMPS.dipped }] : [])] : [])]);
  }
  log("washed");
  await settings(document, layer);
  await stage(document, layer);

  if (args.includes("--views")) {
    await call("set_playhead", { document, seconds: LENGTH - 0.1 });
    for (const [name, tip, swing] of [["front34", 9, -50], ["side", 4, 0], ["rear34", 13, 130], ["front", 7, -86], ["rear", 8, 88], ["top", 60, -20]]) {
      await call("set_layer", { document, layer, tip: 0, swing });
      await call("fly_camera", { document, bank: 0, arc: 0, stops: [0, LENGTH].map((seconds) => ({ seconds, layer, tip, fill: 0.86 })) });
      await shoot(document, LENGTH - 0.1, `view-${name}`, times);
    }
  }
  // the car turns on the floor as on a turntable and never tips; how high it
  // is seen from is the camera's
  await call("set_layer", { document, layer, tip: 0, swing: SWING[0][1] });
  await call("set_keys", { document, layer, property: "rotationY", replace: true, keys: SWING.map(([seconds, value]) => ({ seconds, value, curve: "Auto" })) })
    .catch(async () => call("set_keys", { document, layer, property: "rotationY", replace: true, keys: SWING.map(([seconds, value]) => ({ seconds, value, curve: "Ease in out sine" })) }));
  // where the car's middle stands in the room, as the app has it
  // (a point's depth is said from the wall's stand-off, and read with it on)
  await call("fly_camera", { document, stops: [{ seconds: 0, layer, fill: 0.05 }, { seconds: LENGTH, x: W / 2, y: H / 2, z: 0, width: 100, height: 100 }] });
  const [middle, zero] = (await call("read_document", { document })).json.camera.flight.stops;
  middle.z -= zero.z;
  await call("read_document", { document }).then((r) => log("stands", JSON.stringify(r.json.camera.flight.stops[0])));
  await call("fly_camera", { document, bank: 0, arc: 0, creep: 0, ease: 0.5, stops: STOPS.map((s) => stopAt(s, layer, parts, middle)) }).catch((e) => log("camera:", e.message.slice(-300)));
  if (args.includes("--music")) await score(document);
  await call("run_command", { document, command: "save_as", arguments: { path: path.join(out, "film.photonz") } }).catch((e) => log("save:", e.message.slice(-200)));
  for (const s of valueOf("--frames")?.split(",").map(Number) ?? []) await shoot(document, s, `frame-${s.toFixed(2).padStart(5, "0")}`, times);
  if (times.frame.length) log(`frames: median ${median(times.frame)} ms`);
  const kind = valueOf("--export");
  if (kind) {
    const file = path.join(out, `sports-car-build${kind === "draft" ? "-draft" : ""}.mp4`), t = Date.now();
    await call("export", { document, format: "mp4", path: file, ...(kind === "draft" ? { draft: true, size: "480p" } : { size: "1080p", quality: "high" }) }, 7_200_000);
    log(`exported ${file} in ${Math.round((Date.now() - t) / 1000)} s`);
  }
  log("memory", memory(), "MB; done");
}
function CAR_FRAME(q = 0.36) { return { x: W * (1 - 0.8 * q) / 2, y: H * 0.55, width: W * 0.8 * q, height: H * 0.6 * q }; }

/** The score, of what the picture is made of: metal, machines, a held
 *  breath, then the colour on its biggest moment. */
async function score(document) {
  const t = Date.now(), kept = path.join(out, "music.json");
  // a score made once is kept: a new take of the film is the same film
  if (existsSync(kept)) {
    const { takes, placed } = JSON.parse(readFileSync(kept, "utf8"));
    await call("add_clip", { document, path: takes.find((m) => m.take === placed.take).file, seconds: 0, untilSeconds: LENGTH });
    return level(document);
  }
  const made = (await call("make_music", {
    document, bpm: 92, takes: 3, peakSeconds: WASH.from + 0.4, seconds: LENGTH,
    prompt: "dark cinematic score for precision engineering: struck metal, ratchets and machine ticks as percussion, deep analog bass pulse, low strings slowly rising, a wide warm brass and string swell at the reveal, then calm and confident to the end, no vocals, no pop, no catchy synth hook",
  }, 3_600_000)).json;
  writeFileSync(path.join(out, "music.json"), JSON.stringify(made, null, 1));
  await level(document);
  log(`music in ${Math.round((Date.now() - t) / 1000)} s`, JSON.stringify(made).slice(0, 600));
}

/** Played down to what a film is heard at, about -14 LUFS. */
async function level(document) {
  const { tracks } = (await call("read_document", { document })).json;
  await call("set_sound", { document, layer: tracks.flatMap((t) => t.clips).find((c) => c.kind === "sound").layer, volumeDB: -1.6 });
}

/** A camera stop: the whole car, or a place on it (`near`, in the car's own
 *  metres) where the turning car has it at that moment. */
function stopAt({ near, width, ...s }, layer, parts, middle) {
  if (!near) return { layer, hold: 0, ...s };
  const box = [0, 1, 2].map((i) => { const v = Object.values(parts).map((p) => p.bounds); return [Math.min(...v.map((b) => b.min[i])), Math.max(...v.map((b) => b.max[i]))]; });
  // Canvas points a metre of the car: it is stood as big as keeps every turn
  // of it in its frame, which no tool answers; read off a rendered frame.
  const scale = 62;
  const a = SWING.find(([t]) => t === s.seconds)[1] * Math.PI / 180;
  const [x, y, z] = near.map((v, i) => v - (box[i][0] + box[i][1]) / 2);
  return { hold: 0, ...s, x: middle.x + scale * (x * Math.cos(a) + z * Math.sin(a)), y: middle.y - scale * y, z: middle.z + scale * (z * Math.cos(a) - x * Math.sin(a)),
    width: width * scale, height: width * scale * 0.3, fill: 1 };
}
function wheelX(v, x) { return v.bounds ? (v.bounds.min[0] + v.bounds.max[0]) / 2 : x; }

/** How much flake the paint has: a key says only which material, and takes
 *  its settings from the model's own. Every part is keyed, so the model's own
 *  shows nowhere. */
async function settings(document, layer) {
  await call("set_model", { document, layer, material: "car-paint", finish: { flake: 0.22, gloss: 1 } }).catch((e) => log("finish:", e.message.slice(-300)));
}

/** A dark studio: one black sheet, floor and wall, swept up behind the car,
 *  and a photographer's soft boxes. The room is as tall as the canvas, so the
 *  car stands small in it and the camera flies in close: a low camera then
 *  never sees over the top of the wall. */
async function stage(document, layer) {
  await call("set_layer", { document, layer, ...CAR_FRAME() });
  await call("set_light", { document, on: true, setup: "studio", altitude: 28, angle: 100, strength: 0.15, environmentStrength: 1.3, environmentTurn: 90, floorSweep: 0.6, floorColor: "#0E0F11" });
  // and a long bank of light hung over the car, out of every shot: what the
  // glass and the paint have to mirror
  await call("add_solid", { document, name: "Overhead light", seconds: 0, lengthSeconds: LENGTH, ...BANK });
  // a long lens, as cars are photographed, set before the camera is flown:
  // a flight is framed for the lens it was set with
  await call("set_camera", { document, focalLength: 85, bloom: 3 });
}

async function shoot(document, seconds, name, times) {
  const t = Date.now(), { image } = await call("video_frame", { document, seconds, maxSize: W });
  times.frame.push(Date.now() - t);
  if (image) writeFileSync(path.join(out, `${name}.png`), Buffer.from(image.data, "base64"));
}
