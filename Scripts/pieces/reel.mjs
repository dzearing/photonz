#!/usr/bin/env node
// The reel for "a capture rebuilt as pieces" (task
// take-an-app-s-screen-apart-into-clean-pieces-tha), made on the loop's probe
// app through the agent bridge: a capture on a moving backdrop is rebuilt as
// pieces, comes apart in depth level by level (cards, then their rows, then
// their words), one card is carried forward toward the viewer and back, and
// the set goes back together.
//
//   node Scripts/pieces/reel.mjs <capture.png> <out.mp4> [--piece "<layer name>"]
//
// --piece names the piece carried forward; left out, the biggest card (group
// or box) under four tenths of the screen.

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
  const seconds = 10;
  const video = (await call("new_video", { width: 1920, height: 1080, seconds })).video.id;
  await call("add_clip", { document: video, background: "Liquid Gradient", behind: true, lengthSeconds: seconds });
  const clip = (await call("add_clip", { document: video, path: capture, lengthSeconds: seconds })).clip;
  // One scene light, so a piece standing off the screen casts its shadow on
  // what is behind it and the depth reads as depth.
  if (!process.env.PIECES_REEL_NO_LIGHT) await call("set_light", { document: video, on: true });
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
  // A group's own frame is only its corner: its size is what it holds.
  const box = (l) => {
    if (l.kind !== "group") return l.frame ?? { x: 0, y: 0, width: 0, height: 0 };
    const inner = (l.children ?? []).map(box);
    if (!inner.length) return { x: 0, y: 0, width: 0, height: 0 };
    const x0 = Math.min(...inner.map((b) => b.x)), y0 = Math.min(...inner.map((b) => b.y));
    const x1 = Math.max(...inner.map((b) => b.x + b.width)), y1 = Math.max(...inner.map((b) => b.y + b.height));
    return { x: x0, y: y0, width: x1 - x0, height: y1 - y0 };
  };
  const area = (l) => box(l).width * box(l).height;
  // The piece carried forward: a card (a group, or a box that is not the
  // capture) of a good size, the biggest that is not most of the screen.
  // The capture keeps its own id at the bottom of the set.
  const whole = area(pieces.find((l) => l.id === clip) ?? set) || 1;
  const piece = pieceName
    ? pieces.find((l) => l.name === pieceName)
    : pieces.filter((l) => l.id !== clip && (l.kind === "group" || l.kind === "shape" || /^Box/.test(l.name)))
        .filter((l) => area(l) < whole * 0.4)
        .sort((a, b) => area(b) - area(a))[0];
  if (process.env.PIECES_REEL_DEBUG) {
    for (const l of set.children.slice(0, 60)) console.log(" ", l.kind, l.name, JSON.stringify(box(l)), (l.children ?? []).length);
    if (process.env.PIECES_REEL_DEBUG === "stop") throw new Error("listed");
  }
  console.log(`set ${set.name}: ${pieces.length} pieces, ${pieces.filter((l) => l.kind === "text").length} real text, ` +
    `${pieces.filter((l) => l.kind === "group").length} groups, ${pieces.filter((l) => l.kind === "shape").length} shapes; carried: ${piece?.name} (${piece?.kind})`);

  // Apart from 0.6s (the last piece settles about 2.5s later), the card rides
  // forward and back from 3.4s to 6.2s, together again from 6.6s.
  await call("set_playhead", { document: video, seconds: 0.6 });
  await call("run_command", { document: video, command: "pull_apart", arguments: { layers: [set.id] } });
  if (piece) {
    await call("set_playhead", { document: video, seconds: 3.3 });
    const placed = await call("read_document", { document: video, layer: piece.id });
    if (process.env.PIECES_REEL_DEBUG) console.log(JSON.stringify(placed).slice(0, 1500));
    const keys = (placed?.layers?.[0]?.keyed ?? []).find((k) => k.property === "depth")?.keys ?? [];
    const apart = keys.at(-1)?.value ?? Math.round(1920 * 0.08);
    console.log(`carried piece stands ${apart} pt off at 3.3s`);
    await call("set_keys", { document: video, layer: piece.id, property: "depth", keys: [
      { seconds: 0.6, value: 0 }, { seconds: 1.4, value: apart, curve: "Ease in out" },
      { seconds: 3.4, value: apart }, { seconds: 4.2, value: apart + 420, curve: "Ease in out" },
      { seconds: 5.4, value: apart + 420 }, { seconds: 6.2, value: apart, curve: "Ease in out" },
    ] });
  }
  // How many planes the set stands in once apart: the measured bar for the
  // exploded view (the first Pull Apart put every piece of a flat set in one).
  {
    const planes = new Map();
    const settled = (l) => ((l.keyed ?? []).find((k) => k.property === "depth")?.keys ?? []).at(-1)?.value ?? 0;
    const full = await call("read_document", { document: video });
    const all = flatten(full.layers.find((l) => l.id === set.id)?.children ?? []);
    for (const l of all) {
      if (l.id === piece?.id) continue;
      let d = 0, at = l;
      // Depth adds up through the groups holding a piece.
      for (const g of all.filter((g) => g.kind === "group" && flatten(g.children).some((c) => c.id === l.id))) d += settled(g);
      d += settled(at);
      planes.set(d, (planes.get(d) ?? 0) + 1);
    }
    console.log(`apart: ${[...planes.keys()].length} planes ` +
      JSON.stringify([...planes.entries()].sort((a, b) => a[0] - b[0]).map(([d, n]) => `${d}pt x${n}`)));
  }
  await call("set_playhead", { document: video, seconds: 6.6 });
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
