#!/usr/bin/env node
// Light shafts filmed the way an agent makes them, through the MCP bridge on
// the probe (task `light-shafts-and-lens-effects-drawn-per-pixel-go`): a dark
// set, three cards standing forward and a headline, the light swinging from
// the top left to the top right over six seconds so the rays, and the gap
// each card cuts in them, sweep across the pieces. Filmed twice: "before"
// (the light with no shafts, what a lit set had until now) and "after".
// "glow-before" and "glow-after" add a white pill on the middle card and film
// the shafts without and with the camera's bloom and halation.
//
//   node Scripts/light-shafts-reel.mjs <out-folder> [before|after|glow-before|glow-after ...]
//
// Writes <out>/<take>.mp4 (1920 x 1080, 6 s). The probe must be built
// (Scripts/probe-app.sh); the bridge starts it.

import { spawn } from "node:child_process";
import { mkdirSync } from "node:fs";
import path from "node:path";
import { fileURLToPath } from "node:url";

const repo = path.resolve(path.dirname(fileURLToPath(import.meta.url)), "..");
const args = process.argv.slice(2);
const out = path.resolve(args[0] ?? "/tmp/light-shafts-reel");
mkdirSync(out, { recursive: true });
const takes = {
  before: { shafts: 0 },
  after: { shafts: 0.65, shaftLength: 0.75 },
  "glow-before": { shafts: 0.65, shaftLength: 0.75 },
  "glow-after": { shafts: 0.65, shaftLength: 0.75 },
};
const glows = { "glow-before": null, "glow-after": { bloom: 40, halation: 25 } };
const asked = args.slice(1).filter((a) => takes[a]);
const chosen = asked.length ? asked : ["before", "after"];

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
async function must(name, toolArgs = {}, patience) {
  const answer = await rpc("tools/call", { name, arguments: toolArgs }, patience);
  const text = answer.result?.content?.find((part) => part.type === "text")?.text ?? "";
  if (answer.error || answer.result?.isError) throw new Error(`${name} ${JSON.stringify(toolArgs)}: ${answer.error?.message ?? text}`);
  try { return JSON.parse(text); } catch { return text; }
}
const idOf = (made) => made?.layer ?? made?.id ?? made?.clip ?? made?.layers?.[0];

const W = 1920, H = 1080, LENGTH = 6;

try {
  await rpc("initialize", { protocolVersion: "2025-06-18", capabilities: {}, clientInfo: { name: "light-shafts-reel", version: "1" } });
  for (const take of chosen) {
    const made = await must("new_video", { width: W, height: H, seconds: LENGTH });
    const doc = made.document ?? made.id;
    const on = (extra) => ({ document: doc, ...extra });
    const span = { seconds: 0, lengthSeconds: LENGTH };
    await must("add_shape", on({ shape: "rectangle", frame: { x: 0, y: 0, width: W, height: H }, fill: "#110E1A", name: "Set", ...span }));
    const cards = [
      { x: 360, y: 330, width: 340, height: 230, depth: 50 },
      { x: 790, y: 250, width: 340, height: 310, depth: 90 },
      { x: 1220, y: 330, width: 340, height: 230, depth: 50 },
    ];
    for (const [i, box] of cards.entries()) {
      const c = await must("add_shape", on({ shape: "rectangle", frame: { x: box.x, y: box.y, width: box.width, height: box.height },
        fill: "#2A2440", name: `Card ${i + 1}`, ...span }));
      await must("set_layer", on({ layer: idOf(c), cornerRadius: 30, depth: box.depth }));
    }
    if (take in glows) {
      const pill = await must("add_shape", on({ shape: "rectangle", frame: { x: 860, y: 450, width: 200, height: 64 },
        fill: "#FFFFFF", name: "Button", ...span }));
      await must("set_layer", on({ layer: idOf(pill), cornerRadius: 32, depth: 90 }));
      if (glows[take]) await must("set_camera", on(glows[take]));
    }
    await must("add_text", on({ text: "Built in light.", x: 560, y: 720, fontSize: 120, color: "#FFFFFF",
      weight: "bold", name: "Headline", ...span }));
    await must("set_light", on({ on: true, altitude: 50, softness: 0.5, strength: 0.6, shadowColor: "#05030A", ...takes[take] }));
    await must("set_light", on({ seconds: 0, angle: 140, ease: "easeInAndOut" }));
    await must("set_light", on({ seconds: LENGTH, angle: 40, ease: "easeInAndOut" }));
    const file = path.join(out, `${take}.mp4`);
    await must("export", on({ format: "mp4", path: file }), 590_000);
    console.log(`wrote ${file}`);
  }
} catch (error) {
  console.error(String(error.message ?? error));
  process.exitCode = 1;
}
bridge.kill();
