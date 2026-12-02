#!/usr/bin/env node
// Builds two short reels in the probe through the agent tools, one with a
// fault planted for each thing watch_video measures and a clean twin, then
// watches both and checks the report names every planted fault and nothing
// in the twin (task an-agent-can-watch-its-own-video-and-tell-whethe).
//
//   node Scripts/watch-video-drill.mjs [out folder]      (default /tmp/watch-video-drill)
//
// Planted in the faulty reel, each against the clean one:
//   a jump and a held frame in a box gliding across the frame
//   a run of black frames between two clips
//   a cut 0.12 s after the beat
//   a line of type up for 0.3 s, and a white line over a white picture
//   music that stops 3 s before the picture, and a reveal marker 0.6 s off the hit
// Writes each report and its sheet into the folder, and drill.json with the
// checks. Exits 1 when a check fails. The probe must be built
// (Scripts/probe-app.sh); the bridge starts it.

import { spawn } from "node:child_process";
import { mkdirSync, writeFileSync } from "node:fs";
import path from "node:path";
import { fileURLToPath } from "node:url";
import { deflateSync } from "node:zlib";

const repo = path.resolve(path.dirname(fileURLToPath(import.meta.url)), "..");
const out = process.argv[2] ?? "/tmp/watch-video-drill";
mkdirSync(out, { recursive: true });
const W = 1920, H = 1080, LENGTH = 12;

// Stills, written as plain PNGs: a picture made of bands of colour.
function crcTable() {
  const t = new Uint32Array(256);
  for (let n = 0; n < 256; n++) { let c = n; for (let k = 0; k < 8; k++) c = c & 1 ? 0xedb88320 ^ (c >>> 1) : c >>> 1; t[n] = c >>> 0; }
  return t;
}
const table = crcTable();
function crc(buf) { let c = 0xffffffff; for (const b of buf) c = table[(c ^ b) & 0xff] ^ (c >>> 8); return (c ^ 0xffffffff) >>> 0; }
function chunk(type, data) {
  const len = Buffer.alloc(4); len.writeUInt32BE(data.length);
  const body = Buffer.concat([Buffer.from(type), data]);
  const sum = Buffer.alloc(4); sum.writeUInt32BE(crc(body));
  return Buffer.concat([len, body, sum]);
}
function png(file, colourAt) {
  const raw = Buffer.alloc((W * 3 + 1) * H);
  for (let y = 0; y < H; y++) {
    raw[y * (W * 3 + 1)] = 0;
    for (let x = 0; x < W; x++) {
      const [r, g, b] = colourAt(x, y);
      const at = y * (W * 3 + 1) + 1 + x * 3;
      raw[at] = r; raw[at + 1] = g; raw[at + 2] = b;
    }
  }
  const head = Buffer.alloc(13);
  head.writeUInt32BE(W, 0); head.writeUInt32BE(H, 4); head[8] = 8; head[9] = 2;
  writeFileSync(file, Buffer.concat([Buffer.from([137, 80, 78, 71, 13, 10, 26, 10]), chunk("IHDR", head),
    chunk("IDAT", deflateSync(raw)), chunk("IEND", Buffer.alloc(0))]));
  return file;
}
const navy = png(path.join(out, "navy.png"), (x, y) => [16 + (y >> 5), 24 + (x >> 6), 48 + (y >> 4)]);
const bright = png(path.join(out, "bright.png"), (x, y) => (y < H * 0.55 ? [246, 246, 244] : [28, 30, 36]));
const green = png(path.join(out, "green.png"), (x, y) => [12 + (x >> 6), 52 + (y >> 5), 40]);

const bridge = spawn(path.join(repo, "Scripts/photonz-mcp.sh"), [], {
  env: { ...process.env, PHOTONZ_APP: process.env.PHOTONZ_APP ?? "probe" },
  stdio: ["pipe", "pipe", "ignore"],
});
let buffered = "";
const waiting = new Map();
let nextID = 1;
bridge.stdout.on("data", (data) => {
  buffered += data;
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
function rpc(method, params, patience = 590_000) {
  const id = nextID++;
  bridge.stdin.write(JSON.stringify({ jsonrpc: "2.0", id, method, params }) + "\n");
  return new Promise((resolve, reject) => {
    const timer = setTimeout(() => reject(new Error(`${method} timed out`)), patience);
    waiting.set(id, (message) => { clearTimeout(timer); resolve(message); });
  });
}
async function tool(name, args) {
  const answer = await rpc("tools/call", { name, arguments: args });
  const parts = answer.result?.content ?? [];
  const text = parts.filter((p) => p.type === "text").map((p) => p.text).join("\n");
  const image = parts.find((p) => p.type === "image");
  if (answer.error || answer.result?.isError) throw new Error(`${name}: ${answer.error?.message ?? text}`);
  let json; try { json = JSON.parse(text); } catch { json = undefined; }
  return { text, json, image };
}

async function reel(faulty) {
  const made = await tool("new_video", { width: W, height: H, seconds: LENGTH });
  const document = made.json?.video?.id ?? made.json?.id;
  // Music first, so cuts can be put on (or off) its beats.
  const placed = (await tool("place_music_preset", { document, preset: "energetic",
    seconds: faulty ? LENGTH - 3 : LENGTH, peakSeconds: 6 })).json;
  const beats = placed.beats ?? [];
  const beatNear = (s) => beats.reduce((best, b) => (Math.abs(b - s) < Math.abs(best - s) ? b : best), beats[0] ?? s);
  const cut = Number((beatNear(8) + (faulty ? 0.12 : 0)).toFixed(3));
  const first = Number(beatNear(4).toFixed(3));
  // Three stills on V1: navy, then the bright one (a black gap before it in
  // the faulty reel), then green from the cut.
  await tool("add_clip", { document, path: navy, seconds: 0, lengthSeconds: first });
  await tool("add_clip", { document, path: bright, seconds: faulty ? first + 0.15 : first,
    lengthSeconds: cut - (faulty ? first + 0.15 : first) });
  await tool("add_clip", { document, path: green, seconds: cut, lengthSeconds: LENGTH - cut });
  // A box gliding across the bottom: a jump at 2.03 s and a held frame at
  // 3.03 s in the faulty reel, an even glide in the clean one.
  const box = await tool("add_shape", { document, shape: "rectangle", frame: { x: 100, y: 940, width: 90, height: 90 },
    fill: "#FF9F0A", seconds: 0.5, lengthSeconds: 3.4, name: "Box" });
  const layer = box.json?.layer ?? box.json?.id;
  const keys = faulty
    ? [[1, 100], [2, 400], [2.034, 800], [3, 1100], [3.034, 1100], [3.6, 1400]]
    : [[1, 100], [3.6, 1400]];
  await tool("set_keys", { document, layer, property: "position", replace: true,
    keys: keys.map(([seconds, x]) => ({ seconds, value: { x, y: 940 }, curve: "Linear" })) });
  // Type: a line up for 0.3 s (1.6 s in the clean reel), and a white line
  // over the bright picture's light top (over its dark bottom when clean).
  await tool("add_text", { document, text: "Ship it in a day", x: 200, y: 200, fontSize: 110, weight: "bold",
    color: "#FFFFFF", seconds: Number(beatNear(1).toFixed(3)), lengthSeconds: faulty ? 0.3 : 1.6, shadow: false, name: "Quick line" });
  await tool("add_text", { document, text: "Built for teams", x: 200, y: faulty ? 260 : 700, fontSize: 120, weight: "bold",
    color: "#FFFFFF", seconds: Number(beatNear(4.6).toFixed(3)), lengthSeconds: 2.4, shadow: false, name: "White line" });
  // The reveal: the music's biggest moment, or 0.6 s after it in the faulty reel.
  const reveal = Number(((placed.peakSeconds ?? 6) + (faulty ? 0.6 : 0)).toFixed(3));
  return { document, cut, first, reveal, beats: beats.length };
}

const checks = [];
function check(name, ok, detail) { checks.push({ name, ok: Boolean(ok), detail }); }

try {
  await rpc("initialize", { protocolVersion: "2025-06-18", capabilities: {}, clientInfo: { name: "watch-video-drill", version: "1" } });
  const results = {};
  for (const faulty of [true, false]) {
    const name = faulty ? "faulty" : "clean";
    const made = await reel(faulty);
    const began = Date.now();
    const watched = await tool("watch_video", { document: made.document, revealSeconds: made.reveal });
    const seconds = (Date.now() - began) / 1000;
    writeFileSync(path.join(out, `${name}-report.json`), JSON.stringify(watched.json, null, 1));
    if (watched.image) writeFileSync(path.join(out, `${name}-sheet.png`), Buffer.from(watched.image.data, "base64"));
    results[name] = { ...made, seconds, report: watched.json };
  }
  const bad = results.faulty.report, good = results.clean.report;
  const said = bad.problems.join("\n");
  check("faulty: the jump is found", bad.motion.hitches.some((h) => h.kind === "jump" && Math.abs(h.atSeconds - 2.03) < 0.05), JSON.stringify(bad.motion.hitches));
  check("faulty: the held frame is found", bad.motion.hitches.some((h) => h.kind === "held" && Math.abs(h.atSeconds - 3.03) < 0.05), JSON.stringify(bad.motion.hitches));
  check("faulty: the black gap is found", bad.motion.blanks.some((b) => b.kind === "black" && Math.abs(b.fromSeconds - results.faulty.first) < 0.05), JSON.stringify(bad.motion.blanks));
  check("faulty: the cut is off the beat", bad.cuts.some((c) => c.onBeat === false), JSON.stringify(bad.cuts));
  check("faulty: the quick line is too brief", bad.text.some((l) => l.text.startsWith("Ship") && !l.longEnough), "");
  check("faulty: the white line on white fails contrast", bad.text.some((l) => l.text.startsWith("Built") && l.contrast < l.contrastBar), JSON.stringify(bad.text.map((l) => [l.text, l.contrast])));
  check("faulty: the music stops early", bad.sound?.ending?.verdict === "stops early", JSON.stringify(bad.sound?.ending));
  check("faulty: the silence at the end is found", (bad.sound?.silences ?? []).some((s) => s.toSeconds >= 11.9), JSON.stringify(bad.sound?.silences));
  check("faulty: no hit on the late reveal", bad.sound?.reveal && !bad.sound.reveal.hitLands, JSON.stringify(bad.sound?.reveal));
  check("clean: the hit lands on the reveal", good.sound?.reveal?.hitLands && good.sound.reveal.lifts, JSON.stringify(good.sound?.reveal));
  check("faulty: the sheet has pictures", results.faulty.report.pictures.length > 0, `${results.faulty.report.pictures.length}`);
  check("clean: no hitches", good.motion.hitches.length === 0, JSON.stringify(good.motion.hitches));
  check("clean: no blanks", good.motion.blanks.length === 0, JSON.stringify(good.motion.blanks));
  check("clean: every cut on the beat", good.cuts.every((c) => c.onBeat !== false), JSON.stringify(good.cuts));
  check("clean: every line long enough and readable", good.text.every((l) => l.longEnough && !(l.contrast < l.contrastBar)), JSON.stringify(good.text.map((l) => [l.text, l.longEnough, l.contrast])));
  check("clean: the music rings out", good.sound?.ending?.verdict === "rings out", JSON.stringify(good.sound?.ending));
  check("clean: no silences", (good.sound?.silences ?? []).length === 0, JSON.stringify(good.sound?.silences));
  writeFileSync(path.join(out, "drill.json"), JSON.stringify({ checks, timing: { faulty: results.faulty.seconds, clean: results.clean.seconds },
    faultyProblems: bad.problems, cleanProblems: good.problems, loudness: [bad.sound?.loudnessLUFS, good.sound?.loudnessLUFS],
    reveal: [bad.sound?.reveal, good.sound?.reveal] }, null, 1));
  for (const c of checks) console.log(`${c.ok ? "ok  " : "FAIL"} ${c.name}${c.ok ? "" : `  ${c.detail}`}`);
  console.log(`watched in ${results.faulty.seconds.toFixed(1)} s and ${results.clean.seconds.toFixed(1)} s`);
  console.log("faulty problems:\n  " + bad.problems.join("\n  "));
  console.log("clean problems:\n  " + (good.problems.join("\n  ") || "(none)"));
} catch (error) {
  console.log(String(error.stack ?? error));
  checks.push({ name: "ran", ok: false, detail: String(error.message ?? error) });
}
bridge.kill();
process.stdout.write("", () => process.exit(checks.every((c) => c.ok) ? 0 : 1));
