#!/usr/bin/env node
// Lamplighter pass 8: the Ghoztty reel exactly as the user directed it on
// 2026-12-12 (task lamplighter-pass-8-exactly-the-film-the-user-dir). Made the
// way an agent makes it, through the MCP bridge on the probe.
//
// Every pane is the approved glass pane test (Scripts/glass-pane-test.mjs,
// draft 4): glossy glass you see a soft blur through, terminal words in SF
// Mono typing onto its face, its own colour coming in WHILE the words type, a
// glow that adds light to the room. Lamplighter's room light is set once and
// never keyed. Draft 2 follows the user's storyboard of 2026-12-12 17:45:
//
//   0.0 to  5.0  the six panes rise out of the floor where they stand as the camera pulls back; no words yet
//   5.0 to 14.8  one flowing camera move: it swings in to the left end and glides along the row
//                without stopping; each pane types and lights as the camera reaches it
//  14.8 to 19.0  it zooms out gracefully while the panes click into a three by two layout
//  19.7 to 20.3  a quick dip to the real Ghoztty window, hovering just above the glossy floor
//  20.3 to 23.6  a slow push in to the window
//  23.6 to 25.6  the camera rises to the Ghoztty title; the tagline shows at 25.2
//  27.0 to 30.0  the whole frame goes dark and dzearing.github.io/ghoztty sits centred (as approved in draft 2)
//
//   node Scripts/lamplighter-pass8.mjs <out-folder> [--scale 0.22223] [--frames 1,6,10] [--export] [--name x]
//        [--music <audio>] [--hero <png>] [--no-music]
//
// The probe must be running (Scripts/probe-app.sh).

import { mkdirSync, writeFileSync } from "node:fs";
import path from "node:path";
import { connect, idOf } from "./reel-mcp.mjs";

const args = process.argv.slice(2);
const flag = (name) => args.includes(name);
const valueOf = (name) => { const i = args.indexOf(name); return i >= 0 ? args[i + 1] : undefined; };
const valued = ["--frames", "--scale", "--name", "--music", "--hero", "--size", "--frame-size"];
const out = path.resolve(args.find((a, i) => !a.startsWith("--") && !valued.includes(args[i - 1])) ?? "/tmp/lamplighter-pass8");
mkdirSync(out, { recursive: true });

const S = Number(valueOf("--scale") ?? 1);
const s = (v) => v * S;
// Whole points: at --scale 0.22223 (240p drafts; the terminal type is then 4 pt, the least text can be) that is 426 by 240.
const W = Math.round(s(1920) / 2) * 2, H = Math.round(s(1080) / 2) * 2, LENGTH = 30;
// The approved pane (glass pane test draft 4). Its glow is softer here: the
// user on draft 1, "the panes are too colorful".
const STRENGTH = 42, REACH = s(20);
const PW = 300, PH = 250, FLOOR = 880, DEPTH = 60, GAP = 8;
const hall = (i) => ({ x: 22 + i * 318, y: FLOOR - PH });
// The layout they click into: three by two, centred, the bottom row on the floor.
const GX = (1920 - (3 * PW + 2 * GAP)) / 2;
const cell = (col, row) => ({ x: GX + col * (PW + GAP), y: FLOOR - PH - row * (PH + GAP) });
// The left three lift onto the top row, passing behind the right three, which slide left along the floor.
const TARGET = [cell(0, 1), cell(1, 1), cell(2, 1), cell(0, 0), cell(1, 0), cell(2, 0)];

// Real terminal work, one session per pane, in the terminal font. Muted hues:
// a different tint per pane, glass first (draft 1's were candy).
const PANES = [
  { text: "> fix the flaky test\n⏺ Bash(swift test)\n  ⎿ 42 tests passed", glow: "#C39479" },
  { text: "$ pnpm dev\n  VITE v6.0.3 ready\n  ➜ localhost:5173", glow: "#7994C3" },
  { text: "$ pnpm test\n ✓ 214 passed\n   done in 4.1s", glow: "#84B897" },
  { text: "$ git log --oneline\n a3f9e1c split right\n 71c20b4 new pane", glow: "#C3A979" },
  { text: "$ gh pr checks 214\n✓ build    1m12s\n✓ test     2m03s", glow: "#8F79C3" },
  { text: "$ swift build\n[412/412] Linking\nBuild complete!", glow: "#C3799C" },
];
// From the middle out, all risen before any words.
const RISE_ORDER = [4, 2, 0, 1, 3, 5];
const RISE = (i) => [0.3 + RISE_ORDER[i] * 0.45, 0.3 + RISE_ORDER[i] * 0.45 + 2.2];
// Each types and lights as the glide reaches it.
const TYPE_AT = [6.6, 7.8, 9.2, 10.6, 12.1, 13.5], TYPE_FOR = 1.4;
const CLICK = [15.6, 18.4], CUT = 20.0, DIP = 0.3;
const HERO_LIFT = 24; // hovering just above the floor
const MARK_AT = 23.4, TAG_AT = 25.2, END = 27.0, URL_AT = 27.5;
const MUSIC_LEVEL = [[0, 0], [26.5, 0], [30, -4]];

const photonz = await connect("lamplighter-pass8");
const { must, call } = photonz;
const made = await must("new_video", { width: W, height: H, seconds: LENGTH });
const doc = made.video?.id ?? made.document ?? made.id;
const on = (extra) => ({ document: doc, ...extra });
await must("add_shape", on({ shape: "rectangle", frame: { x: 0, y: 0, width: W, height: H }, fill: "#07080B", name: "Hall", seconds: 0, lengthSeconds: LENGTH }));

async function wallWords(name, text, x, y, size, weight, color, seconds, until, tracking = -0.03) {
  const id = idOf(await must("add_text", on({ text, x: s(x), y: s(y), fontSize: s(size), weight, color, shadow: false,
    fontName: "SF Pro Display", name, seconds, lengthSeconds: until - seconds, tracking })));
  await must("set_layer", on({ layer: id, depth: s(-66) }));
  return id;
}
// The title and its tagline on the wall above where the window hovers.
const mark = await wallWords("Ghoztty", "Ghoztty", 700, 70, 150, 700, "#D8D1C5", MARK_AT, END + 0.6);
await must("set_keys", on({ layer: mark, property: "opacity", keys: [{ seconds: MARK_AT, value: 0 }, { seconds: MARK_AT + 1.0, value: 100, curve: "Ease in out" }] }));
const tag = await wallWords("Tagline", "Every agent, one window.", 690, 262, 50, 500, "#CFC8BC", TAG_AT, END + 0.6, -0.01);
await must("set_layer", on({ layer: tag, reveal: { style: "maskReveal", unit: "word", seconds: TAG_AT, staggerSeconds: 0.16, curve: "Ease out" } }));

const panes = [], terms = [];
for (const [i, p] of PANES.entries()) {
  const a = hall(i), b = TARGET[i];
  const pane = idOf(await must("add_solid", on({ kind: "box", frame: { x: s(a.x), y: s(a.y), width: s(PW), height: s(PH) }, height: PH / PW,
    depth: 0.05, material: "frosted-glass", color: "#E8EEF2", roundness: 0.3, name: `Pane ${i + 1}`,
    seconds: 0, lengthSeconds: CUT, glow: p.glow, glowStrength: STRENGTH, glowReach: REACH })));
  await must("set_layer", on({ layer: pane, depth: s(DEPTH) }));
  const term = idOf(await must("add_text", on({ text: p.text, x: s(a.x + 20), y: s(a.y + 22), fontSize: s(18), fontName: "SF Mono",
    weight: 600, color: "#FFFFFF", shadow: false, seconds: 0, lengthSeconds: CUT, name: `Terminal ${i + 1}` })));
  await must("set_model", on({ layer: pane, surface: "Front", show: term }));
  const letters = p.text.replace(/\s/g, "").length;
  await must("set_layer", on({ layer: term, reveal: { style: "typewriter", unit: "letter", seconds: TYPE_AT[i], staggerSeconds: +(TYPE_FOR / letters).toFixed(4) } }));
  // Its colour comes in while its words type.
  await must("set_keys", on({ layer: pane, property: "glowOpacity", keys: [
    { seconds: 0, value: 0, curve: "Hold" }, { seconds: TYPE_AT[i], value: 0 },
    { seconds: TYPE_AT[i] + TYPE_FOR, value: STRENGTH, curve: "Ease in out" }] }));
  // Straight up out of the floor where it stands; later one eased move into its cell.
  const [r0, r1] = RISE(i);
  const pt = (x, y) => ({ x: s(x), y: s(y) });
  const c0 = CLICK[0] + (i % 3) * 0.12, c1 = CLICK[1] + (i % 3) * 0.12;
  await must("set_keys", on({ layer: pane, property: "position", keys: [
    { seconds: 0, value: pt(a.x, FLOOR + 4), curve: "Hold" },
    { seconds: r0, value: pt(a.x, FLOOR + 4), curve: "Ease in out sine" },
    { seconds: r1, value: pt(a.x, a.y), curve: "Hold" },
    { seconds: c0, value: pt(a.x, a.y), curve: "Ease in out sine" },
    { seconds: c1, value: pt(b.x, b.y) }] }));
  // The top row passes behind the bottom row on its way up.
  if (i < 3) await must("set_keys", on({ layer: pane, property: "depth", keys: [
    { seconds: c0, value: s(DEPTH), curve: "Ease in out sine" },
    { seconds: (c0 + c1) / 2, value: s(DEPTH - 90), curve: "Ease in out sine" },
    { seconds: c1, value: s(DEPTH) }] }));
  panes.push(pane); terms.push(term);
}

// The real Ghoztty window, hovering just above the glossy floor where the layout stood.
let hero = null;
const HERO = valueOf("--hero");
if (HERO) {
  const g = { x: s(GX), y: s(FLOOR - HERO_LIFT - 2 * PH - GAP), width: s(3 * PW + 2 * GAP), height: s(2 * PH + GAP) };
  hero = idOf(await must("add_solid", on({ kind: "box", frame: g, height: g.height / g.width, depth: 0.05,
    material: "clear-glass", color: "#D6E6EE", roundness: 0.3, name: "Ghoztty window", seconds: CUT, lengthSeconds: LENGTH - CUT })));
  await must("set_layer", on({ layer: hero, depth: s(DEPTH) }));
  const shot = idOf(await must("add_clip", on({ path: path.resolve(HERO), seconds: CUT, lengthSeconds: LENGTH - CUT })));
  // Sized to the pane BEFORE it goes on the face (a picture attached at its
  // own size grows the pane to it and sinks it into the floor).
  await must("set_layer", on({ layer: shot, ...g }));
  // Its words are meant to be read: the camera holds them sharp while it is on.
  await must("set_layer", on({ layer: shot, read: true }));
  await must("set_model", on({ layer: hero, surface: "Front", show: shot }));
}

// Lamplighter's room light, set once and never keyed: the glows add to it.
await must("set_light", on({ kind: "bulb", angle: 178, altitude: 16, softness: 0.12, strength: 0.9, haze: 0.035, dust: 0.1,
  shaftColor: "#FFC98A", rim: true, rimAngle: 70, rimAltitude: 35, rimStrength: 0.18, rimColor: "#B9CBFF", rimSoftness: 0.4,
  floor: "glossy", floorColor: "#07080A", shadowColor: "#030304" }));

// The two dips (into the window, and out to the address) and the address,
// over everything, flat on the frame.
// They stand in the scene just in front of the camera (a flat layer on a lit
// scene is a wall like any other), big enough to fill any view.
const dark = idOf(await must("add_shape", on({ shape: "rectangle", frame: { x: -3 * W, y: -3 * H, width: 7 * W, height: 7 * H }, fill: "#07080B", name: "Dip",
  seconds: CUT - DIP, lengthSeconds: LENGTH - CUT + DIP })));
await must("set_layer", on({ layer: dark, depth: s(500) }));
await must("set_keys", on({ layer: dark, property: "opacity", keys: [
  { seconds: CUT - DIP, value: 0, curve: "Ease in out" }, { seconds: CUT, value: 100, curve: "Ease in out" }, { seconds: CUT + DIP, value: 0, curve: "Hold" },
  { seconds: END, value: 0, curve: "Ease in out" }, { seconds: URL_AT, value: 100 }] }));
// White letters: the room's light dims a card standing at the camera to a cool
// grey (#ECE6DA came out 6.8 to 1); white reads 8.2 to 1 (2026-12-13, the
// readability pass, task words-meant-to-be-read-are-always-in-focus-lens).
const url = idOf(await must("add_text", on({ text: "dzearing.github.io/ghoztty", x: s(960 - 122), y: s(540 - 11), fontSize: s(18), weight: 500,
  color: "#FFFFFF", shadow: false, fontName: "SF Pro Display", name: "Link", seconds: URL_AT, lengthSeconds: LENGTH - URL_AT, tracking: 0.01 })));
await must("set_layer", on({ layer: url, depth: s(520) }));
await must("set_keys", on({ layer: url, property: "opacity", keys: [{ seconds: URL_AT + 0.1, value: 0 }, { seconds: URL_AT + 0.7, value: 100, curve: "Ease in out" }] }));

// One flowing camera, sampled from a smooth path (Catmull-Rom through these
// points) and keyed every 0.2 s on straight lines, so it never stops between keys.
await must("set_camera", on({ reset: true }));
await must("set_camera", on({ focalLength: 35, aperture: 5.6, shutter: 180, bloom: 3, halation: 4 }));
const D0 = 960 / (18 / 35);
const view = (cx, cy, width) => ({ x: s(cx - 960), y: s(cy - 540), depth: s(D0 * (1 - width / 1920)) });
// [seconds, centre x, centre y, width shown]. Distance: out 0 to 5, in 5 to 8.4,
// level through the glide, out 14.8 to 19; a new shot at the dip, in to 23.6, up and a little out to the title.
const PATH1 = [
  [0, 960, 720, 1150], [2.5, 960, 690, 1450], [5.0, 900, 640, 1820], [7.0, 560, 680, 1250],
  [8.4, 480, 700, 1000], [11.6, 1000, 700, 980], [14.8, 1520, 700, 960], [16.8, 1240, 640, 1420],
  [19.0, 960, 600, 1760], [CUT, 960, 595, 1800],
];
const PATH2 = [[CUT, 960, 700, 1750], [23.6, 960, 690, 1500], [25.6, 960, 420, 1560], [END, 960, 400, 1540], [LENGTH, 960, 400, 1530]];
function spline(points, t) {
  let k = points.findIndex((p, j) => j < points.length - 1 && t <= points[j + 1][0]);
  if (k < 0) k = points.length - 2;
  const P = (j) => points[Math.max(0, Math.min(points.length - 1, j))];
  const [p0, p1, p2, p3] = [P(k - 1), P(k), P(k + 1), P(k + 2)];
  const u = (t - p1[0]) / (p2[0] - p1[0]);
  // Smooth through the points; ease at the two ends of the path.
  const e = (k === 0 || k === points.length - 2) ? u : u;
  return [1, 2, 3].map((c) => {
    const m1 = (p2[c] - p0[c]) / ((p2[0] - p0[0]) || 1) * (p2[0] - p1[0]);
    const m2 = (p3[c] - p1[c]) / ((p3[0] - p1[0]) || 1) * (p2[0] - p1[0]);
    const h00 = 2 * e ** 3 - 3 * e ** 2 + 1, h10 = e ** 3 - 2 * e ** 2 + e, h01 = -2 * e ** 3 + 3 * e ** 2, h11 = e ** 3 - e ** 2;
    return h00 * p1[c] + h10 * m1 + h01 * p2[c] + h11 * m2;
  });
}
const camKeys = [];
for (let t = 0; t < CUT - 0.01; t += 0.2) camKeys.push([+t.toFixed(2), ...spline(PATH1, t), "Linear"]);
camKeys.push([CUT - 0.01, ...spline(PATH1, CUT - 0.01), "Linear"]);
for (let t = CUT; t <= LENGTH + 0.001; t += 0.2) camKeys.push([+t.toFixed(2), ...spline(PATH2, Math.min(t, LENGTH)), "Linear"]);
writeFileSync(path.join(out, "camera.json"), JSON.stringify(camKeys));
for (const [i, [seconds, cx, cy, width, curve]] of camKeys.entries()) {
  const square = seconds >= URL_AT + 0.05;
  await must("set_camera", on({ seconds, ...(square ? view(960, 540, 1180) : view(cx, cy, width)), tip: square ? 0 : 3, swing: square || seconds >= CUT ? 0 : 4, ...(i ? { curve } : {}) }));
}
// The first key takes its curve once the camera has a second one.
await must("set_camera", on({ seconds: 0, ...view(camKeys[0][1], camKeys[0][2], camKeys[0][3]), tip: 3, swing: 4, curve: "Linear" }));
for (const [seconds, layer] of [[0, panes[2]], [CUT, hero ?? panes[1]], [24.6, mark], [END, mark], [URL_AT + 0.05, url]])
  await must("set_camera", on({ seconds, focusOn: layer }));

if (valueOf("--music") && !flag("--no-music")) {
  const clip = idOf(await must("add_clip", on({ path: path.resolve(valueOf("--music")), seconds: 0, untilSeconds: LENGTH })));
  await must("set_sound", on({ layer: clip, level: MUSIC_LEVEL.map(([seconds, dB]) => ({ seconds, dB })) }));
}

writeFileSync(path.join(out, "set.json"), JSON.stringify({ doc, panes, terms, mark, tag, dark, url, hero }, null, 1));
console.log("document:", doc);
for (const seconds of (valueOf("--frames") ?? "").split(",").filter(Boolean).map(Number)) {
  const started = Date.now();
  const { image } = await call("video_frame", on({ seconds, maxSize: Number(valueOf("--frame-size") ?? 960) }), 900_000);
  if (image) writeFileSync(path.join(out, `f-${seconds}.png`), Buffer.from(image.data, "base64"));
  console.log(`frame ${seconds}s in ${((Date.now() - started) / 1000).toFixed(0)} s`);
}
if (flag("--export")) {
  const file = path.join(out, `${valueOf("--name") ?? "lamplighter-pass8"}.mp4`);
  const started = Date.now();
  await must("export", on({ format: "mp4", path: file, quality: "high", size: valueOf("--size") ?? "full" }), 9_000_000);
  console.log(`exported ${file} in ${((Date.now() - started) / 1000).toFixed(0)} s`);
}
photonz.close();
