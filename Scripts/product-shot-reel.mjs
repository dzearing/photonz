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
const after = args.includes("--after");
const plate = args.includes("--plate");
const captureAt = args.indexOf("--capture");
const capture = captureAt >= 0 ? args[captureAt + 1]
  : path.join(os.homedir(), "Movies/Photonz Sizzle Masters/product-shots/ours/photonz-ask.png");
const out = path.resolve(args.find((a, i) => !a.startsWith("--") && args[i - 1] !== "--capture") ?? "/tmp/product-shot");
mkdirSync(out, { recursive: true });
const label = plate ? "plate" : after ? "after" : "before";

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
// The capture is 2560 x 1680; drawn 1400 wide.
const capW = 2560, capH = 1680, drawnW = 1400, k = drawnW / capW, drawnH = capH * k;
const box = { x: (W - drawnW) / 2, y: (H - drawnH) / 2 + 10, width: drawnW, height: drawnH };
// The window drifts a little as the shot plays, the way the reference's camera does.
const swingFrom = 22, swingTo = 14, tip = 12;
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
  x = x2 + cx; y = y1 + cy; z = z2;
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

  // The window: our capture, rounded, lifted on a soft coloured shadow, turned.
  const shot = await must("add_clip", on({ path: capture, seconds: 0, lengthSeconds: LENGTH }));
  const win = idOf(shot);
  await must("set_layer", on({ layer: win, ...box, cornerRadius: 22,
    shadow: { radius: 46, x: 0, y: 34, color: "#4B2C9A", opacity: 0.28 }, tip, swing: swingFrom, name: "Window" }));
  await must("set_keys", on({ layer: win, property: "rotationY", keys: [
    { seconds: 0, value: swingFrom, curve: "Ease in out" }, { seconds: LENGTH, value: swingTo }] }));

  const clicks = spots.map((s) => ({ seconds: s.seconds, ...projected(s) }));
  let pointer;
  if (plate) {
    // The same shot with no pointer: what the bar subtracts to see the pointer alone.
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
  }, null, 2));
  console.log(`wrote ${file}`);
} catch (error) {
  console.error(String(error.message ?? error));
  process.exitCode = 1;
}
bridge.kill();
