#!/usr/bin/env node
// Six frosted panes that glow from within, each in its own colour and
// shifting through a palette, standing in the Lamplighter hall's row (same
// pane size, spacing, floor, lantern and haze as Scripts/lamplighter-reel.mjs)
// so the glow is judged where it is meant to be used. A demo of the tool,
// not a cut of the Lamplighter film: that film is the user's to direct
// (task lamplighter-pass-8-exactly-the-film-the-user-dir). Task
// a-solid-can-glow-from-within-in-a-colour-frosted.
//
// Everything is made the way an agent makes it, through the MCP bridge on
// the probe: add_solid with material frosted-glass (glossy glass you see a
// soft blur through), glow, glowStrength, glowReach and glowCycle;
// Lamplighter's own terminal text in SF Mono put on each pane's face with
// set_model (no invented labels: the user, 2026-12-12); a glowOpacity key
// that raises each glow as its text arrives.
//
//   node Scripts/glowing-panes-reel.mjs <out-folder> [--clear] [--frames 0.5,2.5,4.5] [--sheet] [--export] [--size 720p]
//     --clear   the same set in clear glass with no glow: the before.
//
// The probe must be running (Scripts/probe-app.sh).

import { mkdirSync, writeFileSync } from "node:fs";
import path from "node:path";
import { connect, idOf } from "./reel-mcp.mjs";

const args = process.argv.slice(2);
const flag = (name) => args.includes(name);
const valueOf = (name) => { const i = args.indexOf(name); return i >= 0 ? args[i + 1] : undefined; };
const valued = ["--frames", "--size", "--depth", "--strength"];
const out = path.resolve(args.find((a, i) => !a.startsWith("--") && !valued.includes(args[i - 1])) ?? "/tmp/glowing-panes");
mkdirSync(out, { recursive: true });

const CLEAR = flag("--clear");
// 45 lets the glass read through its colour and keeps white text well over
// 4.5 to 1 in these deep colours (70 filled the pane like lit acrylic).
const STRENGTH = Number(valueOf("--strength") ?? 45);
const W = 1920, H = 1080, LENGTH = 5;
// The Lamplighter hall row: 300 by 250 panes on the floor at 880.
const PW = 300, PH = 250, FLOOR = 880, DEPTH = 60;
const hall = (i) => ({ x: 22 + i * 318, y: FLOOR - PH });
// Six deep colours a palette apart; each pane cycles from its own round the
// rest. Deep on purpose: a pale glow (yellow, sky, pink) puts white words
// under 4.5 to 1 at any strength that still reads as a glow.
const PALETTE = ["#FF6A1A", "#E8364F", "#C2309A", "#7A4BFF", "#2A6BFF", "#00876A"];
// Lamplighter's own terminals (Scripts/lamplighter-reel.mjs).
const TERMINALS = [
  "$ agent split right\n  pane 2 ready\n  ~ %",
  "$ npm run dev\n  ready on :3000\n  watching 214 files",
  "$ agent review\n  3 notes, 0 blockers\n  ok to merge",
  "$ git log --oneline\n  a3f9 split right\n  71c2 new pane",
  "$ tail -f build.log\n  linking\n  done in 4.1 s",
  "$ ssh studio\n  last login 09:41\n  ~ %",
];

const photonz = await connect("glowing-panes");
const { must, call } = photonz;

const made = await must("new_video", { width: W, height: H, seconds: LENGTH });
const doc = made.video?.id ?? made.document ?? made.id;
const on = (extra) => ({ document: doc, ...extra });
await must("add_shape", on({ shape: "rectangle", frame: { x: 0, y: 0, width: W, height: H }, fill: "#07080B", name: "Hall",
  seconds: 0, lengthSeconds: LENGTH }));

const panes = [];
for (let i = 0; i < 6; i++) {
  const a = hall(i);
  const cycle = [...PALETTE.slice(i), ...PALETTE.slice(0, i)];
  const glow = CLEAR ? {} : { glow: cycle[0], glowStrength: STRENGTH, glowReach: 12, glowCycle: cycle, glowCycleSeconds: 2.5 };
  const pane = idOf(await must("add_solid", on({ kind: "box", frame: { x: a.x, y: a.y, width: PW, height: PH }, height: PH / PW,
    depth: 0.05, material: CLEAR ? "clear-glass" : "frosted-glass", color: "#E8EEF2", roundness: 0.3, name: `Pane ${i + 1}`,
    seconds: 0, lengthSeconds: LENGTH, ...glow })));
  await must("set_layer", on({ layer: pane, depth: DEPTH }));
  const word = idOf(await must("add_text", on({ text: TERMINALS[i], x: a.x + 20, y: a.y + 22, fontSize: 18, fontName: "SF Mono",
    weight: 600, color: "#FFFFFF", shadow: false, seconds: 0, lengthSeconds: LENGTH, name: `Terminal ${i + 1}` })));
  await must("set_model", on({ layer: pane, surface: "Front", show: word }));
  if (!CLEAR) {
    // Each glow rises as its word arrives, left to right: it adds light.
    const at = 0.3 + i * 0.25;
    // The text shows up with it, so the pane lights as its words land.
    await must("set_keys", on({ layer: word, property: "opacity", keys: [
      { seconds: 0, value: 0, curve: "Hold" }, { seconds: at, value: 0 }, { seconds: at + 0.25, value: 100 }] }));
    await must("set_keys", on({ layer: pane, property: "glowOpacity", keys: [
      { seconds: 0, value: STRENGTH / 4 }, { seconds: at, value: STRENGTH / 4 }, { seconds: at + 0.6, value: STRENGTH, curve: "Ease out expo" }] }));
  }
  panes.push(pane);
}

// The Lamplighter lantern, rim, haze and glossy black floor.
await must("set_light", on({ kind: "bulb", angle: 178, altitude: 16, softness: 0.12, strength: 0.9, haze: 0.035, dust: 0.1,
  shaftColor: "#FFC98A", rim: true, rimAngle: 70, rimAltitude: 35, rimStrength: 0.18, rimColor: "#B9CBFF", rimSoftness: 0.4,
  floor: "glossy", floorColor: "#07080A", shadowColor: "#030304" }));
// One slow drift round the row from a three-quarter view, the floor in view
// for the coloured pools and reflections. Camera keys are [x, y, depth, tip,
// swing] as in the Lamplighter script.
const at = (px, py) => [px - W / 2, py - H / 2];
const DEPTH0 = Number(valueOf("--depth") ?? 0);
const CAM = [[...at(960, 760), DEPTH0, 4, 14], [...at(1010, 750), DEPTH0 + 20, 4, 8]];
for (const [k, [x, y, depth, tip, swing]] of CAM.entries())
  await must("set_camera", on({ seconds: k ? LENGTH : 0, x, y, depth, tip, swing, focalLength: 35, ...(k ? { curve: "Ease in out sine" } : {}) }));

writeFileSync(path.join(out, "set.json"), JSON.stringify({ doc, panes, clear: CLEAR }, null, 1));
const tag = CLEAR ? "clear" : "glow";
for (const seconds of (valueOf("--frames") ?? "0.5,2.5,4.5").split(",").map(Number)) {
  const { image } = await call("video_frame", on({ seconds, maxSize: 1920 }), 600_000);
  if (image) writeFileSync(path.join(out, `${tag}-${seconds}s.png`), Buffer.from(image.data, "base64"));
  console.log(`frame ${seconds}s`);
}
if (flag("--sheet")) {
  const { image } = await call("contact_sheet", on({ count: 10, columns: 5, cellWidth: 384 }), 900_000);
  if (image) writeFileSync(path.join(out, `${tag}-sheet.png`), Buffer.from(image.data, "base64"));
  console.log("sheet");
}
if (flag("--export")) {
  const file = path.join(out, `${tag}-panes.mp4`);
  await must("export", on({ format: "mp4", path: file, quality: "high", ...(valueOf("--size") ? { size: valueOf("--size") } : {}) }),
    5_400_000);
  console.log(`exported ${file}`);
}
photonz.close();
