#!/usr/bin/env node
// Measures what a capture becomes when it is taken apart, on the loop's probe
// app (PHOTONZ_APP=probe unless set otherwise), through the agent bridge.
//
//   node Scripts/pieces/measure.mjs <capture.png> [--command <run_command name>] [--read-words] [--out <dir>]
//
// --command   the command that takes it apart: separate_into_layers (today's,
//             the default) or rebuild_as_pieces.
// --read-words  after it, run Turn into Text over every piece that is still a
//             picture of words (today's second step, "Read the Words").
// --layers    open the capture WITH its layered copy beside it (<name>.photonz),
//             the way a clicked window's capture opens: the window layer keeps
//             the window's own structure (ScreenStructure).
// --no-structure  with --layers, the same capture with the structure taken
//             off, so the two can be compared.
// With a structure beside the capture, also prints lineUp: how closely the
// pieces line up with the window's own elements (mean best overlap, and how
// many a piece overlaps by half or more), whether or not it was used.
//
// Prints one JSON line: pieces by kind, how many of the words Vision reads in
// the capture landed as real text, the median edge width of three lines of
// words shown at 3x (the capture blown up, then the rebuild), and the mean
// error of the rebuild at 1x against the capture. Task:
// take-an-app-s-screen-apart-into-clean-pieces-tha.

import { spawn, execFileSync } from "node:child_process";
import { mkdirSync, writeFileSync, existsSync, copyFileSync, cpSync, readFileSync, rmSync } from "node:fs";
import path from "node:path";
import { fileURLToPath } from "node:url";

const repo = path.resolve(path.dirname(fileURLToPath(import.meta.url)), "../..");
const argv = process.argv.slice(2);
const flag = (name) => { const i = argv.indexOf(name); return i >= 0 ? argv.splice(i, 2)[1] : undefined; };
const command = flag("--command") ?? "separate_into_layers";
const outDir = path.resolve(flag("--out") ?? path.join(repo, ".build/pieces-measure"));
const readWordsAt = argv.indexOf("--read-words");
const readWords = readWordsAt >= 0 && argv.splice(readWordsAt, 1);
const take = (name) => { const i = argv.indexOf(name); return i >= 0 && !!argv.splice(i, 1); };
const withLayers = take("--layers");
const noStructure = take("--no-structure");
const capture = argv[0];
if (!capture) { console.error("usage: measure.mjs <capture.png> [--command name] [--read-words] [--out dir]"); process.exit(2); }
mkdirSync(outDir, { recursive: true });

const metricsBin = path.join(repo, ".build/pieces-tools/metrics");
if (!existsSync(metricsBin)) {
  mkdirSync(path.dirname(metricsBin), { recursive: true });
  execFileSync("swiftc", ["-O", path.join(repo, "Scripts/pieces/metrics.swift"), "-o", metricsBin]);
}
const metrics = (...a) => JSON.parse(execFileSync(metricsBin, a, { encoding: "utf8" }));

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
function rpc(method, params) {
  const id = nextID++;
  bridge.stdin.write(JSON.stringify({ jsonrpc: "2.0", id, method, params }) + "\n");
  return new Promise((resolve, reject) => {
    const timer = setTimeout(() => reject(new Error(`${method} timed out`)), 300_000);
    waiting.set(id, (m) => { clearTimeout(timer); resolve(m); });
  });
}
async function call(name, args = {}) {
  const r = await rpc("tools/call", { name, arguments: args });
  const content = r.result?.content ?? [];
  if (r.result?.isError) throw new Error(`${name}: ${content.map((c) => c.text).join(" ")}`);
  const image = content.find((c) => c.type === "image");
  if (image) return Buffer.from(image.data, "base64");
  const text = content.filter((c) => c.type === "text").map((c) => c.text).join("\n");
  try { return JSON.parse(text); } catch { return text; }
}
const sleep = (ms) => new Promise((r) => setTimeout(r, ms));

function flatten(layers, depth = 0, out = []) {
  for (const l of layers ?? []) {
    out.push({ ...l, depth });
    flatten(l.children ?? l.layers, depth + 1, out);
  }
  return out;
}
function tally(doc) {
  const all = flatten(doc.layers);
  const t = { total: all.length, text: 0, shape: 0, picture: 0, group: 0, deepest: 0 };
  for (const l of all) {
    t.deepest = Math.max(t.deepest, l.depth);
    if (l.kind === "text") t.text++;
    else if (l.kind === "shape") t.shape++;
    else if (l.kind === "image") t.picture++;
    else if (l.kind === "group" || l.kind === "frame") t.group++;
  }
  return { tally: t, all };
}
// Layer frames in a group are measured from the group's top left.
function absolute(layers, ox = 0, oy = 0, out = []) {
  for (const l of layers ?? []) {
    const f = l.frame ?? { x: 0, y: 0, width: 0, height: 0 };
    const box = { x: f.x + ox, y: f.y + oy, width: f.width, height: f.height };
    out.push({ ...l, box });
    // A read reports a group's frame as the box it covers, but its children
    // are measured from its anchor. A box that came off a capture is anchored
    // at its own corner; the rebuilt set ("<name> pieces") is anchored at its
    // parent's origin, which is the canvas's only when the capture fills it
    // (a clicked window's capture sits inside its shadow's margin).
    const anchored = /pieces$/.test(l.name ?? "") ? { x: ox, y: oy } : box;
    absolute(l.children ?? l.layers, anchored.x, anchored.y, out);
  }
  return out;
}
const overlap = (a, b) => {
  const w = Math.min(a.x + a.width, b.x + b.width) - Math.max(a.x, b.x);
  const h = Math.min(a.y + a.height, b.y + b.height) - Math.max(a.y, b.y);
  return w > 0 && h > 0 ? (w * h) / (a.width * a.height) : 0;
};

const name = path.basename(capture, ".png");
const result = { capture: name, command, readWords: !!readWords };
try {
  await rpc("initialize", { protocolVersion: "2025-06-18", capabilities: {}, clientInfo: { name: "pieces-measure", version: "1" } });
  // A copy of its own, so a capture already open from an earlier run is
  // never the document measured.
  const tag = `${command}${readWords ? "-read" : ""}${noStructure ? "-nostructure" : ""}`;
  const copy = path.join(outDir, `${name}-${tag}-${Date.now()}.png`);
  copyFileSync(capture, copy);
  const sidecarOf = (png) => png.replace(/\.png$/, ".photonz");
  let structure = null;
  if (withLayers && existsSync(sidecarOf(capture))) {
    const doc = JSON.parse(readFileSync(path.join(sidecarOf(capture), "document.json"), "utf8"));
    const holder = (doc.layers ?? []).find((l) => l.screenStructure);
    structure = holder?.screenStructure ?? null;
    rmSync(sidecarOf(copy), { recursive: true, force: true });
    cpSync(sidecarOf(capture), sidecarOf(copy), { recursive: true });
    if (noStructure) {
      for (const l of doc.layers ?? []) delete l.screenStructure;
      writeFileSync(path.join(sidecarOf(copy), "document.json"), JSON.stringify(doc));
    }
  }
  result.structure = structure ? { elements: structure.elements.length, used: !noStructure } : null;
  const opened = await call("open_document", { path: copy });
  const doc = opened.id;
  await sleep(800);
  const first = await call("read_document", { document: doc });
  const background = first.layers[first.layers.length - 1].id;
  const { width: W, height: H } = first.canvas;

  const lines = metrics("words", capture);
  result.visibleWords = lines.reduce((n, l) => n + l.words, 0);
  const elements = await call("find_elements", { document: doc, limit: 200 });
  result.findElements = (elements.elements ?? elements).length;

  // Three of the tallest lines of words, each shown at 3x as the capture is.
  const samples = [...lines].sort((a, b) => b.height - a.height).slice(0, 3).map((l) => {
    const pad = 6;
    const x = Math.max(0, Math.floor(l.x - pad)), y = Math.max(0, Math.floor(l.y - pad));
    return { text: l.text, x, y, width: Math.min(W - x, Math.ceil(l.width + 2 * pad)), height: Math.min(H - y, Math.ceil(l.height + 2 * pad)) };
  });
  // The whole document exported at three times its size, as a film would
  // draw it enlarged, then each line of words measured in it.
  const at3x = async (tag) => {
    const file = path.join(outDir, `${name}-${tag}-3x.png`);
    await call("export", { document: doc, format: "png", scale: 3, path: file });
    return samples.map((s) => metrics("edge", file, [s.x * 3, s.y * 3, s.width * 3, s.height * 3].map(Math.round).join(",")).median);
  };
  const before3x = await at3x("capture");
  const capture1x = path.join(outDir, `${name}-capture-1x.png`);
  writeFileSync(capture1x, await call("render_picture", { document: doc, maxSize: Math.min(2048, Math.max(W, H)) }));

  const t0 = Date.now();
  await call("run_command", { document: doc, command, arguments: { layers: [background] } });
  // Both commands land off the main thread; wait for the layer count to settle.
  let last = -1, now = 0, steady = 0;
  for (let i = 0; i < 120 && steady < 8; i++) {
    await sleep(500);
    const d = await call("read_document", { document: doc });
    now = flatten(d.layers).length + flatten(d.layers).filter((l) => l.kind === "text").length * 1000;
    steady = now === last && now > 1 ? steady + 1 : 0;
    last = now;
  }
  result.seconds = (Date.now() - t0) / 1000;

  if (readWords) {
    const d = await call("read_document", { document: doc });
    const runs = flatten(d.layers).filter((l) => l.kind === "image" && /^Text \d+$/.test(l.name)).map((l) => l.id);
    if (runs.length) await call("run_command", { document: doc, command: "turn_into_text", arguments: { layers: runs } });
    steady = 0;
    for (let i = 0; i < 120 && steady < 8; i++) {
      await sleep(500);
      const dd = await call("read_document", { document: doc });
      now = flatten(dd.layers).filter((l) => l.kind === "text").length;
      steady = now === last ? steady + 1 : 0;
      last = now;
    }
  }

  const after = await call("read_document", { document: doc });
  writeFileSync(path.join(outDir, `${name}-${tag}-document.json`), JSON.stringify(after, null, 1));
  const { tally: t } = tally(after);
  result.pieces = t;
  const texts = absolute(after.layers).filter((l) => l.kind === "text");
  let realWords = 0;
  const missed = [];
  for (const l of lines) {
    if (texts.some((t) => overlap(l, t.box) >= 0.5 || overlap(t.box, l) >= 0.5)) realWords += l.words;
    else missed.push(`${l.text} @${Math.round(l.x)},${Math.round(l.y)}`);
  }
  result.missed = missed;
  result.realTextWords = realWords;
  result.realTextShare = result.visibleWords ? +(realWords / result.visibleWords).toFixed(3) : 0;

  const after3x = await at3x(command + (readWords ? "-read" : ""));
  result.edgeWidth3x = { capture: before3x.map((v) => +v.toFixed(2)), rebuilt: after3x.map((v) => +v.toFixed(2)), samples: samples.map((s) => s.text) };

  if (structure) {
    // The window's elements, carried from the capture's pixels onto the canvas.
    const win = absolute(first.layers).find((l) => l.kind === "image");
    const outer = structure.elements.find((e) => e.kind === "window")?.frame ?? [[0, 0], [win.box.width, win.box.height]];
    const k = win.box.width / outer[1][0];
    const rect = (f) => ({ x: win.box.x + f[0][0] * k, y: win.box.y + f[0][1] * k, width: f[1][0] * k, height: f[1][1] * k });
    const iou = (a, b) => {
      const w = Math.min(a.x + a.width, b.x + b.width) - Math.max(a.x, b.x);
      const h = Math.min(a.y + a.height, b.y + b.height) - Math.max(a.y, b.y);
      if (w <= 0 || h <= 0) return 0;
      const i = w * h; return i / (a.width * a.height + b.width * b.height - i);
    };
    const pieces = absolute(after.layers).filter((l) => l.kind !== "group" && l.kind !== "frame" && l.id !== win.id).map((l) => l.box);
    const leaves = structure.elements.filter((e) => ["text", "control", "image"].includes(e.kind) && e.frame[1][0] * e.frame[1][1] >= 16).map((e) => rect(e.frame));
    const best = leaves.map((leaf) => Math.max(0, ...pieces.map((p) => iou(p, leaf))));
    result.lineUp = { leaves: leaves.length, meanOverlap: +(best.reduce((a, b) => a + b, 0) / Math.max(1, best.length)).toFixed(3), matched: best.filter((b) => b >= 0.5).length };
  }

  const rebuilt1x = path.join(outDir, `${name}-${command}${readWords ? "-read" : ""}-1x.png`);
  writeFileSync(rebuilt1x, await call("render_picture", { document: doc, maxSize: Math.min(2048, Math.max(W, H)) }));
  result.reassembly1x = metrics("diff", capture1x, rebuilt1x);
  result.document = doc;
} catch (e) {
  result.error = String(e.message ?? e);
} finally {
  bridge.stdin.end();
  bridge.kill();
}
console.log(JSON.stringify(result));
