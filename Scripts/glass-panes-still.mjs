#!/usr/bin/env node
// Three Lamplighter panes in glossy glass you see a soft blur through, each
// with terminal text in SF Mono on its face and each glowing its own colour,
// under Lamplighter's own lantern, rim, haze and glossy black floor (the
// room's light unchanged). The first look the user asked for on task
// a-solid-can-glow-from-within-in-a-colour-frosted ("what the text and the
// glow looks like"). Made the way an agent makes it, through the MCP bridge
// on the probe.
//
//   node Scripts/glass-panes-still.mjs <out-folder> [--clear] [--strength 70] [--depth 420] [--size 1280]
//
// The probe must be running (Scripts/probe-app.sh).

import { mkdirSync, writeFileSync } from "node:fs";
import path from "node:path";
import { connect, idOf } from "./reel-mcp.mjs";

const args = process.argv.slice(2);
const flag = (name) => args.includes(name);
const valueOf = (name) => { const i = args.indexOf(name); return i >= 0 ? args[i + 1] : undefined; };
const valued = ["--strength", "--depth", "--size", "--swing", "--tip"];
const out = path.resolve(args.find((a, i) => !a.startsWith("--") && !valued.includes(args[i - 1])) ?? "/tmp/glass-panes-still");
mkdirSync(out, { recursive: true });

const CLEAR = flag("--clear");
const STRENGTH = Number(valueOf("--strength") ?? 70);
const W = 1920, H = 1080, LENGTH = 1;
// Lamplighter's pane: 300 by 250, 60 deep, standing on the floor at 880.
const PW = 300, PH = 250, FLOOR = 880, DEPTH = 60, GAP = 18;
const X0 = (W - (3 * PW + 2 * GAP)) / 2;
const COLOURS = ["#FF6A1A", "#7A4BFF", "#00876A"];
const TERMINALS = [
  "$ agent\n> add a dark mode\n  editing 3 files",
  "$ pnpm dev\n  ready on :5173\n  watching 214 files",
  "$ pnpm test\n  214 passed\n  done in 4.1 s",
];

const photonz = await connect("glass-panes-still");
const { must, call } = photonz;
const made = await must("new_video", { width: W, height: H, seconds: LENGTH });
const doc = made.video?.id ?? made.document ?? made.id;
const on = (extra) => ({ document: doc, ...extra });
await must("add_shape", on({ shape: "rectangle", frame: { x: 0, y: 0, width: W, height: H }, fill: "#07080B", name: "Hall",
  seconds: 0, lengthSeconds: LENGTH }));

for (let i = 0; i < 3; i++) {
  const a = { x: X0 + i * (PW + GAP), y: FLOOR - PH };
  const glow = CLEAR ? {} : { glow: COLOURS[i], glowStrength: STRENGTH, glowReach: 12 };
  const pane = idOf(await must("add_solid", on({ kind: "box", frame: { x: a.x, y: a.y, width: PW, height: PH }, height: PH / PW,
    depth: 0.05, material: CLEAR ? "clear-glass" : "frosted-glass", color: "#E8EEF2", roundness: 0.3, name: `Pane ${i + 1}`,
    seconds: 0, lengthSeconds: LENGTH, ...glow })));
  await must("set_layer", on({ layer: pane, depth: DEPTH }));
  const term = idOf(await must("add_text", on({ text: TERMINALS[i], x: a.x + 20, y: a.y + 22, fontSize: 18, fontName: "SF Mono",
    weight: 600, color: "#FFFFFF", shadow: false, seconds: 0, lengthSeconds: LENGTH, name: `Terminal ${i + 1}` })));
  await must("set_model", on({ layer: pane, surface: "Front", show: term }));
}

// Lamplighter's light as it is in the film, unchanged.
await must("set_light", on({ kind: "bulb", angle: 178, altitude: 16, softness: 0.12, strength: 0.9, haze: 0.035, dust: 0.1,
  shaftColor: "#FFC98A", rim: true, rimAngle: 70, rimAltitude: 35, rimStrength: 0.18, rimColor: "#B9CBFF", rimSoftness: 0.4,
  floor: "glossy", floorColor: "#07080A", shadowColor: "#030304" }));
await must("set_camera", on({ seconds: 0, x: 0, y: 760 - H / 2, depth: Number(valueOf("--depth") ?? 420),
  tip: Number(valueOf("--tip") ?? 4), swing: Number(valueOf("--swing") ?? 12), focalLength: 35 }));

writeFileSync(path.join(out, "set.json"), JSON.stringify({ doc, clear: CLEAR }, null, 1));
const started = Date.now();
const { image } = await call("video_frame", on({ seconds: 0.5, maxSize: Number(valueOf("--size") ?? 1280) }), 1_800_000);
const file = path.join(out, `${CLEAR ? "clear" : "glow"}-still.png`);
if (image) writeFileSync(file, Buffer.from(image.data, "base64"));
console.log(`${file} in ${((Date.now() - started) / 1000).toFixed(0)} s`);
photonz.close();
