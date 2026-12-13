#!/usr/bin/env node
// The one-pane test the user asked for on task
// a-solid-can-glow-from-within-in-a-colour-frosted (2026-12-12, 14:05: "a
// small video showing just the effect with the glass rising out of the
// ground and then text showing up and it glowing once that happens"). One
// Lamplighter pane in glossy glass you see a soft blur through, in
// Lamplighter's own room (lantern, cool rim, haze, glossy black floor),
// with a still camera:
//
//   0.0 to 1.8 s  the pane rises straight up out of the floor where it stands
//   2.0 to 3.3 s  terminal text in SF Mono types onto its face
//   2.0 to 3.0 s  the pane's colour comes in as the text types, adding light to the room
//
// Made the way an agent makes it, through the MCP bridge on the probe.
//
//   node Scripts/glass-pane-test.mjs <out-folder> [--frames 0.9,2.6,4.6] [--export] [--size 480p]
//        [--strength 40] [--colour #7A4BFF] [--reach 12]
//
// The probe must be running (Scripts/probe-app.sh).

import { mkdirSync, writeFileSync } from "node:fs";
import path from "node:path";
import { connect, idOf } from "./reel-mcp.mjs";

const args = process.argv.slice(2);
const flag = (name) => args.includes(name);
const valueOf = (name) => { const i = args.indexOf(name); return i >= 0 ? args[i + 1] : undefined; };
const valued = ["--frames", "--size", "--strength", "--colour", "--reach", "--name", "--pan", "--swing", "--x", "--scale", "--floor", "--round", "--tip"];
const out = path.resolve(args.find((a, i) => !a.startsWith("--") && !valued.includes(args[i - 1])) ?? "/tmp/glass-pane-test");
mkdirSync(out, { recursive: true });

// The scene drawn at a fraction of 1080p: --scale 0.25 makes a 480 by 270
// scene that exports at full size in a sixteenth of the pixels, stretched 2x
// for viewing (the user, 15:47: "render it in lower res to speed it up and
// stretch"). Every length in the set is scaled with it.
const S = Number(valueOf("--scale") ?? 1);
const STRENGTH = Number(valueOf("--strength") ?? 55);
const COLOUR = valueOf("--colour") ?? "#7A4BFF";
const REACH = Number(valueOf("--reach") ?? 20) * S;
const W = 1920 * S, H = 1080 * S, LENGTH = 5;
// Lamplighter's pane: 300 by 250, 60 deep, standing on the floor at 880.
const PW = 300 * S, PH = 250 * S, FLOOR = 880 * S, DEPTH = 60 * S;
const X = Number(valueOf("--x") ?? 420) * S, Y = FLOOR - PH;
const RISE = [0, 1.8], TYPE_AT = 2.0, TYPE_STAGGER = 0.03;
const TERMINAL = "$ pnpm test\n  214 passed\n  done in 4.1 s";
// The colour comes in while the text types (the user on draft 2: "can you
// have the color come in while the text does"): from the first letter to the
// last.
const GLOW = [TYPE_AT, TYPE_AT + TERMINAL.replace(/\s/g, "").length * TYPE_STAGGER];

const photonz = await connect("glass-pane-test");
const { must, call } = photonz;
const made = await must("new_video", { width: W, height: H, seconds: LENGTH });
const doc = made.video?.id ?? made.document ?? made.id;
const on = (extra) => ({ document: doc, ...extra });
await must("add_shape", on({ shape: "rectangle", frame: { x: 0, y: 0, width: W, height: H }, fill: "#07080B", name: "Hall",
  seconds: 0, lengthSeconds: LENGTH }));

const pane = idOf(await must("add_solid", on({ kind: "box", frame: { x: X, y: Y, width: PW, height: PH }, height: PH / PW,
  depth: 0.05, material: "frosted-glass", color: "#E8EEF2", roundness: Number(valueOf("--round") ?? 0.3), name: "Pane",
  seconds: 0, lengthSeconds: LENGTH, glow: COLOUR, glowStrength: STRENGTH, glowReach: REACH })));
await must("set_layer", on({ layer: pane, depth: DEPTH }));
const term = idOf(await must("add_text", on({ text: TERMINAL, x: X + 20 * S, y: Y + 22 * S, fontSize: 18 * S, fontName: "SF Mono",
  weight: 600, color: "#FFFFFF", shadow: false, seconds: 0, lengthSeconds: LENGTH, name: "Terminal" })));
// On the pane's face, so it rides up with the glass.
await must("set_model", on({ layer: pane, surface: "Front", show: term }));
await must("set_layer", on({ layer: term, reveal: { style: "typewriter", unit: "letter", seconds: TYPE_AT, staggerSeconds: TYPE_STAGGER } }));

// Straight up out of the floor where it stands, easing to a stop (it lands,
// so no overshoot).
await must("set_keys", on({ layer: pane, property: "position", keys: [
  { seconds: RISE[0], value: { x: X, y: FLOOR + 4 * S } },
  { seconds: RISE[1], value: { x: X, y: Y }, curve: "Ease out" }] }));
// Dark until its first letter, then lit as the words land.
await must("set_keys", on({ layer: pane, property: "glowOpacity", keys: [
  { seconds: 0, value: 0, curve: "Hold" }, { seconds: GLOW[0], value: 0 },
  { seconds: GLOW[1], value: STRENGTH, curve: "Ease in out" }] }));

// Lamplighter's light as it is in the film, unchanged and never keyed: the
// glow adds to it.
await must("set_light", on({ kind: "bulb", angle: 178, altitude: 16, softness: 0.12, strength: 0.9, haze: 0.035, dust: 0.1,
  shaftColor: "#FFC98A", rim: true, rimAngle: 70, rimAltitude: 35, rimStrength: 0.18, rimColor: "#B9CBFF", rimSoftness: 0.4,
  floor: valueOf("--floor") ?? "glossy", floorColor: "#07080A", shadowColor: "#030304" }));
// A still camera, a little to the side so the glass edge catches the light,
// turned toward the lantern so its warm haze is behind the pane: what the
// glass is for is the soft blurred view through it, and in front of the dark
// wall alone the pane read as a dark slab.
await must("set_camera", on({ seconds: 0, x: Number(valueOf("--pan") ?? -300) * S, y: 760 * S - H / 2, depth: 520 * S, tip: Number(valueOf("--tip") ?? 4),
  swing: Number(valueOf("--swing") ?? 10), focalLength: 35 }));

writeFileSync(path.join(out, "set.json"), JSON.stringify({ doc, pane, term }, null, 1));
for (const seconds of (valueOf("--frames") ?? "").split(",").filter(Boolean).map(Number)) {
  const started = Date.now();
  const { image } = await call("video_frame", on({ seconds, maxSize: 1280 }), 900_000);
  if (image) writeFileSync(path.join(out, `frame-${seconds}s.png`), Buffer.from(image.data, "base64"));
  console.log(`frame ${seconds}s in ${((Date.now() - started) / 1000).toFixed(0)} s`);
}
if (flag("--export")) {
  const file = path.join(out, `${valueOf("--name") ?? "glass-pane-test"}.mp4`);
  const started = Date.now();
  await must("export", on({ format: "mp4", path: file, quality: "high", size: valueOf("--size") ?? "480p" }), 5_400_000);
  console.log(`exported ${file} in ${((Date.now() - started) / 1000).toFixed(0)} s`);
}
photonz.close();
