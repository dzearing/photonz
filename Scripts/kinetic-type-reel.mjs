#!/usr/bin/env node
// A 30 second type-led reel made the way an agent makes one, through the MCP
// bridge on the probe, with every kinetic type tool of
// `kinetic-type-that-hits-letters-words-and-lines-a` (`KineticType.swift`,
// `AgentKineticType.swift`): weights past bold, a key word set apart, hollow
// letters, tracking keyed, and lines coming in by line, word or letter in a
// different entrance each beat, landing on the music's own beats.
//
// The words are a placeholder argument for Photonz itself (no brand, nothing
// private); the treatments are techniques any reel can use. It is the sample
// the task's audit shows, not anything the app or the skill ships.
//
// Usage: node Scripts/kinetic-type-reel.mjs [out-folder] [--no-music]
// Writes <out>/kinetic-type-reel.mp4, <out>/kinetic-type-reel-sheet.png and
// <out>/kinetic-type-reel.json (every line: its box, size, place, entrance and
// the beat it lands on), which Scripts/kinetic-type-bar.py measures.
// The probe must be built (Scripts/probe-app.sh); the bridge starts it.

import { spawn } from "node:child_process";
import { mkdirSync, writeFileSync } from "node:fs";
import path from "node:path";
import { fileURLToPath } from "node:url";

const repo = path.resolve(path.dirname(fileURLToPath(import.meta.url)), "..");
const args = process.argv.slice(2);
const music = !args.includes("--no-music");
const out = path.resolve(args.find((a) => !a.startsWith("--")) ?? "/tmp/kinetic-type-reel");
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
async function tool(name, args = {}, patience) {
  const answer = await rpc("tools/call", { name, arguments: args }, patience);
  if (answer.error) return { error: answer.error.message };
  const text = answer.result?.content?.find((part) => part.type === "text")?.text ?? "";
  let json;
  try { json = JSON.parse(text); } catch { json = undefined; }
  return { refused: answer.result?.isError === true, text, json };
}
async function must(name, args, patience) {
  const answer = await tool(name, args, patience);
  if (answer.error || answer.refused) throw new Error(`${name} ${JSON.stringify(args)}: ${answer.error ?? answer.text}`);
  return answer.json ?? answer.text;
}

const W = 1920, H = 1080, length = 30;
const accent = "#FF9F0A", cool = "#64D2FF";
// Where a line sits. Varied so no place holds more than two lines running.
const places = {
  centre: { x: 120, width: W - 240, alignment: "center" },
  left: { x: 150, width: 1400, alignment: "left" },
  right: { x: W - 150 - 1400, width: 1400, alignment: "right" },
};
// Each line: words, when its card starts (seconds), how long it holds, the
// beat it lands on (counted from its start), its place and size, its setting.
const lines = [
  { text: "Every pixel.", at: 0, hold: 2.4, landBeat: 2, place: "centre", y: 0.5, fontSize: 230, weight: "black",
    tracking: -0.03, emphasis: [{ text: "pixel.", color: accent }],
    reveal: { style: "slamIn", unit: "word", staggerSeconds: 0.5 } },
  { text: "MEASURED", at: 2.4, hold: 2.2, landBeat: 2, place: "left", y: 0.36, fontSize: 250, width: 1700, weight: "black",
    tracking: 0.02, hollow: 0.025, color: "#FFFFFF",
    reveal: { style: "popIn", unit: "letter", staggerSeconds: 0.04 } },
  { text: "to the point.", at: 2.4, hold: 2.2, landBeat: 3, place: "left", y: 0.66, fontSize: 130, weight: "light",
    emphasis: [{ text: "point.", weight: "black", color: accent }],
    reveal: { style: "maskReveal", unit: "word" } },
  { text: "Mark it up.", at: 4.6, hold: 2.2, landBeat: 2, place: "right", y: 0.7, fontSize: 190, weight: "heavy",
    tracking: -0.02, emphasis: [{ text: "up.", color: cool }],
    reveal: { style: "spinIn", unit: "letter", staggerSeconds: 0.035 } },
  { text: "Cut the video.", at: 6.8, hold: 2.2, landBeat: 2, place: "left", y: 0.24, fontSize: 180, weight: "black",
    tracking: -0.025, emphasis: [{ text: "video.", color: accent, scale: 1.2 }],
    reveal: { style: "flipUp", unit: "word" } },
  { text: "On the beat.", at: 9, hold: 2.6, landBeat: 3, place: "centre", y: 0.5, fontSize: 220, weight: "black",
    tracking: -0.03, reveal: { style: "slamIn", unit: "word", staggerSeconds: 0.5 } },
  { text: "Every word", at: 11.6, hold: 2.4, landBeat: 2, place: "right", y: 0.3, fontSize: 170, weight: "heavy",
    reveal: { style: "riseAndFade", unit: "letter", curve: "Ease out back", staggerSeconds: 0.04 } },
  { text: "hits.", at: 11.6, hold: 2.4, landBeat: 3, place: "right", y: 0.56, fontSize: 300, weight: "black",
    gradient: ["#FF375F", "#FF9F0A"], tracking: -0.03,
    reveal: { style: "slamIn", unit: "whole" }, trackOut: true },
  { text: "Ask for anything.", at: 14, hold: 2.4, landBeat: 3, place: "left", y: 0.42, fontSize: 130,
    fontName: "SF Mono", weight: "medium", emphasis: [{ text: "anything.", color: cool }],
    reveal: { style: "typewriter", unit: "letter", staggerSeconds: 0.06 } },
  { text: "CALM AND CLEAR", at: 16.4, hold: 2.2, landBeat: 3, place: "centre", y: 0.5, fontSize: 130, weight: "thin",
    tracking: 0.2, reveal: { style: "trackIn", unit: "letter", lengthSeconds: 1.0 } },
  { text: "Out of the haze", at: 18.6, hold: 2.2, landBeat: 2, place: "right", y: 0.74, fontSize: 170, weight: 800,
    emphasis: [{ text: "haze", fontName: "New York", weight: "regular" }],
    reveal: { style: "blurIn", unit: "letter", order: "random", seed: 7 } },
  { text: "BIG", at: 20.8, hold: 2.4, landBeat: 2, place: "centre", y: 0.46, fontSize: 520, weight: "black",
    hollow: 0.018, color: "#FFFFFF", tracking: 0.04,
    reveal: { style: "maskReveal", unit: "letter", order: "centerOut" } },
  { text: "Built for\nwork.", at: 23.2, hold: 2.6, landBeat: 3, place: "left", y: 0.5, fontSize: 220, fontName: "New York",
    weight: "heavy", lineHeight: 0.95, tracking: -0.02, emphasis: [{ text: "work.", color: accent }],
    reveal: { style: "maskReveal", unit: "line", staggerSeconds: 0.25 } },
  { text: "Photonz", at: 25.8, hold: 4.2, landBeat: 2, place: "centre", y: 0.46, fontSize: 280, weight: "black",
    tracking: -0.03, gradient: ["#FFFFFF", "#FF9F0A"],
    reveal: { style: "popIn", unit: "letter", staggerSeconds: 0.05 }, breathe: true },
  { text: "for Mac", at: 26.6, hold: 3.4, landBeat: 2, place: "centre", y: 0.64, fontSize: 110, weight: "light",
    tracking: 0.12, reveal: { style: "trackIn", unit: "letter" } },
];

const results = [];
function check(name, ok, why) { results.push({ name, ok: ok === true, why: ok === true ? why : (ok || why) }); }

try {
  await rpc("initialize", { protocolVersion: "2025-06-18", capabilities: {}, clientInfo: { name: "kinetic-type-reel", version: "1" } });
  const made = await must("new_video", { width: W, height: H, seconds: length });
  const document = made.video.id;
  await must("add_shape", { document, shape: "rectangle", frame: { x: 0, y: 0, width: W, height: H },
    fill: "#08090D", seconds: 0, lengthSeconds: length, name: "Backdrop" });

  // Music first, so the lines land on its own beats.
  let beats = [];
  if (music) {
    const scored = await tool("make_music", { document, prompt: "confident, bright electronic build with punchy drums and claps, uplifting, major key, drops at the end card",
      seconds: length, bpm: 120, peakSeconds: 25.8, takes: 1 }, 900_000);
    if (scored.refused || scored.error) {
      check("music", true, `no music: ${(scored.error ?? scored.text).slice(0, 160)}`);
    } else {
      beats = scored.json?.beats ?? scored.json?.takes?.[0]?.beats ?? [];
      check("music", true, `${beats.length} beats`);
    }
  }
  if (beats.length < 8) beats = Array.from({ length: length * 2 }, (_, i) => i * 0.5);
  const beatAfter = (seconds, count) => {
    const ahead = beats.filter((b) => b > seconds + 0.05);
    return ahead[Math.min(count - 1, ahead.length - 1)] ?? seconds + count * 0.5;
  };

  const placed = [];
  for (const [index, line] of lines.entries()) {
    const where = places[line.place];
    const count = line.text.split("\n").length;
    const lineHeight = line.fontSize * (line.lineHeight ?? 1.2);
    const y = Math.round(H * line.y - (lineHeight * count) / 2);
    const land = Number(beatAfter(line.at, line.landBeat).toFixed(3));
    const args = {
      document, text: line.text, x: where.x, y, width: line.width ?? where.width, alignment: where.alignment,
      fontSize: line.fontSize, weight: line.weight, color: line.gradient ? undefined : (line.color ?? "#FFFFFF"),
      seconds: line.at, lengthSeconds: line.hold, shadow: false, name: `Line ${index + 1}`,
      ...(line.fontName ? { fontName: line.fontName } : {}), ...(line.tracking ? { tracking: line.tracking } : {}),
      ...(line.lineHeight ? { lineHeight: line.lineHeight } : {}), ...(line.gradient ? { gradient: line.gradient } : {}),
      ...(line.emphasis ? { emphasis: line.emphasis } : {}), ...(line.hollow ? { hollow: line.hollow } : {}),
      reveal: { ...line.reveal, landSeconds: land },
    };
    const answer = await tool("add_text", args);
    if (answer.refused || answer.error) { check(`line ${index + 1}`, answer.error ?? answer.text); continue; }
    const layer = answer.json.layer;
    // Alive after it lands: a slow push on every line, and the two named
    // moves done with keys.
    const end = Number((line.at + line.hold).toFixed(3));
    await must("set_keys", { document, layer, property: "scale", replace: true, keys: [
      { seconds: land, value: 100, curve: "Linear" }, { seconds: end, value: 103 }] });
    if (line.trackOut) {
      await must("set_keys", { document, layer, property: "tracking", replace: true, keys: [
        { seconds: land + 0.6, value: -30, curve: "Ease in" }, { seconds: end, value: 450 }] });
      await must("set_keys", { document, layer, property: "opacity", replace: true, keys: [
        { seconds: land + 0.6, value: 100, curve: "Ease in" }, { seconds: end, value: 0 }] });
    }
    if (line.breathe) {
      await must("set_keys", { document, layer, property: "tracking", replace: true, keys: [
        { seconds: land, value: -30, curve: "Ease out" }, { seconds: end, value: 90 }] });
    }
    placed.push({ index, text: line.text, at: line.at, hold: line.hold, land, place: line.place, y: line.y,
      fontSize: line.fontSize, style: line.reveal.style, unit: line.reveal.unit, layer,
      keyWord: Boolean(line.emphasis || line.gradient || line.hollow) });
  }
  check("every line placed", placed.length === lines.length || `${placed.length} of ${lines.length}`, `${placed.length} lines`);
  const doc = await must("read_document", { document });
  const tracked = JSON.stringify(doc).includes("\"tracking\"");
  check("tracking keys read back", tracked || "no tracking in read_document", "keyed");

  await must("export", { document, format: "mp4", path: path.join(out, "kinetic-type-reel.mp4") }, 900_000);
  const sheet = await rpc("tools/call", { name: "contact_sheet", arguments: { document, count: 30, columns: 6, cellWidth: 320 } });
  const picture = sheet.result?.content?.find((part) => part.type === "image");
  if (picture) writeFileSync(path.join(out, "kinetic-type-reel-sheet.png"), Buffer.from(picture.data, "base64"));
  writeFileSync(path.join(out, "kinetic-type-reel.json"), JSON.stringify({ document, width: W, height: H, beats: beats.slice(0, 80), lines: placed }, null, 1));
  check("exported", true, path.join(out, "kinetic-type-reel.mp4"));
} catch (error) {
  check("reel", String(error.message ?? error));
}

for (const r of results) console.log(`${r.ok ? "ok  " : "FAIL"}  ${r.name}${r.ok ? `  (${r.why})` : `: ${r.why}`}`);
const failed = results.filter((r) => !r.ok).length;
console.log(failed ? `${failed} of ${results.length} failed` : `all ${results.length} passed`);
bridge.kill();
process.exit(failed ? 1 : 0);
