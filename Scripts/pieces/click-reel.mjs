#!/usr/bin/env node
// The reel for Click It (task a-click-is-a-performance-the-pointer-dances-and),
// made on the loop's probe app through the agent bridge the way an agent makes
// one: a capture is rebuilt as pieces, and each click is ONE run_command
// click_it on the piece, at the playhead. The camera moving in, the pointer's
// way in, its press, the piece's pop with its shadow and the neighbours
// stepping back are all Click It's.
//
//   node Scripts/pieces/click-reel.mjs <out.mp4> <capture.png> <words>[@<seconds>][~<neighbours>] [...]
//
// Each <words> names a line of words on the screen (its first match, or the
// one nearest the middle when there are several); the click is on the piece
// it lies on (a button, a clip, a card), started at <seconds> (the press comes
// 1.5 s later). <neighbours> is vanish (the default), dim, drop or stay.
// Writes <out.mp4> and <out>.json: every click's pointer, piece, press and the
// measured reading (ClickPerformanceReading, read back with read_document).
//
// CLICK_REEL_SECONDS (6), CLICK_REEL_BACKDROP (a picture's path; lavender when
// left out).

import { spawn } from "node:child_process";
import { writeFileSync } from "node:fs";
import path from "node:path";
import { fileURLToPath } from "node:url";

const repo = path.resolve(path.dirname(fileURLToPath(import.meta.url)), "../..");
const [outArg, captureArg, ...clickSpecs] = process.argv.slice(2);
if (!outArg || !captureArg || clickSpecs.length === 0) {
  console.error("usage: click-reel.mjs <out.mp4> <capture.png> <words>[@<seconds>][~<neighbours>] [...]");
  process.exit(2);
}
const out = path.resolve(outArg);
const capture = path.resolve(captureArg);
const seconds = Number(process.env.CLICK_REEL_SECONDS ?? 6);
const W = 1920, H = 1080;
const clicks = clickSpecs.map((spec, n) => {
  const m = spec.match(/^(.*?)(?:@([\d.]+))?(?:~(\w+))?$/);
  return { words: m[1], at: m[2] ? Number(m[2]) : 0.2 + n * 2.4, neighbours: m[3] ?? "vanish" };
});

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
  await rpc("initialize", { protocolVersion: "2025-06-18", capabilities: {}, clientInfo: { name: "click-reel", version: "1" } });
  const video = (await call("new_video", { width: W, height: H, seconds })).video.id;
  const backdrop = process.env.CLICK_REEL_BACKDROP;
  if (backdrop) {
    await call("add_clip", { document: video, path: path.resolve(backdrop), seconds: 0, lengthSeconds: seconds, behind: true });
  } else {
    await call("add_shape", { document: video, shape: "rectangle", frame: { x: 0, y: 0, width: W, height: H },
      fill: "#E9E3FB", seconds: 0, lengthSeconds: seconds, name: "Set" });
  }
  const clip = (await call("add_clip", { document: video, path: capture, seconds: 0, lengthSeconds: seconds })).clip;
  await call("run_command", { document: video, command: "rebuild_as_pieces", arguments: { layers: [clip] } });
  // The pieces land, then their words are read: wait for the text to settle.
  let last = -1, steady = 0, doc;
  for (let i = 0; i < 160 && steady < 6; i++) {
    await sleep(500);
    doc = await call("read_document", { document: video });
    const n = flatten(doc.layers).filter((l) => l.kind === "text").length;
    steady = n === last && n > 0 ? steady + 1 : 0;
    last = n;
  }
  const set = doc.layers.filter((l) => l.kind === "group").at(-1);
  if (!set) throw new Error("the rebuild made no set");
  const pieces = flatten(set.children);
  console.log(`${path.basename(capture)}: ${pieces.length} pieces, ${pieces.filter((l) => l.kind === "text").length} words`);
  const made = [];
  for (const click of clicks) {
    const matches = pieces.filter((l) => l.kind === "text" && (l.text?.string ?? l.name) === click.words);
    if (matches.length === 0) throw new Error(`no words "${click.words}" on the screen`);
    const middle = (l) => Math.hypot(l.frame.x + l.frame.width / 2 - W / 2, l.frame.y + l.frame.height / 2 - H / 2);
    const words = matches.sort((a, b) => middle(a) - middle(b))[0];
    await call("set_playhead", { document: video, seconds: click.at });
    const r = await call("run_command", { document: video, command: "click_it",
      arguments: { layers: [words.id], neighbours: click.neighbours } });
    console.log(`  ${click.at}s click "${click.words}" (${click.neighbours}): ${r.changed ? "clicked" : "NOT clicked"}`);
    made.push({ ...click, words: click.words, wordsID: words.id, changed: r.changed });
  }
  await call("export", { document: video, format: "mp4", path: out });
  writeFileSync(out.replace(/\.mp4$/, ".json"), JSON.stringify({ capture, seconds, clicks: made }, null, 2));
  console.log(out);
} catch (e) {
  console.error(String(e.message ?? e));
  code = 1;
} finally {
  bridge.stdin.end();
  bridge.kill();
}
process.exit(code);
