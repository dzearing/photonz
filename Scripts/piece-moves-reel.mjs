#!/usr/bin/env node
// Two scenes of the reference reel (plugin/skills/photonz/demo-reel/reel-example.html,
// the Office and the Keyboard scenes) rebuilt the way an agent builds them, through
// the MCP bridge on the probe, to count what each way costs
// (task `pieces-lifted-from-an-app-move-like-real-things`).
//
//   node Scripts/piece-moves-reel.mjs <out-folder> --today    every motion keyed by hand with set_keys,
//                                                           the reference's own numbers
//   node Scripts/piece-moves-reel.mjs <out-folder> --native   every motion one move_piece call
//   ...add --pieces <folder> for the cut pieces (office-base.png, office-card.png, office-win.png,
//      office-slide.png, sc-dlg.png, sc-key<N>.png, sc.json); /tmp/pm/pieces when left out.
//
// Both ways lay the same pieces, music, headlines, light and camera, so the
// only difference is how the pieces are moved. Writes <out>/<label>.mp4,
// <out>/<label>-sheet.png and <out>/<label>.json (the calls and keys it took).
// The probe must be built (Scripts/probe-app.sh); the bridge starts it.

import { spawn } from "node:child_process";
import { mkdirSync, readFileSync, writeFileSync } from "node:fs";
import path from "node:path";
import { fileURLToPath } from "node:url";

const repo = path.resolve(path.dirname(fileURLToPath(import.meta.url)), "..");
const args = process.argv.slice(2);
const native = args.includes("--native");
const label = native ? "native" : "today";
const piecesAt = args.indexOf("--pieces");
const pieces = piecesAt >= 0 ? args[piecesAt + 1] : "/tmp/pm/pieces";
const out = path.resolve(args.find((a, i) => !a.startsWith("--") && args[i - 1] !== "--pieces") ?? "/tmp/piece-moves");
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

// What moving the pieces cost: only the calls that move a piece are counted
// (the set, the pieces, the music, the headlines and the camera are the same
// both ways).
const cost = { calls: 0, keys: 0, clicks: 0, byTool: {} };
async function must(name, toolArgs = {}, { moves = false, patience } = {}) {
  const answer = await rpc("tools/call", { name, arguments: toolArgs }, patience);
  const parts = answer.result?.content ?? [];
  const text = parts.find((part) => part.type === "text")?.text ?? "";
  if (answer.error || answer.result?.isError) throw new Error(`${name} ${JSON.stringify(toolArgs)}: ${answer.error?.message ?? text}`);
  if (moves) {
    cost.calls += 1;
    cost.byTool[name] = (cost.byTool[name] ?? 0) + 1;
    cost.keys += toolArgs.keys?.length ?? 0;
    cost.clicks += toolArgs.clicks?.length ?? (toolArgs.click ? 1 : 0);
  }
  const image = parts.find((part) => part.type === "image");
  if (image) return { image: Buffer.from(image.data, "base64"), text };
  try { return JSON.parse(text); } catch { return text; }
}
const idOf = (made) => made?.layer ?? made?.id ?? made?.clip ?? made?.layers?.[0];

const W = 1920, H = 1200;
try {
  await rpc("initialize", { protocolVersion: "2025-06-18", capabilities: {}, clientInfo: { name: "piece-moves-reel", version: "1" } });
  const made = await must("new_video", { width: W, height: H, seconds: 20 });
  const doc = made.document ?? made.id;
  const on = (extra) => ({ document: doc, ...extra });

  // The music first, so every moment below can be a bar and beat.
  const listed = await must("list_music_presets", {});
  const presets = listed.presets ?? listed;
  const preset = presets.find((p) => /energ|upbeat|drive|pop/i.test(`${p.id} ${p.name}`)) ?? presets[0];
  const music = await must("place_music_preset", on({ preset: preset.id ?? preset.name, seconds: 20 }));
  const read = await must("read_document", on({}));
  const heard = (read.tracks ?? []).flatMap((t) => t.clips ?? []).map((c) => c.music).find((m) => m?.bars?.length);
  if (!heard) throw new Error("the music has no bars heard: " + JSON.stringify(music).slice(0, 400));
  const bpm = heard.bpm;
  const beat = 60 / bpm;
  // Where bar n starts, in seconds.
  const barAt = (n) => heard.bars[n - 1];
  // A moment of a scene, in beats from its first downbeat, as a bar and beat.
  const at = (sceneBar, beats) => {
    const bar = sceneBar + Math.floor(beats / 4);
    const inBar = Math.round((beats - 4 * Math.floor(beats / 4)) * 1000) / 1000 + 1;
    return inBar === 1 ? `bar ${bar}` : `bar ${bar} beat ${inBar}`;
  };
  const SCENE = 16 * beat;
  writeFileSync(path.join(out, `${label}-music.json`), JSON.stringify({ preset: preset.id ?? preset.name, bpm, bars: heard.bars.slice(0, 12) }, null, 1));

  // A still piece from bar `bar` for `seconds`, at a box.
  async function still(file, bar, seconds, box, extra = {}) {
    const clip = await must("add_clip", on({ path: path.join(pieces, file), seconds: barAt(bar), lengthSeconds: seconds }));
    const id = idOf(clip);
    await must("set_layer", on({ layer: id, ...box, ...extra }));
    return id;
  }
  async function headline(words, bar, seconds) {
    // A dark band under the words, as the reference's vignette: white words
    // never sit on a white canvas.
    const band = await must("add_shape", on({ shape: "rectangle", frame: { x: 0, y: 0, width: W, height: 190 },
      fill: "#0A0B0DE0", seconds: barAt(bar), lengthSeconds: seconds, name: "Headline band" }));
    const text = await must("add_text", on({ text: words, x: 72, y: 64, fontSize: 64, weight: "semibold", color: "#FFFFFF",
      seconds: barAt(bar), lengthSeconds: seconds, name: words }));
    const id = idOf(text);
    return id;
  }

  await must("set_light", on({ on: true }));

  // ---- The Office scene, bars 1 to 4: the card clicked lifts, the editor swings open beside the
  // chat like a door, its frame lifts out.
  const O = 1;
  const base = await still("office-base.png", O, SCENE, { x: 0, y: 0, width: W, height: H });
  const win = await still("office-win.png", O, SCENE, { x: 24, y: 150, width: 1480, height: 832 });
  const slide = await still("office-slide.png", O, SCENE, { x: 24 + 266, y: 150 + 52, width: 703, height: 395 }, { cornerRadius: 12 });
  const card = await still("office-card.png", O, SCENE, { x: 1530, y: 314, width: 380, height: 83 }, { cornerRadius: 14 });
  // The frame rides inside its window, as the reference nests it: the window and
  // its frame are one group that swings, and the frame lifts out of it.
  await must("run_command", on({ command: "group", arguments: { layers: [win, slide] } }));
  const afterGroup = await must("read_document", on({}));
  const findGroup = (layers) => {
    for (const layer of layers ?? []) {
      if ((layer.children ?? layer.layers ?? []).some((child) => child.id === win)) return layer.id;
      const inner = findGroup(layer.children ?? layer.layers);
      if (inner) return inner;
    }
  };
  const door = findGroup(afterGroup.layers) ?? win;
  await headline("Agent, side by side", O, SCENE);
  await must("set_camera", on({ seconds: barAt(O), depth: 0, x: 0, y: 0 }));
  await must("set_camera", on({ seconds: barAt(O) + SCENE - 0.1, depth: 90, x: -40, y: 10, ease: "easeInAndOut" }));

  if (native) {
    await must("move_piece", on({ layer: card, move: "lift", seconds: at(O, 3), beats: 0.5, hold: 1.5 * beat, click: true }), { moves: true });
    await must("move_piece", on({ layer: door, move: "hinge", edge: "right", seconds: at(O, 3.5), beats: 2 }), { moves: true });
    await must("move_piece", on({ layer: slide, move: "lift", seconds: at(O, 6), beats: 1, hold: 3.5 * beat, height: 200 }), { moves: true });
  } else {
    // The reference's own numbers (ofUpdate), keyed by hand.
    const k = (b, value, curve) => ({ seconds: at(O, b), value, ...(curve ? { curve } : {}) });
    await must("add_pointer", on({ clicks: [{ seconds: at(O, 3), x: 1720, y: 355 }] }), { moves: true });
    await must("set_keys", on({ layer: card, property: "depth", keys: [k(3, 0, "Ease out back"), k(3.5, 110), k(5, 110, "Ease in out"), k(5.8, 0)] }), { moves: true });
    await must("set_keys", on({ layer: card, property: "scale", keys: [k(3, 100, "Ease out back"), k(3.5, 107), k(5, 107, "Ease in out"), k(5.8, 100)] }), { moves: true });
    // A door on its right edge: the free (left) edge has to come TOWARD the viewer,
    // which on this axis is a positive swing. Getting this sign wrong swings it through the set.
    await must("set_keys", on({ layer: door, property: "rotationY", pivot: { x: 1, y: 0.5 }, keys: [k(3.5, 85, "Ease out"), k(5.5, 0)] }), { moves: true });
    await must("set_keys", on({ layer: door, property: "opacity", keys: [k(3.5, 0, "Linear"), k(3.75, 100)] }), { moves: true });
    await must("set_keys", on({ layer: slide, property: "depth", keys: [k(6, 0, "Ease out back"), k(7, 200), k(9.5, 200, "Ease in out"), k(10.75, 0)] }), { moves: true });
    await must("set_keys", on({ layer: slide, property: "scale", keys: [k(6, 100, "Ease out back"), k(7, 105), k(9.5, 105, "Ease in out"), k(10.75, 100)] }), { moves: true });
    await must("set_keys", on({ layer: slide, property: "rotationX", keys: [k(6, 0, "Ease out back"), k(7, -5), k(9.5, -5, "Ease in out"), k(10.75, 0)] }), { moves: true });
    await must("set_keys", on({ layer: slide, property: "rotationY", keys: [k(6, 0, "Ease out back"), k(7, 4), k(9.5, 4, "Ease in out"), k(10.75, 0)] }), { moves: true });
  }

  // ---- The Keyboard scene, bars 5 to 8: the shortcuts dialog drops in and its keys are played on the beat.
  const K = 5;
  const sc = JSON.parse(readFileSync(path.join(pieces, "sc.json"), "utf8"));
  const dx = (W - sc.dialog[0]) / 2, dy = 150;
  await still("office-base.png", K, SCENE + 2, { x: 0, y: 0, width: W, height: H }, { opacity: 0.35 });
  const dialog = await still("sc-dlg.png", K, SCENE + 2, { x: dx, y: dy, width: sc.dialog[0], height: sc.dialog[1] });
  const keys = [];
  for (const [i, key] of sc.keys.entries()) {
    const [x, y, w, h] = key.box;
    const id = await still(`sc-key${i}.png`, K, SCENE + 2, { x: dx + x, y: dy + y, width: w, height: h });
    // Keys stand a little proud of the dialog, so a press has somewhere to go.
    await must("set_layer", on({ layer: id, depth: 12 }));
    keys.push({ id, ...key });
  }
  await headline("Keyboard first", K, SCENE);
  // Which keys are played, and on which beat: ⌘K, then Space, then B, then ⌘Z.
  const played = [];
  const find = (row, cap) => keys.find((k) => k.row === row && k.cap === cap);
  played.push([find(0, "⌘"), 4], [find(0, "K"), 4.5], [find(1, "Space"), 7], [find(2, "B"), 8.5],
              [find(5, "⌘"), 10], [find(5, "Z"), 10.5]);
  if (native) {
    await must("move_piece", on({ layer: dialog, move: "flip", edge: "top", seconds: at(K, 0.25), beats: 2, height: 600 }), { moves: true });
    for (const [key, b] of played) {
      await must("move_piece", on({ layer: key.id, move: "press", seconds: at(K, b), beats: 0.9 }), { moves: true });
    }
  } else {
    const k = (b, value, curve) => ({ seconds: at(K, b), value, ...(curve ? { curve } : {}) });
    await must("set_keys", on({ layer: dialog, property: "depth", keys: [k(0.25, 900, "Ease out"), k(2.25, 0)] }), { moves: true });
    await must("set_keys", on({ layer: dialog, property: "rotationX", keys: [k(0.25, 25, "Ease out"), k(2.25, 0)] }), { moves: true });
    await must("set_keys", on({ layer: dialog, property: "opacity", keys: [k(0.25, 0, "Linear"), k(0.6, 100)] }), { moves: true });
    for (const [key, b] of played) {
      await must("set_keys", on({ layer: key.id, property: "depth",
        keys: [k(b - 0.1, 12, "Ease in"), k(b, 0, "Linear"), k(b + 0.45, 0, "Ease out"), k(b + 0.9, 12)] }), { moves: true });
    }
  }
  await must("set_camera", on({ seconds: barAt(K), depth: 0, x: 0, y: 0 }));
  await must("set_camera", on({ seconds: barAt(K) + SCENE - 0.1, depth: 100, x: 30, y: -20, ease: "easeInAndOut" }));

  const film = path.join(out, `${label}.mp4`);
  await must("export", on({ format: "mp4", path: film, size: "1080p", quality: "standard" }), { patience: 590_000 });
  const sheet = await must("contact_sheet", on({ fromSeconds: barAt(O), toSeconds: barAt(K) + SCENE, count: 24, columns: 6, cellWidth: 320 }));
  if (sheet.image) writeFileSync(path.join(out, `${label}-sheet.png`), sheet.image);
  // Close-ups at the moments that matter, for the audit.
  const moments = { "card-lifted": barAt(O) + 3.6 * beat, "door-half-open": barAt(O) + 4.5 * beat,
                    "door-open": barAt(O) + 6 * beat, "slide-lifted": barAt(O) + 8 * beat,
                    "dialog-landing": barAt(K) + 1.5 * beat, "cmd-k-down": barAt(K) + 4.1 * beat };
  for (const [name, seconds] of Object.entries(moments)) {
    const frame = await must("video_frame", on({ seconds, maxSize: 1280 }));
    if (frame.image) writeFileSync(path.join(out, `${label}-${name}.png`), frame.image);
  }
  writeFileSync(path.join(out, `${label}.json`), JSON.stringify({ label, document: doc, bpm, sceneSeconds: SCENE, cost,
    film, ids: { base, win, door, slide, card, dialog, keys: keys.map((k) => k.id) } }, null, 1));
  console.log(JSON.stringify({ label, cost, film }));
} finally {
  bridge.stdin.end();
  bridge.kill();
}
