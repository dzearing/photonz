#!/usr/bin/env node
// The reel for Compose Shot (task re-mocking-the-app-for-an-ad-hero-compositions-t),
// made on the loop's probe app through the agent bridge: each capture is
// rebuilt as pieces and then re-composed, one shot after another, a different
// composition each time, chosen for what that screen shows.
//
//   node Scripts/pieces/compose-reel.mjs <out.mp4> <capture.png>=<comp>,<comp>,... [...]
//
// Each capture gets an equal share of the reel and each of its compositions an
// equal share of that, composed at the start of its share (the pieces move
// into place, then the camera moves). Compositions are the names
// `run_command compose_shot` takes (hero, spotlight, macro, stack, fan,
// line_up, flat_lay, title_room, turntable). A composition may carry the name
// of the piece it is about after a colon (hero:Box 12), or the words it is
// about after a colon and an at sign (macro:@Theme frames the word "Theme"
// on whatever holds it); left out, the shot picks the card with the most on
// it in the middle of the screen.
//
// COMPOSE_REEL_BACKDROP sets what is behind: a live backdrop's name (Liquid
// Gradient when left out), a picture's path (a still backdrop, so measuring
// how much the frames change measures the shots, not the backdrop), or none.

import { spawn } from "node:child_process";
import path from "node:path";
import { fileURLToPath } from "node:url";

const repo = path.resolve(path.dirname(fileURLToPath(import.meta.url)), "../..");
const [outArg, ...specs] = process.argv.slice(2);
if (!outArg || specs.length === 0) {
  console.error("usage: compose-reel.mjs <out.mp4> <capture.png>=<comp>[:piece],<comp>... [...]");
  process.exit(2);
}
const out = path.resolve(outArg);
const shots = specs.map((spec) => {
  const at = spec.lastIndexOf("=");
  return { capture: path.resolve(spec.slice(0, at)), comps: spec.slice(at + 1).split(",") };
});
const seconds = Number(process.env.COMPOSE_REEL_SECONDS ?? 40);
const width = Number(process.env.COMPOSE_REEL_WIDTH ?? 1920), height = Math.round(width * 9 / 16);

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
    const timer = setTimeout(() => reject(new Error(`${method} timed out`)), 500_000);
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
const flatten = (ls, acc = []) => { for (const l of ls ?? []) { acc.push(l); flatten(l.children, acc); } return acc; };

let code = 0;
try {
  await rpc("initialize", { protocolVersion: "2025-06-18", capabilities: {}, clientInfo: { name: "compose-reel", version: "1" } });
  const video = (await call("new_video", { width, height, seconds })).video.id;
  const backdrop = process.env.COMPOSE_REEL_BACKDROP ?? "Liquid Gradient";
  if (backdrop !== "none") {
    const still = /\.(png|jpe?g|heic)$/i.test(backdrop);
    await call("add_clip", still
      ? { document: video, path: path.resolve(backdrop), seconds: 0, lengthSeconds: seconds, behind: true }
      : { document: video, background: backdrop, behind: true, lengthSeconds: seconds });
  }
  const share = seconds / shots.length;
  for (const [n, shot] of shots.entries()) {
    const start = n * share;
    const clip = (await call("add_clip", { document: video, path: shot.capture, seconds: start, lengthSeconds: share })).clip;
    await call("run_command", { document: video, command: "rebuild_as_pieces", arguments: { layers: [clip] } });
    // The pieces land, then their words are read: wait for the text to settle.
    let last = -1, steady = 0, doc;
    for (let i = 0; i < 160 && steady < 6; i++) {
      await sleep(500);
      doc = await call("read_document", { document: video });
      const n2 = flatten(doc.layers).filter((l) => l.kind === "text").length;
      steady = n2 === last && n2 > 0 ? steady + 1 : 0;
      last = n2;
    }
    const sets = doc.layers.filter((l) => l.kind === "group");
    const set = sets.find((l) => l.id === clip) ?? sets.find((l) => flatten(l.children).some((c) => c.id === clip))
      ?? sets.at(-1);
    if (!set) throw new Error(`the rebuild of ${shot.capture} made no set`);
    const pieces = flatten(set.children);
    console.log(`${path.basename(shot.capture)}: ${pieces.length} pieces, ${pieces.filter((l) => l.kind === "text").length} words`);
    const each = share / shot.comps.length;
    for (const [k, spec] of shot.comps.entries()) {
      const [composition, pieceName] = spec.split(":");
      const byWords = pieceName?.startsWith("@") ? pieceName.slice(1) : undefined;
      const found = byWords
        ? pieces.find((l) => l.kind === "text" && l.text?.string === byWords)
        : pieces.find((l) => l.name === pieceName);
      if (pieceName && !found) console.log(`  (no piece ${pieceName}: the shot chooses)`);
      const about = found?.id ?? set.id;
      await call("set_playhead", { document: video, seconds: Math.round((start + k * each + 0.05) * 100) / 100 });
      const r = await call("run_command", {
        document: video, command: "compose_shot",
        arguments: { layers: [about], composition, lasting: Math.round((each - 0.05) * 100) / 100 },
      });
      console.log(`  ${(start + k * each).toFixed(1)}s ${composition}${pieceName ? ` about ${pieceName}` : ""}: ${r.changed ? "composed" : "NOT composed"}`);
    }
  }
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
