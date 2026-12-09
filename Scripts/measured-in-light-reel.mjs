#!/usr/bin/env node
// "Measured in light": the Photonz reel of the commercial-VFX set, made the way
// an agent makes one, through the MCP bridge on the probe. One dark slab, one
// real spot light sweeping across raised aluminium measuring marks through
// dusty air, a glass rib, and the Photonz wordmark at the end. Treatment:
// queue/reels/treatments/photonz-measured-in-light.md. Task
// `sizzle-reels-that-compete-with-commercial-vfx-or`.
//
//   node Scripts/measured-in-light-reel.mjs <out-folder> [--frames 2,6,12] [--sheet] [--export] [--no-music] [--one-light] [--save <file.photonz>]
//
// Builds the edit in a new video on the probe, then saves the frames asked for
// (<out>/f-<t>.png), a contact sheet (<out>/sheet.png) and/or the MP4
// (<out>/measured-in-light.mp4). The probe must be built (Scripts/probe-app.sh).

import { spawn } from "node:child_process";
import { mkdirSync, writeFileSync } from "node:fs";
import path from "node:path";
import { fileURLToPath } from "node:url";

const repo = path.resolve(path.dirname(fileURLToPath(import.meta.url)), "..");
const args = process.argv.slice(2);
const flag = (name) => args.includes(name);
const valueOf = (name) => { const i = args.indexOf(name); return i >= 0 ? args[i + 1] : undefined; };
const out = path.resolve(args.find((a, i) => !a.startsWith("--") && !["--frames", "--size", "--save"].includes(args[i - 1])) ?? "/tmp/measured-in-light");
mkdirSync(out, { recursive: true });

const bridge = spawn(path.join(repo, "Scripts/photonz-mcp.sh"), [], {
  env: { ...process.env, PHOTONZ_APP: "probe" },
  stdio: ["pipe", "pipe", "inherit"],
});
let buffered = "";
const waiting = new Map();
let nextID = 1;
bridge.stdout.on("data", (chunk) => {
  buffered += chunk;
  let newline;
  while ((newline = buffered.indexOf("\n")) >= 0) {
    const line = buffered.slice(0, newline);
    buffered = buffered.slice(newline + 1);
    if (!line.trim()) continue;
    const message = JSON.parse(line);
    waiting.get(message.id)?.(message);
    waiting.delete(message.id);
  }
});
function rpc(method, params, patience = 300_000) {
  const id = nextID++;
  bridge.stdin.write(JSON.stringify({ jsonrpc: "2.0", id, method, params }) + "\n");
  return new Promise((resolve, reject) => {
    const timer = setTimeout(() => reject(new Error(`${method} ${params?.name ?? ""} timed out`)), patience);
    waiting.set(id, (message) => { clearTimeout(timer); resolve(message); });
  });
}
async function call(name, args = {}, patience) {
  const answer = await rpc("tools/call", { name, arguments: args }, patience);
  const parts = answer.result?.content ?? [];
  const text = parts.find((part) => part.type === "text")?.text ?? "";
  if (answer.error || answer.result?.isError) throw new Error(`${name} ${JSON.stringify(args)}: ${answer.error?.message ?? text}`);
  const image = parts.find((part) => part.type === "image");
  let json; try { json = JSON.parse(text); } catch { json = text; }
  return { json, image };
}
const must = async (name, a, p) => (await call(name, a, p)).json;
const idOf = (made) => made?.layer ?? made?.id ?? made?.clip ?? made?.layers?.[0];

const W = 1920, H = 1080, LENGTH = 32, MARKS_END = 24.85;
const ALU = "#C4CAD3";

try {
  await rpc("initialize", { protocolVersion: "2025-06-18", capabilities: {}, clientInfo: { name: "measured-in-light", version: "1" } });
  const made = await must("new_video", { width: W, height: H, seconds: LENGTH });
  const doc = made.video?.id ?? made.document ?? made.id;
  console.log("new_video:", JSON.stringify(made).slice(0, 200));
  const on = (extra) => ({ document: doc, ...extra });

  // The slab: the set, a smoked dark glass that fills the frame.
  const slab = idOf(await must("add_shape", on({ shape: "rectangle", frame: { x: 0, y: 0, width: W, height: H },
    fill: "#111419", name: "Slab", seconds: 0, lengthSeconds: LENGTH })));

  const marks = [];
  // A solid piece of the redline: drawn, then pushed back into brushed aluminium.
  async function bar(name, frame, depth, extra = {}) {
    const id = idOf(await must("add_shape", on({ shape: "rectangle", frame, fill: ALU, cornerRadius: extra.radius ?? Math.min(frame.width, frame.height) / 2, name, seconds: 0, lengthSeconds: MARKS_END })));
    await must("extrude", on({ layer: id, look: "brushed", depth: extra.solid ?? 26, ...(extra.extrude ?? {}) }));
    await must("set_layer", on({ layer: id, depth, swing: 0, tip: 0 }));
    marks.push(id);
    return id;
  }
  async function word(name, text, x, y, size, depth, extra = {}) {
    const id = idOf(await must("add_text", on({ text, x, y, fontSize: size, weight: 600, color: extra.color ?? ALU, shadow: false,
      fontName: "SF Pro Display", name, seconds: 0, lengthSeconds: MARKS_END, tracking: -0.02 })));
    await must("extrude", on({ layer: id, look: extra.look ?? "brushed", ...(extra.extrude ?? {}) }));
    // A look turns the solid (swing -22, tip 12); marks lie flat on the slab.
    await must("set_layer", on({ layer: id, depth, swing: 0, tip: 0 }));
    marks.push(id);
    return id;
  }

  // Depth: under a real light a piece of depth 0 stands about 76 pt off the
  // slab, and a solid whose front stands closer than its own thickness sinks
  // into the wall and is not drawn at all, so the marks sit at -44 to -52:
  // just off the slab, short shadows that still swing with the light.
  // Mark 1: the |<- 240 ->| bracket across the upper left of the slab.
  const tickL = await bar("Bracket left", { x: 220, y: 250, width: 18, height: 150 }, -44);
  const span1 = await bar("Bracket span", { x: 238, y: 317, width: 636, height: 16 }, -44);
  const tickR = await bar("Bracket right", { x: 874, y: 250, width: 18, height: 150 }, -44);
  const n240 = await word("240", "240", 470, 120, 150, -52);
  // Mark 2: an 8 pt gap between two blocks, lower left.
  const blockA = await bar("Block A", { x: 330, y: 640, width: 220, height: 220 }, 40, { solid: 40, radius: 22 });
  const blockB = await bar("Block B", { x: 574, y: 640, width: 220, height: 220 }, 40, { solid: 40, radius: 22 });
  const n8 = await word("8", "8", 536, 470, 120, -52);
  // The glass rib the beam passes behind.
  const rib = idOf(await must("add_shape", on({ shape: "rectangle", frame: { x: 1060, y: 170, width: 84, height: 740 }, fill: "#E6F0FF",
    cornerRadius: 42, name: "Glass rib", seconds: 0, lengthSeconds: MARKS_END })));
  await must("extrude", on({ layer: rib, look: "glass", depth: 60 }));
  await must("set_layer", on({ layer: rib, depth: 150, swing: 0, tip: 0 }));
  marks.push(rib);
  // Mark 3: a corner radius, right of the rib.
  const card = await bar("Card", { x: 1300, y: 300, width: 460, height: 520 }, 30, { solid: 30, radius: 72 });
  const r24 = await word("r 24", "r 24", 1420, 150, 110, -52);

  // The end card: the wordmark on the slab, lit by the last sweep.
  const mark = idOf(await must("add_text", on({ text: "Photonz", x: 560, y: 380, fontSize: 230, weight: 700, color: "#E4E8EE", shadow: false,
    fontName: "SF Pro Display", name: "Wordmark", seconds: 25.0, lengthSeconds: LENGTH - 25.0, tracking: -0.03 })));
  await must("extrude", on({ layer: mark, look: "brushed" }));
  await must("set_layer", on({ layer: mark, depth: -44, swing: 0, tip: 0 }));
  const line = idOf(await must("add_text", on({ text: "Measure anything.", x: 700, y: 720, fontSize: 64, weight: 500, color: "#AEB6C2", shadow: false,
    fontName: "SF Pro Display", name: "Line", seconds: 27.5, lengthSeconds: LENGTH - 27.5, tracking: 0.01 })));
  // Depth 0 still stands a piece about 76 pt off the wall under a real light
  // (LitStage.standardLift), so a flat line would throw a full copy of itself
  // as a shadow; this lays it on the slab.
  await must("set_layer", on({ layer: line, depth: -68 }));
  // The marks leave and the wordmark arrives while the light is out: under a
  // real light an extruded solid ignores its opacity keys, so a fade would
  // not show (filed as its own task).
  await must("set_keys", on({ layer: line, property: "opacity", keys: [{ seconds: 27.5, value: 0 }, { seconds: 28.4, value: 100 }] }));

  // One light: a hard spot low on the left that sweeps the slab left to right,
  // opens into a broad soft light for the reveal, and sweeps the wordmark once more.
  await must("set_light", on({ kind: "spot", angle: 175, altitude: 22, softness: 0.12, strength: 0.9, haze: 0.3, dust: 0.3,
    shaftColor: "#F3F6FF", shadowColor: "#05070A" }));
  // Pass 3 (task a-lit-set-in-a-document-gets-a-key-and-a-rim-lig): a cool
  // rim light raking in from the right and the slab stood on black glass at
  // the foot of the lowest mark, so every mark throws a second shadow and
  // mirrors in the floor. --one-light shoots pass 2.
  if (!flag("--one-light")) {
    await must("set_light", on({ cone: 30, rim: true, rimAngle: 15, rimAltitude: 30, rimStrength: 0.45, rimColor: "#BFD4FF",
      floor: "mirror", floorColor: "#06070A" }));
  }
  // Altitude 36 to 42 for the sweep: lower read as ghost copies of the type
  // to the blind judge (pass 1), higher loses the raking gleam.
  const light = [
    [0, 178, 34, 0.18, 0.85], [4, 160, 38, 0.18, 0.9], [9, 128, 40, 0.18, 0.9], [14, 70, 40, 0.18, 0.9],
    [20, 30, 40, 0.18, 0.9], [22.6, 95, 60, 0.6, 1.0], [24.1, 118, 55, 0.55, 0.95], [24.7, 130, 40, 0.4, 0.02],
    [25.4, 174, 40, 0.14, 0.02], [26.6, 166, 40, 0.14, 0.95], [29.4, 62, 44, 0.16, 1.0], [31, 92, 60, 0.3, 1.0],
  ];
  for (const [seconds, angle, altitude, softness, strength] of light) {
    await must("set_light", on({ seconds, angle, altitude, softness, strength, ease: "easeInAndOut" }));
  }

  // The camera: low push along the slab, macro slide on the bracket with a
  // focus pull, a whip to the rib, an orbit round it, a crane out for the
  // reveal and a slow push on the wordmark.
  await must("set_camera", on({ reset: true }));
  await must("set_camera", on({ shutter: 180, blur: 10, perspective: 50 }));
  // Shots with hard cuts between them (judge, pass 1: "break the single 32 s
  // drifting shot into cuts"). A key eased "hold" keeps its framing until the
  // next key and then jumps: a cut on the camera, Premiere's Hold. Keys under
  // a frame apart merge into one, so the hold key sits 0.05 s before the cut.
  const cam = [
    // seconds, x, y, depth, tip, swing, curve, ease
    [0, -560, -120, 520, 24, -8, "Linear"],
    [3.95, -430, -200, 600, 16, -4, "Ease in out", "hold"],
    [4.0, -330, -300, 780, 8, -10, "Linear"],
    [8.6, -150, -220, 720, 10, 6, "Ease in out"],
    [9.4, -470, 260, 620, 8, 4, "Ease out expo"],
    [12.55, -360, 240, 650, 6, -2, "Ease in out", "hold"],
    [12.6, 140, -10, 540, 4, -16, "Linear"],
    [16.4, 120, 40, 600, 8, 14, "Ease in out sine"],
    [19.75, 260, -40, 560, 4, -12, "Ease in out sine", "hold"],
    [19.8, 0, 0, 300, 32, 0, "Linear"],
    [24.6, 0, 0, 0, 22, 0, "Ease in out"],
    [25.6, 0, 0, 40, 18, 0, "Ease in out"],
    [32, 0, 10, 220, 6, 0, "Ease out"],
  ];
  for (const [seconds, x, y, depth, tip, swing, curve, ease] of cam) {
    await must("set_camera", on({ seconds, x, y, depth, tip, swing, curve, ...(ease ? { ease } : {}) }));
  }
  // Focus: the bracket's tick, then the 240 behind it; the 8; the rib; the wordmark.
  const focus = [[0, tickL], [4.6, tickL], [6.6, n240], [9.4, n8], [12.6, n8], [14.6, rib], [19.6, rib], [24.6, card], [26.4, mark]];
  for (const [seconds, layer] of focus) await must("set_camera", on({ seconds, focusOn: layer }));
  await must("set_camera", on({ seconds: 20, blur: 10 }));
  await must("set_camera", on({ seconds: 24.6, blur: 2 }));
  await must("set_camera", on({ seconds: 27, blur: 1 }));
  await must("set_camera", on({ bloom: 12, halation: 10 }));

  if (!flag("--no-music")) {
    const music = await must("make_music", on({ prompt: "minimal and exact, a soft tick on the beat over a low sustained pad, the pad opening into a wide warm chord at the reveal, premium product film",
      peakSeconds: 22.5, seconds: LENGTH, takes: 2 }), 590_000);
    console.log("music:", JSON.stringify(music).slice(0, 400));
  }

  console.log("document:", doc);
  // Saved as a project, so a walk can open the same edit and play it
  // (Scripts/playtest/a-real-light-video-plays-moving-walk.json).
  if (valueOf("--save")) {
    await must("run_command", on({ command: "save_as", arguments: { path: path.resolve(valueOf("--save")) } }));
    console.log("saved:", path.resolve(valueOf("--save")));
  }
  const frames = (valueOf("--frames") ?? "").split(",").filter(Boolean).map(Number);
  for (const seconds of frames) {
    const { image } = await call("video_frame", on({ seconds, maxSize: 960 }), 300_000);
    const file = path.join(out, `f-${seconds}.png`);
    writeFileSync(file, Buffer.from(image.data, "base64"));
    console.log("frame:", file);
  }
  if (flag("--sheet")) {
    const { image } = await call("contact_sheet", on({ count: 16, columns: 4, cellWidth: 400 }), 590_000);
    writeFileSync(path.join(out, "sheet.png"), Buffer.from(image.data, "base64"));
    console.log("sheet:", path.join(out, "sheet.png"));
  }
  if (flag("--export")) {
    const file = path.join(out, "measured-in-light.mp4");
    const t0 = Date.now();
    await must("export", on({ format: "mp4", path: file, quality: "high", ...(valueOf("--size") ? { size: valueOf("--size") } : {}) }), 7_000_000);
    console.log(`wrote ${file} in ${((Date.now() - t0) / 1000).toFixed(0)} s`);
  }
} catch (error) {
  console.error(String(error.message ?? error));
  process.exitCode = 1;
}
bridge.kill();
