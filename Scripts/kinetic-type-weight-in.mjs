#!/usr/bin/env node
// Weight that moves a piece at a time (task
// `kinetic-type-that-hits-letters-words-and-lines-a`, `TextRevealWeights`): a
// 12 second sample made the way an agent makes one, through the MCP bridge on
// the probe. Letters and words come in thin and thicken to their own weight
// (Weight In), a key word set apart thickens to black while the rest go to
// heavy, a slam gets heavier as it lands, and lines rise out of their
// baseline as they thicken.
//
// Measured, on the export: on the card whose words arrive together, the
// type's ink once every piece is on screen against its ink at rest must at
// least double (a reveal without the weight moving reads about 1.0 at the
// same moments: it is the weak version this bar fails); on both Weight In
// cards the ink must only grow through the arrival with no frame changing
// more than four times the frames either side of it, the baseline must stay
// put and the line keep its length within 15% (thickening in place).
//
// Usage: node Scripts/kinetic-type-weight-in.mjs [out-folder]
// Writes <out>/kinetic-type-weight-in.mp4, -sheet.png and -bar.json. The probe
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
// Each card: the words, its span, how it is set, its reveal; `bar` cards are
// measured from `opaqueAt` (every piece on screen, its weight still low) to
// `restAt`.
const cards = [
  { text: "HEAVIER", at: 0, hold: 3, fontSize: 300, weight: "black", tracking: -0.02,
    reveal: { style: "weightIn", unit: "letter", staggerSeconds: 0.05, lengthSeconds: 0.9, seconds: 0.3 },
    bar: { opaqueAt: 0.3 + 6 * 0.05 + 0.15, restAt: 2.4 } },
  // Both words together, so the frame every piece is on screen is the
  // frame each one is still thin: the bar's card.
  { text: "Every memory.", at: 3, hold: 3, fontSize: 190, weight: "heavy", tracking: -0.02,
    emphasis: [{ text: "memory.", color: accent, weight: "black" }],
    reveal: { style: "weightIn", unit: "word", staggerSeconds: 0, lengthSeconds: 1.0, seconds: 3.3 },
    bar: { opaqueAt: 3.3 + 0.16, restAt: 5.4, thickens: 2 } },
  { text: "DROP", at: 6, hold: 3, fontSize: 360, weight: "black", tracking: -0.01, color: accent,
    reveal: { style: "slamIn", unit: "word", fromWeight: "thin", lengthSeconds: 0.45, seconds: 6.4 } },
  { text: "Shared with\nfamily.", at: 9, hold: 3, fontSize: 170, weight: "heavy", lineHeight: 0.95,
    reveal: { style: "maskReveal", unit: "line", fromWeight: "light", staggerSeconds: 0.15, lengthSeconds: 1.0, seconds: 9.3 } },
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
/// How much ink (summed brightness over the backdrop), and the box the
/// plainly lit pixels fill: how wide and its bottom (the baseline).
function read(frame, w, h) {
  let ink = 0, minX = w, maxX = -1, maxY = -1;
  for (let y = 0; y < h; y++) for (let x = 0; x < w; x++) {
    const value = frame[y * w + x];
    const v = value - 20;
    if (v > 0) ink += v;
    if (value > 110) { if (x < minX) minX = x; if (x > maxX) maxX = x; if (y > maxY) maxY = y; }
  }
  return { ink, width: maxX >= minX ? maxX - minX + 1 : 0, bottom: maxY };
}

try {
  await rpc("initialize", { protocolVersion: "2025-06-18", capabilities: {}, clientInfo: { name: "kinetic-type-weight-in", version: "1" } });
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
      ...(card.emphasis ? { emphasis: card.emphasis } : {}),
      reveal: card.reveal,
    });
    card.layer = answer.layer;
  }
  const said = JSON.stringify(await must("read_document", { document }));
  check("read_document says Weight In", said.includes("\"style\":\"weightIn\"") || "no weightIn in read_document", "weightIn");
  check("read_document says a start weight", said.includes("\"fromWeight\":100") || "no fromWeight 100 in read_document", "fromWeight 100");

  const video = path.join(out, "kinetic-type-weight-in.mp4");
  await must("export", { document, format: "mp4", path: video }, 900_000);
  const sheet = await rpc("tools/call", { name: "contact_sheet", arguments: { document, count: 24, columns: 6, cellWidth: 320 } });
  const picture = sheet.result?.content?.find((part) => part.type === "image");
  if (picture) writeFileSync(path.join(out, "kinetic-type-weight-in-sheet.png"), Buffer.from(picture.data, "base64"));

  const bar = [];
  for (const card of cards.filter((c) => c.bar)) {
    const name = card.text.split("\n")[0];
    const one = frames(video, card.bar.opaqueAt, 0.04), two = frames(video, card.bar.restAt, 0.04);
    const thin = read(one.list[0], one.w, one.h), rest = read(two.list[0], two.w, two.h);
    const ratio = rest.ink / Math.max(1, thin.ink);
    const span = frames(video, card.bar.opaqueAt, card.bar.restAt - card.bar.opaqueAt);
    const series = span.list.map((frame) => read(frame, span.w, span.h));
    const inks = series.map((s) => s.ink);
    const steps = inks.slice(1).map((v, i) => v - inks[i]);
    const total = Math.abs(inks.at(-1) - inks[0]) || 1;
    const backwards = steps.filter((s) => s < 0 && Math.abs(s) > total * 0.01).length;
    let jump = 0;
    for (let i = 1; i + 1 < steps.length; i++) {
      const size = Math.abs(steps[i]);
      if (size < total * 0.02) continue;
      const around = (Math.abs(steps[i - 1]) + Math.abs(steps[i + 1])) / 2 || 1;
      jump = Math.max(jump, size / around);
    }
    // Thickening in place: the baseline stays put and the line keeps its
    // length to within 15% (each thin word is narrower about its own middle,
    // about 11% on a line of two heavy words; pieces spreading or closing up
    // as they came, the way Track In does, change it by 40% or more). Pixels at 960 wide; the export is 1920.
    const settled = series.filter((s) => s.width > 0);
    const drift = Math.max(...settled.map((s) => Math.abs(s.bottom - rest.bottom))) * 2;
    const spread = Math.max(...settled.map((s) => Math.abs(s.width - rest.width) / rest.width));
    bar.push({ text: card.text, ratio: Number(ratio.toFixed(3)), frames: inks.length, backwards,
      biggestStepOverNeighbours: Number(jump.toFixed(2)), baselineDriftPx: Number(drift.toFixed(1)),
      lengthChange: Number(spread.toFixed(3)) });
    if (card.bar.thickens) check(`${name}: ink x${ratio.toFixed(2)} from every piece on screen to rest`, ratio >= card.bar.thickens || `x${ratio.toFixed(2)} under the bar of x${card.bar.thickens}`, `bar x${card.bar.thickens}`);
    check(`${name}: thickens smoothly`, (backwards === 0 && jump <= 4) || `${backwards} frames backwards, a step ${jump.toFixed(1)} x the frames beside it`, `${inks.length} frames, no step over ${jump.toFixed(1)} x its neighbours`);
    check(`${name}: thickens in place`, (drift <= 4 && spread <= 0.15) || `the baseline moved ${drift.toFixed(1)} px, the line's length ${(spread * 100).toFixed(1)}%`, `baseline within ${drift.toFixed(1)} px, length within ${(spread * 100).toFixed(1)}%`);
  }
  writeFileSync(path.join(out, "kinetic-type-weight-in-bar.json"), JSON.stringify({ document, cards: bar }, null, 1));
  check("exported", true, video);
} catch (error) {
  check("reel", String(error.message ?? error));
}

for (const r of results) console.log(`${r.ok ? "ok  " : "FAIL"}  ${r.name}${r.ok ? `  (${r.why})` : `: ${r.why}`}`);
const failed = results.filter((r) => !r.ok).length;
console.log(failed ? `${failed} of ${results.length} failed` : `all ${results.length} passed`);
bridge.kill();
process.exit(failed ? 1 : 0);
