#!/usr/bin/env node
// Weight, width and line height as dials, made the way an agent makes them,
// through the MCP bridge on the probe (third pass of
// `kinetic-type-that-hits-letters-words-and-lines-a`, `KineticType.swift`):
// a word that thickens as it lands, a word that stretches out wide, a stack
// of lines that opens up, and a condensed headline slammed in.
//
// The words are placeholders (no brand); the treatments are techniques any
// reel can use. It is the sample the task's audit shows, nothing the app or
// the skill ships.
//
// It then MEASURES the exported video against the bar the weak version (the
// same lines with no dial keyed) fails: the thickening word's ink at least
// doubles, the stretching word's ink runs at least 1.5 times as wide, the
// stack's ink at least 1.35 times as tall, and through every keyed stretch
// the reading moves one way with no frame changing more than four times the
// frames either side of it (a dial turning, not a few faces stepping).
//
// Usage: node Scripts/kinetic-type-dials.mjs [out-folder]
// Writes <out>/kinetic-type-dials.mp4, -sheet.png and -bar.json. The probe
// must be built (Scripts/probe-app.sh); the bridge starts it. Needs ffmpeg.

import { spawn, spawnSync } from "node:child_process";
import { mkdirSync, writeFileSync } from "node:fs";
import path from "node:path";
import { fileURLToPath } from "node:url";

const repo = path.resolve(path.dirname(fileURLToPath(import.meta.url)), "..");
const out = path.resolve(process.argv[2] ?? "/tmp/kinetic-type-dials");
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
async function must(name, args, patience) {
  const answer = await rpc("tools/call", { name, arguments: args }, patience);
  const text = answer.result?.content?.find((part) => part.type === "text")?.text ?? "";
  if (answer.error || answer.result?.isError) throw new Error(`${name} ${JSON.stringify(args)}: ${answer.error?.message ?? text}`);
  try { return JSON.parse(text); } catch { return text; }
}

const W = 1920, H = 1080, length = 12;
const accent = "#FF9F0A";
// Each card: the words, its span, how it is set, and the one dial it turns.
const cards = [
  { text: "HEAVY", at: 0, hold: 3, fontSize: 300, weight: "thin", tracking: -0.02,
    reveal: { style: "maskReveal", unit: "word", landSeconds: 0.5 },
    dial: { property: "weight", from: [0.5, 100], to: [1.5, 900], curve: "Ease out" },
    bar: { reading: "ink", at: [0.45, 1.6], atLeast: 2.0 } },
  { text: "WIDE OPEN", at: 3, hold: 3, fontSize: 220, weight: "black", tracking: -0.02, color: accent,
    reveal: { style: "slamIn", unit: "word", staggerSeconds: 0.25, landSeconds: 3.5 },
    dial: { property: "stretch", from: [3.6, 60], to: [5.6, 150], curve: "Ease in out" },
    bar: { reading: "width", at: [3.65, 5.7], atLeast: 1.5 } },
  { text: "Every\nline\nopens.", at: 6, hold: 3, fontSize: 140, weight: "heavy", lineHeight: 0.85,
    emphasis: [{ text: "opens.", color: accent }],
    reveal: { style: "maskReveal", unit: "line", staggerSeconds: 0.12, landSeconds: 6.5 },
    dial: { property: "lineHeight", from: [6.6, 85], to: [8.6, 150], curve: "Ease in out" },
    bar: { reading: "height", at: [6.65, 8.7], atLeast: 1.35 } },
  { text: "COMPRESSED", at: 9, hold: 3, fontSize: 330, weight: "black", stretch: 55, tracking: -0.01,
    reveal: { style: "popIn", unit: "letter", staggerSeconds: 0.04, landSeconds: 9.5 },
    dial: { property: "weight", from: [9.6, 900], to: [11.6, 500], curve: "Ease in out" },
    bar: { reading: "ink", at: [11.7, 9.65], atLeast: 1.25 } },
];

const results = [];
function check(name, ok, why) { results.push({ name, ok: ok === true, why: ok === true ? why : (ok || why) }); }

/// Grey frames of the video at 960 by 540 from `start` for `seconds`.
function frames(video, start, seconds) {
  const w = 960, h = 540;
  const run = spawnSync("ffmpeg", ["-v", "error", "-ss", String(start), "-t", String(seconds), "-i", video,
    "-vf", `scale=${w}:${h}`, "-f", "rawvideo", "-pix_fmt", "gray", "-"], { maxBuffer: 1 << 30 });
  const size = w * h, list = [];
  for (let offset = 0; offset + size <= run.stdout.length; offset += size) list.push(run.stdout.subarray(offset, offset + size));
  return { w, h, list };
}
/// How much ink, how wide and how tall it runs: pixels brighter than mid grey.
function read(frame, w, h) {
  let ink = 0, minX = w, maxX = -1, minY = h, maxY = -1;
  for (let y = 0; y < h; y++) for (let x = 0; x < w; x++) {
    if (frame[y * w + x] > 110) { ink++; if (x < minX) minX = x; if (x > maxX) maxX = x; if (y < minY) minY = y; if (y > maxY) maxY = y; }
  }
  return { ink, width: maxX >= minX ? maxX - minX + 1 : 0, height: maxY >= minY ? maxY - minY + 1 : 0 };
}

try {
  await rpc("initialize", { protocolVersion: "2025-06-18", capabilities: {}, clientInfo: { name: "kinetic-type-dials", version: "1" } });
  const made = await must("new_video", { width: W, height: H, seconds: length });
  const document = made.video.id;
  await must("add_shape", { document, shape: "rectangle", frame: { x: 0, y: 0, width: W, height: H },
    fill: "#07080C", seconds: 0, lengthSeconds: length, name: "Backdrop" });
  for (const [index, card] of cards.entries()) {
    const count = card.text.split("\n").length;
    const lineHeight = card.fontSize * (card.lineHeight ?? 1.2);
    const answer = await must("add_text", {
      document, text: card.text, x: 120, y: Math.round(H / 2 - (lineHeight * count) / 2), width: W - 240,
      alignment: "center", fontSize: card.fontSize, weight: card.weight, color: card.color ?? "#FFFFFF",
      seconds: card.at, lengthSeconds: card.hold, shadow: false, name: `Card ${index + 1}`,
      ...(card.tracking ? { tracking: card.tracking } : {}), ...(card.lineHeight ? { lineHeight: card.lineHeight } : {}),
      ...(card.stretch ? { stretch: card.stretch } : {}), ...(card.emphasis ? { emphasis: card.emphasis } : {}),
      reveal: card.reveal,
    });
    card.layer = answer.layer;
    await must("set_keys", { document, layer: card.layer, property: card.dial.property, replace: true, keys: [
      { seconds: card.dial.from[0], value: card.dial.from[1], curve: card.dial.curve },
      { seconds: card.dial.to[0], value: card.dial.to[1] }] });
  }
  const read_ = await must("read_document", { document });
  const said = JSON.stringify(read_);
  check("read_document says the width", said.includes("\"stretch\":55") || "no stretch 55 in read_document", "stretch 55");
  for (const property of ["weight", "stretch", "lineHeight"]) {
    check(`${property} keys read back`, said.includes(`"property":"${property}"`) || `no ${property} keys in read_document`, "keyed");
  }

  const video = path.join(out, "kinetic-type-dials.mp4");
  await must("export", { document, format: "mp4", path: video }, 900_000);
  const sheet = await rpc("tools/call", { name: "contact_sheet", arguments: { document, count: 24, columns: 6, cellWidth: 320 } });
  const picture = sheet.result?.content?.find((part) => part.type === "image");
  if (picture) writeFileSync(path.join(out, "kinetic-type-dials-sheet.png"), Buffer.from(picture.data, "base64"));

  const bar = [];
  for (const card of cards) {
    const [a, b] = card.bar.at;
    const one = frames(video, a, 0.04), two = frames(video, b, 0.04);
    const before = read(one.list[0], one.w, one.h)[card.bar.reading];
    const after = read(two.list[0], two.w, two.h)[card.bar.reading];
    const ratio = after / Math.max(1, before);
    // Through the keyed stretch, frame by frame.
    const span = frames(video, card.dial.from[0] + 0.02, card.dial.to[0] - card.dial.from[0] - 0.04);
    const series = span.list.map((frame) => read(frame, span.w, span.h)[card.bar.reading]);
    const steps = series.slice(1).map((v, i) => v - series[i]);
    const rising = card.dial.to[1] > card.dial.from[1];
    const backwards = steps.filter((s) => (rising ? s < 0 : s > 0) && Math.abs(s) > Math.max(2, Math.abs(series.at(-1) - series[0]) * 0.01)).length;
    // A face stepping shows as one frame's change far bigger than the frames
    // either side of it; an eased curve changes its pace gradually. Steps
    // under 2% of the whole change are the video's own compression noise.
    const total = Math.abs(series.at(-1) - series[0]) || 1;
    let jump = 0;
    for (let i = 1; i + 1 < steps.length; i++) {
      const size = Math.abs(steps[i]);
      if (size < total * 0.02) continue;
      const around = (Math.abs(steps[i - 1]) + Math.abs(steps[i + 1])) / 2 || 1;
      jump = Math.max(jump, size / around);
    }
    bar.push({ text: card.text.replace(/\n/g, " "), dial: card.dial.property, reading: card.bar.reading,
      before, after, ratio: Number(ratio.toFixed(3)), bar: card.bar.atLeast, frames: series.length,
      backwards, biggestStepOverNeighbours: Number(jump.toFixed(2)) });
    check(`${card.text.split("\n")[0]}: ${card.bar.reading} x${ratio.toFixed(2)}`, ratio >= card.bar.atLeast || `x${ratio.toFixed(2)} under the bar of x${card.bar.atLeast}`, `bar x${card.bar.atLeast}`);
    check(`${card.text.split("\n")[0]}: turns smoothly`, (backwards === 0 && jump <= 4) || `${backwards} frames backwards, a step ${jump.toFixed(1)} x the frames beside it`, `${series.length} frames, no step over ${jump.toFixed(1)} x the frames beside it`);
  }
  writeFileSync(path.join(out, "kinetic-type-dials-bar.json"), JSON.stringify({ document, cards: bar }, null, 1));
  check("exported", true, video);
} catch (error) {
  check("reel", String(error.message ?? error));
}

for (const r of results) console.log(`${r.ok ? "ok  " : "FAIL"}  ${r.name}${r.ok ? `  (${r.why})` : `: ${r.why}`}`);
const failed = results.filter((r) => !r.ok).length;
console.log(failed ? `${failed} of ${results.length} failed` : `all ${results.length} passed`);
bridge.kill();
process.exit(failed ? 1 : 0);
