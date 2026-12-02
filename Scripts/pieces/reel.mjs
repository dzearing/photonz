#!/usr/bin/env node
// The reel for "a capture rebuilt as pieces" (task
// take-an-app-s-screen-apart-into-clean-pieces-tha), made on the loop's probe
// app through the agent bridge: a capture on a moving backdrop is rebuilt as
// pieces, comes apart in depth, one piece is carried forward toward the
// viewer and back, and the set goes back together.
//
//   node Scripts/pieces/reel.mjs <capture.png> <out.mp4> [--piece "<layer name>"]
//
// --piece names the piece carried forward; left out, the first shape or box
// picture in the set that is not the capture itself.

import { spawn } from "node:child_process";
import path from "node:path";
import { fileURLToPath } from "node:url";

const repo = path.resolve(path.dirname(fileURLToPath(import.meta.url)), "../..");
const argv = process.argv.slice(2);
const pieceAt = argv.indexOf("--piece");
const pieceName = pieceAt >= 0 ? argv.splice(pieceAt, 2)[1] : undefined;
const [capture, out] = argv.map((p) => p && path.resolve(p));
if (!capture || !out) { console.error("usage: reel.mjs <capture.png> <out.mp4> [--piece name]"); process.exit(2); }

const bridge = spawn(path.join(repo, "Scripts/photonz-mcp.sh"), [], {
  env: { ...process.env, PHOTONZ_APP: process.env.PHOTONZ_APP ?? "probe" },
  stdio: ["pipe", "pipe", "ignore"],
});
let buffered = "";
const waiting = new Map();
let nextID = 1;
bridge.stdout.on("data", (chunk) => {
  buffered += chunk;
  let nl;
  while ((nl = buffered.indexOf("\n")) >= 0) {
    const line = buffered.slice(0, nl); buffered = buffered.slice(nl + 1);
    if (!line.trim()) continue;
    const m = JSON.parse(line);
    waiting.get(m.id)?.(m); waiting.delete(m.id);
  }
});
const rpc = (method, params) => {
  const id = nextID++;
  bridge.stdin.write(JSON.stringify({ jsonrpc: "2.0", id, method, params }) + "\n");
  return new Promise((resolve, reject) => {
    const timer = setTimeout(() => reject(new Error(`${method} timed out`)), 400_000);
    waiting.set(id, (m) => { clearTimeout(timer); resolve(m); });
  });
};
async function call(name, args = {}) {
  const r = await rpc("tools/call", { name, arguments: args });
  const text = (r.result?.content ?? []).filter((c) => c.type === "text").map((c) => c.text).join("\n");
  if (r.result?.isError) throw new Error(`${name}: ${text}`);
  try { return JSON.parse(text); } catch { return text; }
}
const sleep = (ms) => new Promise((r) => setTimeout(r, ms));
const flatten = (ls, out = []) => { for (const l of ls ?? []) { out.push(l); flatten(l.children, out); } return out; };

let code = 0;
try {
  await rpc("initialize", { protocolVersion: "2025-06-18", capabilities: {}, clientInfo: { name: "pieces-reel", version: "1" } });
  const video = (await call("new_video", { width: 1920, height: 1080, seconds: 7 })).video.id;
  await call("add_clip", { document: video, background: "Liquid Gradient", behind: true, lengthSeconds: 7 });
  const clip = (await call("add_clip", { document: video, path: capture, lengthSeconds: 7 })).clip;
  await call("run_command", { document: video, command: "rebuild_as_pieces", arguments: { layers: [clip] } });
  // The pieces land, then their words are read: wait for the text to settle.
  let last = -1, steady = 0, doc;
  for (let i = 0; i < 120 && steady < 6; i++) {
    await sleep(500);
    doc = await call("read_document", { document: video });
    const n = flatten(doc.layers).filter((l) => l.kind === "text").length;
    steady = n === last && n > 0 ? steady + 1 : 0;
    last = n;
  }
  const set = doc.layers.find((l) => l.kind === "group");
  if (!set) throw new Error("the rebuild made no set");
  const pieces = flatten(set.children);
  const piece = pieceName
    ? pieces.find((l) => l.name === pieceName)
    : pieces.find((l) => (l.kind === "shape" || l.kind === "group" || /^Box/.test(l.name)) && l.id !== clip);
  console.log(`set ${set.name}: ${pieces.length} pieces, ${pieces.filter((l) => l.kind === "text").length} real text; carried: ${piece?.name}`);

  // Apart from 0.8s to 1.8s, together again from 5s to 6s.
  await call("set_playhead", { document: video, seconds: 0.8 });
  await call("run_command", { document: video, command: "pull_apart", arguments: { layers: [set.id] } });
  if (piece) {
    const apart = Math.round(1920 * 0.04);
    await call("set_keys", { document: video, layer: piece.id, property: "depth", keys: [
      { seconds: 1.8, value: apart }, { seconds: 2.6, value: apart + 420, curve: "Ease in out" },
      { seconds: 4.0, value: apart + 420 }, { seconds: 4.8, value: apart },
    ] });
  }
  await call("set_playhead", { document: video, seconds: 5.0 });
  await call("run_command", { document: video, command: "put_back_together", arguments: { layers: [set.id] } });
  await call("export", { document: video, format: "mp4", path: out });
  console.log(out);
} catch (e) {
  console.error(String(e.message ?? e));
  code = 1;
} finally {
  bridge.stdin.end();
  bridge.kill();
}
process.exit(code);
