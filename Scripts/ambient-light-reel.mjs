#!/usr/bin/env node
// Each of the scene light's set dressings filmed on its own, the way an
// agent makes it, through the MCP bridge on the probe (task
// `the-set-is-dressed-with-light-not-clip-art-shape`): a lavender set, a white
// card standing a little forward with dark words on it, the light on and
// still, the camera still, so the only thing that moves is the effect.
//
//   node Scripts/ambient-light-reel.mjs <out-folder> [none|window|shimmer|bounce|haze|all ...]
//
// Writes <out>/<look>.mp4 (1920 x 1080, 4 s) and <out>/words.json (the box the
// words sit in, for `Scripts/ambient-light-bar.mjs --words`). The probe must be
// built (Scripts/build-app.sh --probe); the bridge starts it.

import { spawn } from "node:child_process";
import { mkdirSync, writeFileSync } from "node:fs";
import path from "node:path";
import { fileURLToPath } from "node:url";

const repo = path.resolve(path.dirname(fileURLToPath(import.meta.url)), "..");
const args = process.argv.slice(2);
const out = path.resolve(args[0] ?? "/tmp/ambient-light");
mkdirSync(out, { recursive: true });
const looks = {
  none: {},
  window: { window: 0.6 },
  shimmer: { shimmer: 0.35 },
  bounce: { bounce: 0.5 },
  haze: { haze: 0.4 },
  all: { window: 0.6, shimmer: 0.35, bounce: 0.5, haze: 0.4 },
};
const asked = args.slice(1).filter((a) => looks[a]);
const chosen = asked.length ? asked : Object.keys(looks);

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

const W = 1920, H = 1080, LENGTH = 4;
const card = { x: 510, y: 330, width: 900, height: 420 };
const words = { x: 600, y: 470, width: 720, height: 140 };

try {
  await rpc("initialize", { protocolVersion: "2025-06-18", capabilities: {}, clientInfo: { name: "ambient-light-reel", version: "1" } });
  for (const look of chosen) {
    const made = await must("new_video", { width: W, height: H, seconds: LENGTH });
    const doc = made.document ?? made.id;
    const on = (extra) => ({ document: doc, ...extra });
    const span = { seconds: 0, lengthSeconds: LENGTH };
    await must("add_shape", on({ shape: "rectangle", frame: { x: 0, y: 0, width: W, height: H }, fill: "#E9E3FB", name: "Set", ...span }));
    const c = await must("add_shape", on({ shape: "rectangle", frame: card, fill: "#FFFFFF", name: "Card", ...span }));
    await must("set_layer", on({ layer: idOf(c), cornerRadius: 28, depth: 60 }));
    const t = await must("add_text", on({ text: "Ship it faster.", x: words.x, y: words.y, fontSize: 104, color: "#1A1033",
      weight: "bold", name: "Words", ...span }));
    await must("set_layer", on({ layer: idOf(t), depth: 60 }));
    await must("set_light", on({ on: true, angle: 125, altitude: 52, softness: 0.5, strength: 0.6, shadowColor: "#3B2380",
      ...looks[look] }));
    const file = path.join(out, `${look}.mp4`);
    await must("export", on({ format: "mp4", path: file }), 590_000);
    console.log(`wrote ${file}`);
  }
  writeFileSync(path.join(out, "words.json"), JSON.stringify({ card, words }, null, 2));
} catch (error) {
  console.error(String(error.message ?? error));
  process.exitCode = 1;
}
bridge.kill();
