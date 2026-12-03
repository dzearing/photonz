#!/usr/bin/env node
// A product shot pulled apart in depth, made the way an agent makes one,
// through the MCP bridge on the probe: our own capture of Photonz as a window
// turned on a pastel set, three pieces floating in front of it at different
// depths, and the camera drifting in. Task
// `photonz-renders-a-lit-scene-one-light-real-shado`.
//
//   node Scripts/lit-scene-reel.mjs <out-folder> --before   what anyone can do today: a drawn drop shadow on every piece
//   node Scripts/lit-scene-reel.mjs <out-folder> --after    set_light: one light, shadows cast onto what is behind
//   node Scripts/lit-scene-reel.mjs <out-folder> --after --capture <png>
//
// Writes <out>/<before|after>.mp4. Everything but the shadows is the same in
// both. The probe must be built (Scripts/probe-app.sh); the bridge starts it.

import { spawn } from "node:child_process";
import { mkdirSync } from "node:fs";
import os from "node:os";
import path from "node:path";
import { fileURLToPath } from "node:url";

const repo = path.resolve(path.dirname(fileURLToPath(import.meta.url)), "..");
const args = process.argv.slice(2);
const after = args.includes("--after");
const captureAt = args.indexOf("--capture");
const capture = captureAt >= 0 ? args[captureAt + 1]
  : path.join(os.homedir(), "Movies/Photonz Sizzle Masters/product-shots/ours/photonz-ask.png");
const out = path.resolve(args.find((a, i) => !a.startsWith("--") && args[i - 1] !== "--capture") ?? "/tmp/lit-scene");
mkdirSync(out, { recursive: true });
const label = after ? "after" : "before";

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

const W = 1920, H = 1080, LENGTH = 4;
const capW = 2560, capH = 1680, drawnW = 1240, k = drawnW / capW, drawnH = capH * k;
const box = { x: (W - drawnW) / 2 - 60, y: (H - drawnH) / 2 + 20, width: drawnW, height: drawnH };
// A drawn drop shadow: what a person gives each piece by hand today, the
// same offset and softness whatever it floats over.
const drawn = { radius: 30, x: 0, y: 22, color: "#4B2C9A", opacity: 0.28 };

try {
  await rpc("initialize", { protocolVersion: "2025-06-18", capabilities: {}, clientInfo: { name: "lit-scene-reel", version: "1" } });
  const made = await must("new_video", { width: W, height: H, seconds: LENGTH });
  const doc = made.document ?? made.id;
  const on = (extra) => ({ document: doc, ...extra });
  const span = { seconds: 0, lengthSeconds: LENGTH };

  await must("add_shape", on({ shape: "rectangle", frame: { x: 0, y: 0, width: W, height: H },
    fill: "#E9E3FB", name: "Set", ...span }));

  // The window, turned a little and lifted off the set.
  const shot = await must("add_clip", on({ path: capture, ...span }));
  const win = idOf(shot);
  await must("set_layer", on({ layer: win, ...box, cornerRadius: 20, tip: 6, swing: 12, depth: 60, name: "Window",
    ...(after ? {} : { shadow: { ...drawn, radius: 46, y: 34 } }) }));

  // Pieces pulled out of it, floating at three depths.
  const pieces = [
    { name: "Prompt card", shape: "rectangle", frame: { x: 360, y: 640, width: 560, height: 150 }, fill: "#FFFFFF", radius: 26, depth: 190 },
    { name: "Generate", shape: "rectangle", frame: { x: 1120, y: 700, width: 260, height: 84 }, fill: "#7C5CFF", radius: 42, depth: 290 },
    { name: "Chip", shape: "ellipse", frame: { x: 1480, y: 170, width: 150, height: 150 }, fill: "#F7C6E3", radius: 0, depth: 140 },
    { name: "Tag", shape: "rectangle", frame: { x: 300, y: 210, width: 220, height: 64 }, fill: "#FFFFFF", radius: 32, depth: 110 },
  ];
  for (const piece of pieces) {
    const p = await must("add_shape", on({ shape: piece.shape, frame: piece.frame, fill: piece.fill, name: piece.name, ...span }));
    await must("set_layer", on({ layer: idOf(p), depth: piece.depth,
      ...(piece.radius ? { cornerRadius: piece.radius } : {}),
      ...(after ? {} : { shadow: drawn }) }));
  }

  // The camera drifts across and pushes in a little, as the reference's does.
  await must("set_camera", on({ seconds: 0, x: -50, depth: 0 }));
  await must("set_camera", on({ seconds: LENGTH, x: 50, depth: 90, curve: "Ease in out" }));

  if (after) await must("set_light", on({ on: true, angle: 125, altitude: 58, softness: 0.55, strength: 0.6, shadowColor: "#3B2A7A" }));

  const file = path.join(out, `${label}.mp4`);
  await must("export", on({ format: "mp4", path: file }), 590_000);
  console.log(`wrote ${file}`);
} catch (error) {
  console.error(String(error.message ?? error));
  process.exitCode = 1;
}
bridge.kill();
