#!/usr/bin/env node
// One product-shot beat made the way an agent makes one, through the MCP
// bridge on the probe: our own capture of Photonz as a window turned in space
// on a pastel set, and a pointer clicking into its prompt and then its send
// button. The reference it is held against is Microsoft Designer's Image
// Creator beat (task `product-shots-that-look-rendered-ui-as-physical`).
//
//   node Scripts/product-shot-reel.mjs <out-folder> --before   the pointer a person can draw today: a path, keyed across
//   node Scripts/product-shot-reel.mjs <out-folder> --after    add_pointer: the product-shot pointer
//   node Scripts/product-shot-reel.mjs <out-folder> --plate    no pointer, for the bar to subtract
//   node Scripts/product-shot-reel.mjs <out-folder> --after --capture <png>
//   node Scripts/product-shot-reel.mjs <out-folder> --lit      --after in the scene look: one light the
//                                                          window and props cast from, rounded props,
//                                                          depth of field, the light swinging a little
//   node Scripts/product-shot-reel.mjs <out-folder> --solid    --lit with real geometry: every prop a plain
//                                                          shape extruded into a bevelled solid (extrude),
//                                                          and the headline under the window extruded too
//   node Scripts/product-shot-reel.mjs <out-folder> --lit --glass   the window made a pane of glass
//                                                          (add_effect glass): a lit edge, rim and sheen
//   ...add --swing-in to turn the window the reference's way, its right edge toward the camera
//
// Writes <out>/<before|after>.mp4 and <out>/<before|after>.json (where the
// clicks are, in canvas points and seconds, for the bar to measure).
// The probe must be built (Scripts/probe-app.sh); the bridge starts it.

import { spawn } from "node:child_process";
import { mkdirSync, writeFileSync } from "node:fs";
import os from "node:os";
import path from "node:path";
import { fileURLToPath } from "node:url";

const repo = path.resolve(path.dirname(fileURLToPath(import.meta.url)), "..");
const args = process.argv.slice(2);
const solid = args.includes("--solid");
const lit = args.includes("--lit") || solid;
// Lit, the window stands this far in front of the set, so the light has a gap to cast across.
const windowDepth = lit ? 140 : 0;
const after = args.includes("--after") || lit;
const plate = args.includes("--plate");
const captureAt = args.indexOf("--capture");
const capture = captureAt >= 0 ? args[captureAt + 1]
  : path.join(os.homedir(), "Movies/Photonz Sizzle Masters/product-shots/ours/photonz-ask.png");
const out = path.resolve(args.find((a, i) => !a.startsWith("--") && args[i - 1] !== "--capture") ?? "/tmp/product-shot");
mkdirSync(out, { recursive: true });
const glass = args.includes("--glass");
const swingIn = args.includes("--swing-in");
const label = (plate ? "plate" : solid ? "solid" : lit ? "lit" : after ? "after" : "before")
  + (glass ? "-glass" : "") + (swingIn ? "-swing-in" : "");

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
async function must(name, args = {}, patience) {
  const answer = await rpc("tools/call", { name, arguments: args }, patience);
  const text = answer.result?.content?.find((part) => part.type === "text")?.text ?? "";
  if (answer.error || answer.result?.isError) throw new Error(`${name} ${JSON.stringify(args)}: ${answer.error?.message ?? text}`);
  try { return JSON.parse(text); } catch { return text; }
}
const idOf = (made) => made?.layer ?? made?.id ?? made?.clip ?? made?.layers?.[0];

// The frame, the set and the window.
const W = 1920, H = 1080, LENGTH = 4.2;
// The capture is 2560 x 1680; drawn 1400 wide. Lit, it stands forward and
// the camera sees it bigger, so it is drawn smaller to fill the same frame.
const capW = 2560, capH = 1680, drawnW = lit ? 1240 : 1400, k = drawnW / capW, drawnH = capH * k;
const box = { x: (W - drawnW) / 2, y: (H - drawnH) / 2 + 10, width: drawnW, height: drawnH };
// The window drifts a little as the shot plays, the way the reference's camera does.
// --swing-in turns it the way the Designer reference does: the right edge
// toward the camera, so its right side and lower edge show their thickness.
const swingFrom = swingIn ? -22 : 22, swingTo = swingIn ? -14 : 14, tip = 12;
// Two clicks: into the prompt, then the send button (capture pixels).
const spots = [
  { seconds: 1.25, x: 2255, y: 555 },
  { seconds: 2.75, x: 2500, y: 555 },
];

// Where a spot on the window lands on screen at a moment: the layer turned
// about its middle (tip, then swing) and seen through the default camera
// (45 degree angle of view), as Space3D.swift does it.
function swingAt(seconds) {
  const t = Math.min(1, Math.max(0, seconds / LENGTH));
  const eased = t < 0.5 ? 2 * t * t : 1 - Math.pow(-2 * t + 2, 2) / 2;
  return swingFrom + (swingTo - swingFrom) * eased;
}
function projected(spot) {
  const px = box.x + spot.x * k, py = box.y + spot.y * k;
  const cx = box.x + box.width / 2, cy = box.y + box.height / 2;
  const a = tip * Math.PI / 180, b = swingAt(spot.seconds) * Math.PI / 180;
  // rx then ry, about the middle.
  let x = px - cx, y = py - cy, z = 0;
  const y1 = Math.cos(a) * y - Math.sin(a) * z, z1 = Math.sin(a) * y + Math.cos(a) * z;
  const x2 = Math.cos(b) * x + Math.sin(b) * z1, z2 = -Math.sin(b) * x + Math.cos(b) * z1;
  x = x2 + cx; y = y1 + cy; z = z2 + windowDepth;
  const eye = H / 2 / Math.tan(22.5 * Math.PI / 180);
  const f = eye / (eye - z);
  return { x: W / 2 + (x - W / 2) * f, y: H / 2 + (y - H / 2) * f };
}

try {
  await rpc("initialize", { protocolVersion: "2025-06-18", capabilities: {}, clientInfo: { name: "product-shot-reel", version: "1" } });
  const made = await must("new_video", { width: W, height: H, seconds: LENGTH });
  const doc = made.document ?? made.id;
  const on = (extra) => ({ document: doc, ...extra });

  // The set: a lavender sweep with two soft lights of colour in it.
  const set = await must("add_shape", on({ shape: "rectangle", frame: { x: 0, y: 0, width: W, height: H },
    fill: "#E9E3FB", seconds: 0, lengthSeconds: LENGTH, name: "Set" }));
  const glows = [
    { frame: { x: -260, y: 520, width: 1100, height: 900 }, fill: "#F7C6E3", name: "Pink light" },
    { frame: { x: 1150, y: -380, width: 1100, height: 900 }, fill: "#C9D4FF", name: "Blue light" },
  ];
  for (const glow of glows) {
    const g = await must("add_shape", on({ shape: "ellipse", frame: glow.frame, fill: glow.fill,
      seconds: 0, lengthSeconds: LENGTH, name: glow.name }));
    await must("run_command", on({ command: "add_effect", arguments: { kind: "blur", layers: [idOf(g)] } }));
    await must("set_effect", on({ layer: idOf(g), effect: 0, radius: 100 }));
  }

  // The scene look: one light from the top left, its shadows a deep tone
  // of the set, swinging a little as the shot plays; rounded props standing
  // in the set behind and in front of the window, each lit as a solid.
  const props = [
    { kind: "sphere", frame: { x: 30, y: 40, width: 220, height: 220 }, fill: "#B9A6FF", depth: 60, finish: "glossy" },
    { kind: "pill", frame: { x: 1480, y: 860, width: 380, height: 124 }, fill: "#FFC8E4", depth: 260, finish: "matte" },
    // A ring's colour is its band, its stroke.
    { kind: "ring", frame: { x: 1620, y: 70, width: 230, height: 230 }, stroke: "#9FB4FF", depth: 40, finish: "frosted" },
    { kind: "tube", frame: { x: 40, y: 600, width: 96, height: 380 }, fill: "#FFD9A8", depth: 30, finish: "matte" },
  ];
  // With --solid each prop is a plain shape pushed back into a block: real
  // geometry with sides and a rounded bevel, lit by the same light. A bevel
  // of half the depth makes a fully rounded pebble; a ring is a stroked ellipse.
  const solids = {
    sphere: { shape: "ellipse", block: 150, bevel: 75, finish: "gloss", turn: { tip: 20, swing: -30 } },
    pill: { shape: "rectangle", cornerRadius: 62, block: 120, bevel: 40, finish: "matte", turn: { tip: -10, swing: 28 } },
    ring: { shape: "ellipse", strokeWidth: 44, block: 60, bevel: 14, finish: "metal", turn: { tip: 30, swing: 40 } },
    tube: { shape: "rectangle", cornerRadius: 48, block: 96, bevel: 44, finish: "gloss", turn: { tip: 8, swing: -35 } },
  };
  async function addSolid(prop) {
    const how = solids[prop.kind];
    const paint = prop.stroke ? { stroke: prop.stroke, strokeWidth: how.strokeWidth } : { fill: prop.fill };
    const made = await must("add_shape", on({ shape: how.shape, frame: prop.frame, ...paint,
      ...(how.cornerRadius ? { cornerRadius: how.cornerRadius } : {}), seconds: 0, lengthSeconds: LENGTH, name: prop.kind }));
    const id = idOf(made);
    await must("extrude", on({ layer: id, depth: how.block, bevel: how.bevel, finish: how.finish }));
    await must("set_layer", on({ layer: id, depth: prop.depth, ...how.turn }));
  }
  async function addProps(nearer) {
    for (const prop of props.filter((p) => (p.depth > 150) === nearer)) {
      if (solid) { await addSolid(prop); continue; }
      await must("run_command", on({ command: "new_prop", arguments: { kind: prop.kind } }));
      const read = await must("read_document", on({}));
      const id = read.selected?.[0]?.id;
      if (!id) throw new Error(`new_prop ${prop.kind} picked nothing`);
      const paint = prop.stroke ? { stroke: prop.stroke } : { fill: prop.fill };
      await must("set_layer", on({ layer: id, ...prop.frame, ...paint, depth: prop.depth, name: prop.kind }));
      await must("set_effect", on({ layer: id, effect: 0, finish: prop.finish }));
    }
  }
  if (lit) {
    await must("set_light", on({ on: true, altitude: 50, softness: 0.5, strength: 0.85, shadowColor: "#3B2380" }));
    await must("set_light", on({ seconds: 0, angle: 128 }));
    await must("set_light", on({ seconds: LENGTH, angle: 112, ease: "easeInAndOut" }));
    await addProps(false);
  }

  // The window: our capture, rounded, lifted on a soft coloured shadow, turned.
  // Lit, the scene light throws its shadow instead and it stands in depth.
  const shot = await must("add_clip", on({ path: capture, seconds: 0, lengthSeconds: LENGTH }));
  const win = idOf(shot);
  await must("set_layer", on({ layer: win, ...box, cornerRadius: 22,
    ...(lit ? { depth: windowDepth } : { shadow: { radius: 46, x: 0, y: 34, color: "#4B2C9A", opacity: 0.28 } }),
    tip, swing: swingFrom, name: "Window" }));
  if (lit) {
    await addProps(true);
    // Sharp on the window, the props behind and in front of it softer.
    await must("set_camera", on({ focus: 140, blur: 3 }));
  }
  if (glass) {
    // One press: the window becomes a pane of glass lit by the scene light.
    await must("run_command", on({ command: "add_effect", arguments: { kind: "glass", layers: [win] } }));
  }
  await must("set_keys", on({ layer: win, property: "rotationY", keys: [
    { seconds: 0, value: swingFrom, curve: "Ease in out" }, { seconds: LENGTH, value: swingTo }] }));

  const clicks = spots.map((s) => ({ seconds: s.seconds, ...projected(s) }));
  let pointer;
  if (plate) {
    // The same shot with no pointer: what the bar subtracts to see the pointer alone.
  } else if (lit) {
    // The pointer works on the window, so it stands at the window's depth,
    // where the focus is: sharp, and its shadow lands on the window. Its
    // click spots are given where they land on that plane before the camera
    // sees them bigger.
    const eye = H / 2 / Math.tan(22.5 * Math.PI / 180), f = eye / (eye - windowDepth);
    const onWindow = clicks.map((c) => ({ seconds: c.seconds, x: W / 2 + (c.x - W / 2) / f, y: H / 2 + (c.y - H / 2) / f }));
    pointer = await must("add_pointer", on({ clicks: onWindow }));
    await must("set_layer", on({ layer: idOf(pointer), depth: windowDepth + 2 }));
  } else if (after) {
    pointer = await must("add_pointer", on({ clicks }));
  } else {
    // What a person can draw today: a pointer drawn with the Pen, white with a
    // dark edge, slid from spot to spot with position keys.
    const h = 108, wq = h * 0.62;
    await must("set_playhead", on({ seconds: 0.3 }));
    const p = await must("add_path", on({ closed: true, fill: "#FFFFFF", stroke: "#111111", strokeWidth: 4,
      name: "Pointer",
      points: [{ x: 0, y: 0 }, { x: 0, y: h }, { x: wq * 0.42, y: h * 0.74 }, { x: wq, y: h * 0.74 }] }));
    pointer = p;
    const keys = [{ seconds: 0.3, value: { x: clicks[0].x + 260, y: clicks[0].y + 380 }, curve: "Ease out" }];
    for (const c of clicks) {
      keys.push({ seconds: c.seconds - 0.14, value: { x: c.x, y: c.y }, curve: "Ease out" });
      keys.push({ seconds: c.seconds + 0.3, value: { x: c.x, y: c.y }, curve: "Ease out" });
    }
    await must("set_keys", on({ layer: idOf(p), property: "position", keys }));
  }

  const file = path.join(out, `${label}.mp4`);
  await must("export", on({ format: "mp4", path: file }), 590_000);
  writeFileSync(path.join(out, `${label}.json`), JSON.stringify({
    label, width: W, height: H, lengthSeconds: LENGTH, capture, clicks, pointer,
    window: { box, tip, swingFrom, swingTo, depth: windowDepth, cornerRadius: 22 },
  }, null, 2));
  console.log(`wrote ${file}`);
} catch (error) {
  console.error(String(error.message ?? error));
  process.exitCode = 1;
}
bridge.kill();
