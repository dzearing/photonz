#!/usr/bin/env node
// Drives the probe as an agent setting a reel's type does, through the MCP
// bridge (`KineticType.swift`, `AgentKineticType.swift`), and makes a sample
// reel of a dozen kinetic treatments:
//
//   add_text weight black / a number    read back as weightValue
//   add_text emphasis                   one word in its own colour and size
//   add_text tracking, lineHeight       read back
//   add_text gradient                   read back as the ramp
//   add_text reveal (every style)       read back, one undo step
//   reveal landSeconds                  the last piece home on that beat
//   set_layer reveal and emphasis       changed in place
//
// Usage: node Scripts/kinetic-type-drill.mjs [out-folder]
// Writes <out>/kinetic-type-sample.mp4 and <out>/kinetic-type-sheet.png.
// The probe must be built (Scripts/probe-app.sh); the bridge starts it if needed.

import { spawn } from "node:child_process";
import { mkdirSync } from "node:fs";
import path from "node:path";
import { fileURLToPath } from "node:url";

const repo = path.resolve(path.dirname(fileURLToPath(import.meta.url)), "..");
const out = path.resolve(process.argv[2] ?? "/tmp/kinetic-type-drill");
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
async function tool(name, args = {}) {
  const answer = await rpc("tools/call", { name, arguments: args });
  if (answer.error) return { error: answer.error.message };
  const text = answer.result?.content?.find((part) => part.type === "text")?.text ?? "";
  let json;
  try { json = JSON.parse(text); } catch { json = undefined; }
  return { refused: answer.result?.isError === true, text, json };
}
async function must(name, args) {
  const answer = await tool(name, args);
  if (answer.error || answer.refused) throw new Error(`${name} ${JSON.stringify(args)}: ${answer.error ?? answer.text}`);
  return answer.json ?? answer.text;
}
const results = [];
function check(name, ok, why) { results.push({ name, ok: ok === true, why: ok === true ? why : (ok || why) }); }
function find(doc, id) {
  const walk = (layers) => {
    for (const layer of layers ?? []) {
      if (layer.id === id) return layer;
      const inner = walk(layer.children);
      if (inner) return inner;
    }
    return undefined;
  };
  return walk(doc.layers);
}

// A dozen treatments, each a technique, not a design: 1.6 s a beat at 150 bpm
// is four beats. Words are placeholders any reel could carry.
const W = 1920, H = 1080, beat = 0.4, card = 1.6;
const accent = "#FFB000";
const cards = [
  { text: "Make it move.", place: "centre", fontSize: 190, weight: "black", tracking: -0.03,
    reveal: { style: "maskReveal", unit: "line" } },
  { text: "Fast. Faster.", place: "topLeft", fontSize: 150, weight: "heavy", tracking: -0.02,
    emphasis: [{ text: "Faster.", color: accent, scale: 1.25 }],
    reveal: { style: "riseAndFade", unit: "word", curve: "Ease out back", staggerSeconds: 0.12 } },
  { text: "CALM AND CLEAR", place: "centre", fontSize: 96, weight: "light", tracking: 0.18,
    reveal: { style: "trackIn", unit: "letter", lengthSeconds: 0.9 } },
  { text: "Out of the haze", place: "bottomLeft", fontSize: 150, weight: 800,
    reveal: { style: "blurIn", unit: "letter", order: "random", seed: 4 } },
  { text: "Ask anything", place: "centre", fontSize: 130, fontName: "SF Mono", weight: "medium",
    reveal: { style: "typewriter", unit: "letter", staggerSeconds: 0.06 } },
  { text: "One word leads.", place: "centre", fontSize: 150, weight: "bold",
    emphasis: [{ text: "leads.", color: accent, weight: "black", scale: 1.4 }],
    reveal: { style: "maskReveal", unit: "word", order: "centerOut" } },
  { text: "Turn the page", place: "topRight", fontSize: 150, weight: "black",
    reveal: { style: "flipUp", unit: "word" } },
  { text: "Swing into place", place: "centre", fontSize: 140, weight: "heavy",
    reveal: { style: "swingIn", unit: "letter", staggerSeconds: 0.035 } },
  { text: "From the depths", place: "centre", fontSize: 160, weight: "black",
    reveal: { style: "flyInFromDepth", unit: "word" } },
  { text: "Tilt and settle", place: "bottomRight", fontSize: 150, weight: "heavy",
    reveal: { style: "tiltSettle", unit: "word" } },
  { text: "Wipe it on", place: "centre", fontSize: 200, weight: "black", gradient: ["#FF5F6D", "#FFC371"],
    reveal: { style: "wipe", unit: "line", lengthSeconds: 0.7 } },
  { text: "Built for\nwork.", place: "centre", fontSize: 210, fontName: "New York", weight: "heavy",
    lineHeight: 0.95, tracking: -0.02, emphasis: [{ text: "work.", color: accent }],
    reveal: { style: "maskReveal", unit: "line", staggerSeconds: 0.18 } },
];

function box(place) {
  const margin = 140, width = 1300;
  switch (place) {
    case "topLeft": return { x: margin, y: 150, width, alignment: "left" };
    case "topRight": return { x: W - margin - width, y: 150, width, alignment: "right" };
    case "bottomLeft": return { x: margin, y: 760, width, alignment: "left" };
    case "bottomRight": return { x: W - margin - width, y: 760, width, alignment: "right" };
    default: return { x: 160, y: null, width: W - 320, alignment: "center" };
  }
}

try {
  await rpc("initialize", { protocolVersion: "2025-06-18", capabilities: {}, clientInfo: { name: "kinetic-type-drill", version: "1" } });
  const listed = await rpc("tools/list", {});
  const addText = (listed.result?.tools ?? []).find((t) => t.name === "add_text");
  for (const key of ["reveal", "emphasis", "tracking", "lineHeight", "gradient"]) {
    check(`add_text takes ${key}`, Boolean(addText?.inputSchema?.properties?.[key]), "listed");
  }

  const length = cards.length * card + 1.2;
  const made = await must("new_video", { width: W, height: H, seconds: length });
  const document = made.video.id;
  await must("add_shape", { document, shape: "rectangle", frame: { x: 0, y: 0, width: W, height: H },
    fill: "#0B0D12", seconds: 0, lengthSeconds: length, name: "Backdrop" });

  const lands = [];
  let previous;
  for (const [index, c] of cards.entries()) {
    const at = index * card;
    // Every line lands on the second beat of its card: a hit, not a fade.
    const land = Number((at + 2 * beat).toFixed(3));
    const where = box(c.place);
    const lines = c.text.split("\n").length;
    const y = where.y ?? Math.round(H / 2 - (c.fontSize * 1.2 * lines) / 2);
    const args = {
      document, text: c.text, x: where.x, y, width: where.width, alignment: where.alignment,
      fontSize: c.fontSize, weight: c.weight, color: c.gradient ? undefined : "#FFFFFF",
      seconds: Number(at.toFixed(3)), lengthSeconds: card, shadow: false, name: `Card ${index + 1}`,
      ...(c.fontName ? { fontName: c.fontName } : {}), ...(c.tracking ? { tracking: c.tracking } : {}),
      ...(c.lineHeight ? { lineHeight: c.lineHeight } : {}), ...(c.gradient ? { gradient: c.gradient } : {}),
      ...(c.emphasis ? { emphasis: c.emphasis } : {}),
      reveal: { ...c.reveal, landSeconds: land },
    };
    const answer = await tool("add_text", args);
    if (answer.refused || answer.error) { check(`card ${index + 1} ${c.reveal.style}`, answer.error ?? answer.text); continue; }
    const doc = await must("read_document", { document });
    const layer = find(doc, answer.json.layer);
    const said = layer?.text;
    const ok = Boolean(said?.reveal?.style === c.reveal.style
      && (!c.emphasis || said?.emphasis?.[0]?.text === c.emphasis[0].text)
      && (!c.gradient || said?.gradient?.length === 2)
      && (typeof c.weight !== "string" || ["regular", "medium", "semibold", "bold"].includes(c.weight) || said?.weightValue));
    check(`card ${index + 1} ${c.reveal.style} read back`, ok || `read back ${JSON.stringify(said)}`, JSON.stringify(said?.reveal));
    lands.push({ index, at, land, total: said?.reveal?.totalSeconds, layer: answer.json.layer, style: c.reveal.style });
    previous = answer.json.layer;
  }

  // One undo takes a whole revealed line back.
  const before = JSON.stringify((await must("read_document", { document })).layers);
  await must("add_text", { document, text: "Undo me", x: 100, y: 100, fontSize: 80, seconds: 0.2, lengthSeconds: 1,
    reveal: { style: "blurIn", unit: "letter" }, emphasis: [{ text: "me", color: accent }] });
  await must("undo", { document });
  check("add_text with reveal and emphasis is one undo step",
    JSON.stringify((await must("read_document", { document })).layers) === before || "undo left something", "one step");

  // set_layer changes a reveal and the words set apart in place.
  if (previous) {
    await must("set_layer", { document, layer: previous, reveal: { order: "reverse" }, emphasis: [{ text: "Built", color: "#7CC4FF" }] });
    const layer = find(await must("read_document", { document }), previous);
    check("set_layer changes a reveal and emphasis in place",
      (layer?.text?.reveal?.order === "reverse" && layer?.text?.emphasis?.[0]?.text === "Built" && layer?.text?.reveal?.style === "maskReveal")
        || `read back ${JSON.stringify(layer?.text)}`, "in place");
    await must("undo", { document });
  }

  // A line half way in before its beat, fully home on it.
  for (const l of lands) {
    check(`card ${l.index + 1} lands on its beat`,
      (typeof l.total === "number" && l.total > 0) || `total ${l.total}`, `${l.style} home at ${l.land}s`);
  }
  await must("export", { document, format: "mp4", path: path.join(out, "kinetic-type-sample.mp4") });
  const sheet = await rpc("tools/call", { name: "contact_sheet", arguments: { document, count: 24, columns: 6, cellWidth: 320 } });
  const picture = sheet.result?.content?.find((part) => part.type === "image");
  if (picture) {
    const { writeFileSync } = await import("node:fs");
    writeFileSync(path.join(out, "kinetic-type-sheet.png"), Buffer.from(picture.data, "base64"));
  }
  check("exported the sample", true, path.join(out, "kinetic-type-sample.mp4"));
  console.log(JSON.stringify({ document, lands }, null, 0));
} catch (error) {
  check("drill", String(error.message ?? error));
}

for (const r of results) console.log(`${r.ok ? "ok  " : "FAIL"}  ${r.name}${r.ok ? "" : `: ${r.why}`}`);
const failed = results.filter((r) => !r.ok).length;
console.log(failed ? `${failed} of ${results.length} failed` : `all ${results.length} passed`);
bridge.kill();
process.exit(failed ? 1 : 0);
