#!/usr/bin/env node
// The Gradient Word title, made the way an agent makes one, through the MCP
// bridge on the probe, and exported, for the colour flow bar
// (task `gradient-word-s-colours-keep-flowing-for-as-long`, `TextColorFlow.swift`).
//
//   node Scripts/gradient-flow-reel.mjs [out-folder]              one title at Next defaults, held 6 s
//   node Scripts/gradient-flow-reel.mjs [out-folder] --variants   six titles of 4 s each, one per setting
//
// Writes <out>/gradient-flow.mp4 and <out>/gradient-flow.json (each title's
// start, length and setting), which Scripts/gradient-flow-bar.py measures.
// The probe must be built (Scripts/probe-app.sh); the bridge starts it.

import { spawn } from "node:child_process";
import { mkdirSync, writeFileSync } from "node:fs";
import path from "node:path";
import { fileURLToPath } from "node:url";

const repo = path.resolve(path.dirname(fileURLToPath(import.meta.url)), "..");
const args = process.argv.slice(2);
const variants = args.includes("--variants");
const out = path.resolve(args.find((a) => !a.startsWith("--")) ?? "/tmp/gradient-flow");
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
async function must(name, args = {}, patience) {
  const answer = await rpc("tools/call", { name, arguments: args }, patience);
  const text = answer.result?.content?.find((part) => part.type === "text")?.text ?? "";
  if (answer.error || answer.result?.isError) throw new Error(`${name} ${JSON.stringify(args)}: ${answer.error?.message ?? text}`);
  try { return JSON.parse(text); } catch { return text; }
}

// Each title: its words and how its colours move (nothing said is Next's default).
const plan = variants
  ? [
      { words: "Flow, default speed", flow: null },
      { words: "Flow, speed 80", flow: { speed: 80 } },
      { words: "Settle", flow: { behaviour: "settle" } },
      { words: "Pulse", flow: { behaviour: "pulse" } },
      { words: "Back and forth", flow: { direction: "backAndForth" } },
      { words: "Right to left", flow: { direction: "rightToLeft" } },
    ]
  : [{ words: "Now it moves.", flow: null }];
const each = variants ? 4 : 6;

let code = 0;
try {
  await rpc("initialize", { protocolVersion: "2025-06-18", capabilities: {}, clientInfo: { name: "gradient-flow-reel", version: "1" } });
  const made = await must("new_video", { width: 1920, height: 1080, seconds: plan.length * each });
  const document = made.document ?? made.id;
  const placed = [];
  for (const [index, item] of plan.entries()) {
    const title = await must("add_title", { document, style: "Gradient Word", text: item.words, seconds: index * each });
    const clip = title.title;
    // A title is 4 s as inserted; trim refuses a length it already has.
    if (Math.abs((title.outSeconds - title.inSeconds) - each) > 0.01) await must("trim", { document, clip, toSeconds: each });
    if (item.flow) {
      const words = (title.parts ?? []).find((part) => part.name === "Title")?.layer;
      if (!words) throw new Error(`no Title words in ${JSON.stringify(title)}`);
      await must("set_layer", { document, layer: words, colorFlow: item.flow });
    }
    placed.push({ ...item, clip, start: index * each, length: each });
  }
  const file = path.join(out, "gradient-flow.mp4");
  await must("export", { document, format: "mp4", path: file }, 590_000);
  writeFileSync(path.join(out, "gradient-flow.json"), JSON.stringify({ titles: placed }, null, 2));
  console.log(`wrote ${file}`);
} catch (error) {
  console.error(error.message);
  code = 1;
}
bridge.kill();
process.exit(code);
