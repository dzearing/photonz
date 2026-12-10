#!/usr/bin/env node
// "Lamplighter": the Ghoztty reel of the commercial-VFX set, made the way an
// agent makes one, through the MCP bridge on the probe. A small warm lantern
// (a real bulb light) drifts along a row of standing glass panes in a dark
// hall; each pane's terminal wakes as the light reaches it, and on the music's
// peak the six panes glide together into one split window. Treatment:
// queue/reels/treatments/ghoztty-lamplighter.md. Task
// `sizzle-reels-that-compete-with-commercial-vfx-or`.
//
// Everything in it is Photonz's own: the panes are add_solid boxes in clear
// glass (seconds and lengthSeconds keep them for the whole reel), the
// terminals are text layers standing just in front of the glass (inside it,
// a card is pushed up out of the solid and lands on its top edge), the lantern
// is set_light kind bulb keyed round the set, the floor is glossy black.
// All the panes stand at one depth so their feet share the floor: a pane
// further back drops to the floor while its text does not.
//
//   node Scripts/lamplighter-reel.mjs <out-folder> [--frames 2,6,12] [--sheet] [--export] [--size 720p] [--no-music] [--music <file>]
//
// The probe must be running (Scripts/probe-app.sh).

import { mkdirSync, writeFileSync } from "node:fs";
import path from "node:path";
import { connect, idOf } from "./reel-mcp.mjs";

const args = process.argv.slice(2);
const flag = (name) => args.includes(name);
const valueOf = (name) => { const i = args.indexOf(name); return i >= 0 ? args[i + 1] : undefined; };
const valued = ["--end-light", "--dust", "--floor", "--frames", "--size", "--music", "--frame-size", "--haze", "--bloom"];
const out = path.resolve(args.find((a, i) => !a.startsWith("--") && !valued.includes(args[i - 1])) ?? "/tmp/lamplighter");
mkdirSync(out, { recursive: true });

const W = 1920, H = 1080, LENGTH = 30;
const HAZE = Number(valueOf("--haze") ?? 0.06);
const DUST = Number(valueOf("--dust") ?? 0.12);
const FLOOR_FINISH = valueOf("--floor") ?? "glossy";
const BLOOM = Number(valueOf("--bloom") ?? 8); // percent
// Bar lines of a 120 bpm take (make_music counts bars back from the peak).
const [END_ANGLE, END_ALT] = (valueOf("--end-light") ?? "270,60").split(",").map(Number);
const BAR = (n) => +(1.95 + 2 * (n - 1)).toFixed(2);
const LOCK = BAR(10); // the panes lock into the window on the peak, 19.95 s

// The panes: 300 by 250 glass, one row across the hall, then a 3 by 2 window.
const PW = 300, PH = 250, FLOOR = 880, DEPTH = 60, TEXT_LIFT = 16;
const hall = (i) => ({ x: 22 + i * 318, y: FLOOR - PH });
const GX = (W - (3 * PW + 2 * 8)) / 2;
const grid = (i) => {
  const slot = [3, 0, 4, 1, 5, 2][i]; // which pane ends where: alternate rows so every pane travels
  return { x: GX + (slot % 3) * (PW + 8), y: FLOOR - PH * (slot < 3 ? 2 : 1) };
};
const TERMINALS = [
  "$ claude \"fix login\"\n  reading auth/\n  1 test fixed",
  "$ npm run dev\n  ready on :3000\n  watching 214 files",
  "$ codex review\n  3 notes, 0 blockers\n  ok to merge",
  "$ git log --oneline\n  a3f9 split right\n  71c2 new pane",
  "$ tail -f build.log\n  linking\n  done in 4.1 s",
  "$ ssh studio\n  last login 09:41\n  ~ %",
];
// When the lantern reaches each pane and it wakes.
const WAKE = [2.6, 6.6, 8.4, BAR(6) - 1.6, BAR(6) - 0.6, BAR(6) + 0.4];

// The shots: camera first and last key (x, y, depth, tip, swing), the curve
// into the last, and what holds focus. Every shot's first key is a Hold (a cut).
const SHOTS = [
  { name: "1 lantern enters", from: 0, to: BAR(3), focus: 0, blur: 1.0,
    cam: [[-600, 230, 520, 4, -22], [-470, 230, 580, 4, -14]] },
  { name: "2 along the row", from: BAR(3), to: BAR(5), focus: 2, blur: 0.6,
    cam: [[-420, 150, 260, 6, -34], [-120, 140, 300, 5, -22]] },
  { name: "3 pane 4 wakes", from: BAR(5), to: BAR(5) + 1, focus: 3, blur: 0.7,
    cam: [[0, 210, 600, 2, 10], [20, 210, 640, 2, 8]] },
  { name: "4 pane 5 wakes", from: BAR(5) + 1, to: BAR(6), focus: 4, blur: 0.7,
    cam: [[380, 200, 560, 2, -6], [400, 200, 600, 2, -8]] },
  { name: "5 the row lit", from: BAR(6), to: BAR(7) + 1, focus: 5, blur: 0.4,
    cam: [[260, -70, 160, 4, 10], [120, -90, 100, 5, 5]] },
  { name: "6 the panes gather", from: BAR(7) + 1, to: LOCK, focus: "grid", blur: 0.3,
    cam: [[0, -40, 40, 18, -10], [0, 30, 140, 10, 0]] },
  { name: "7 one window", from: LOCK, to: BAR(12) + 0.5, focus: "grid", blur: 0.35,
    cam: [[0, 80, 260, 4, 14], [0, 70, 330, 3, -6]] },
  { name: "8 wordmark", from: BAR(12) + 0.5, to: LENGTH, focus: "mark", blur: 0.5,
    cam: [[0, -60, -60, 0, 0], [0, -90, 40, -1, 0]] },
];

const photonz = await connect("lamplighter");
const { must, call } = photonz;

try {
  const made = await must("new_video", { width: W, height: H, seconds: LENGTH });
  const doc = made.video?.id ?? made.document ?? made.id;
  const on = (extra) => ({ document: doc, ...extra });

  await must("add_shape", on({ shape: "rectangle", frame: { x: 0, y: 0, width: W, height: H }, fill: "#07080B", name: "Hall", seconds: 0, lengthSeconds: LENGTH }));

  // The headline and the wordmark lie flat on the wall, high above the panes.
  async function wallWords(name, text, x, y, size, weight, color, seconds, until, tracking = -0.03) {
    const id = idOf(await must("add_text", on({ text, x, y, fontSize: size, weight, color, shadow: false,
      fontName: "SF Pro Display", name, seconds, lengthSeconds: until - seconds, tracking })));
    await must("set_layer", on({ layer: id, depth: -66 }));
    return id;
  }
  const headline = await wallWords("A pane per agent.", "A pane per agent.", 170, 170, 120, 800, "#EDE6DA", BAR(6) + 0.6, BAR(8) + 1);
  await must("set_layer", on({ layer: headline, reveal: { style: "maskReveal", unit: "word", seconds: BAR(6) + 0.6, staggerSeconds: 0.12, curve: "Ease out expo" } }));
  const mark = await wallWords("Ghoztty", "Ghoztty", 650, 30, 180, 700, "#D8D1C5", SHOTS[7].from, LENGTH);
  const line = await wallWords("Panes on command.", "Panes on command.", 735, 268, 56, 500, "#B9B2A6", SHOTS[7].from + 1.2, LENGTH, 0.01);
  await must("set_keys", on({ layer: line, property: "opacity", keys: [{ seconds: SHOTS[7].from + 1.2, value: 0 }, { seconds: SHOTS[7].from + 1.8, value: 100 }] }));

  const panes = [], terms = [];
  for (let i = 0; i < 6; i++) {
    const a = hall(i), b = grid(i);
    const pane = idOf(await must("add_solid", on({ kind: "box", frame: { x: a.x, y: a.y, width: PW, height: PH }, height: PH / PW, depth: 0.05,
      material: "clear-glass", color: "#D6E6EE", roundness: 0.3, name: `Pane ${i + 1}`, seconds: 0, lengthSeconds: LENGTH })));
    await must("set_layer", on({ layer: pane, depth: DEPTH }));
    const term = idOf(await must("add_text", on({ text: TERMINALS[i], x: a.x + 20, y: a.y + 22, fontSize: 18, fontName: "SF Mono", weight: 500,
      color: "#C9FFD9", shadow: false, seconds: 0, lengthSeconds: LENGTH, name: `Terminal ${i + 1}` })));
    await must("set_layer", on({ layer: term, depth: DEPTH + TEXT_LIFT }));
    // It wakes as the lantern reaches it: a flicker, then on.
    const w = WAKE[i];
    await must("set_keys", on({ layer: term, property: "opacity", keys: [
      { seconds: 0, value: 0, curve: "Hold" }, { seconds: w, value: 0 }, { seconds: w + 0.08, value: 80, curve: "Hold" },
      { seconds: w + 0.16, value: 15 }, { seconds: w + 0.3, value: 100 }] }));
    // Then the six glide together into one window, locking on the peak.
    const start = BAR(7) + 1.6 + i * 0.12;
    for (const [layer, dx, dy] of [[pane, 0, 0], [term, 20, 22]]) {
      await must("set_keys", on({ layer, property: "position", keys: [
        { seconds: 0, value: { x: a.x + dx, y: a.y + dy } }, { seconds: start, value: { x: a.x + dx, y: a.y + dy } },
        { seconds: LOCK - 0.1, value: { x: b.x + dx, y: b.y + dy }, curve: "Ease in out sine" }] }));
    }
    panes.push(pane); terms.push(term);
  }

  // The lantern: a warm bulb drifting left to right at knee height, rising
  // over the window as it forms, then behind the wordmark. A cool dim rim
  // from high behind so the hall reads before the lantern reaches it.
  await must("set_light", on({ kind: "bulb", angle: 178, altitude: 16, softness: 0.12, strength: 0.9, haze: HAZE, dust: DUST,
    shaftColor: "#FFC98A", rim: true, rimAngle: 70, rimAltitude: 72, rimStrength: 0.18, rimColor: "#B9CBFF", rimSoftness: 1,
    floor: FLOOR_FINISH, floorColor: "#07080A", shadowColor: "#030304" }));
  for (const [seconds, angle, altitude, strength] of [
    [0, 178, 16, 0.9], [WAKE[0] + 0.4, 160, 18, 0.9], [WAKE[2] + 0.4, 120, 20, 0.9], [BAR(6), 60, 20, 0.9], [BAR(7) + 1, 20, 22, 0.9],
    [BAR(8) + 1, 30, 24, 0.9], [LOCK, 92, 64, 1.0], [SHOTS[6].to - 0.05, 100, 70, 0.8], [SHOTS[7].from, END_ANGLE, END_ALT, 0.7], [LENGTH, END_ANGLE + 6, END_ALT, 0.7],
  ]) await must("set_light", on({ seconds, angle, altitude, strength, ease: "easeInAndOut" }));

  // The camera.
  await must("set_camera", on({ reset: true }));
  await must("set_camera", on({ shutter: 180, focalLength: 35 }));
  for (const [i, shot] of SHOTS.entries()) {
    const [a, b] = shot.cam;
    const end = i === SHOTS.length - 1 ? LENGTH : +(shot.to - 0.05).toFixed(2);
    await must("set_camera", on({ seconds: shot.from, x: a[0], y: a[1], depth: a[2], tip: a[3], swing: a[4], ...(i ? { curve: "Hold" } : {}) }));
    await must("set_camera", on({ seconds: end, x: b[0], y: b[1], depth: b[2], tip: b[3], swing: b[4], curve: i === SHOTS.length - 1 ? "Ease out" : "Ease in out sine" }));
    if (i === 3) await must("set_camera", on({ seconds: shot.from, move: "whipRight" }));
  }
  const focusLayer = (shot) => shot.focus === "mark" ? mark : shot.focus === "grid" ? panes[1] : terms[shot.focus];
  for (const shot of SHOTS) {
    if (shot.focus === "mark") {
      await must("set_camera", on({ seconds: shot.from, focusOn: panes[1] }));
      await must("set_camera", on({ seconds: shot.from + 0.6, focusOn: panes[1] }));
      await must("set_camera", on({ seconds: shot.from + 2.0, focusOn: mark }));
      continue;
    }
    await must("set_camera", on({ seconds: shot.from, focusOn: focusLayer(shot) }));
    await must("set_camera", on({ seconds: +(shot.to - 0.05).toFixed(2), focusOn: focusLayer(shot) }));
  }
  for (const shot of SHOTS) {
    await must("set_camera", on({ seconds: shot.from, blur: shot.blur }));
    if (shot.to < LENGTH) await must("set_camera", on({ seconds: +(shot.to - 0.05).toFixed(2), blur: shot.blur }));
  }
  await must("set_camera", on({ bloom: BLOOM, halation: 5 }));

  if (valueOf("--music")) {
    await must("add_clip", on({ path: path.resolve(valueOf("--music")), seconds: 0, untilSeconds: LENGTH }));
    console.log("music: reused", valueOf("--music"));
  } else if (!flag("--no-music")) {
    const music = await must("make_music", on({ prompt: "nocturnal and patient, a low warm drone, a soft glassy click as each light comes on, a slow pulse entering in the middle, building into a wide shimmering chord and a deep hit on the reveal, then a quiet resolved close, cinematic, wide dynamic range",
      bpm: 120, peakSeconds: LOCK, seconds: LENGTH, takes: 2 }), 590_000);
    writeFileSync(path.join(out, "music.json"), JSON.stringify(music, null, 1));
    const inUse = (music.takes ?? []).find((t) => t.inUse) ?? music;
    console.log("music: take", inUse.take, "jump", inUse.jumpDB, "dB");
  }

  console.log("document:", doc);
  const frames = (valueOf("--frames") ?? "").split(",").filter(Boolean).map(Number);
  for (const seconds of frames) {
    const { image } = await call("video_frame", on({ seconds, maxSize: Number(valueOf("--frame-size") ?? 960) }), 300_000);
    const file = path.join(out, `f-${seconds}.png`);
    writeFileSync(file, Buffer.from(image.data, "base64"));
    console.log("frame:", file);
  }
  if (flag("--sheet")) {
    const { image } = await call("contact_sheet", on({ count: 16, columns: 4, cellWidth: 400 }), 590_000);
    writeFileSync(path.join(out, "sheet.png"), Buffer.from(image.data, "base64"));
    console.log("sheet:", path.join(out, "sheet.png"));
  }
  if (flag("--export")) {
    const file = path.join(out, "lamplighter.mp4");
    const t0 = Date.now();
    await must("export", on({ format: "mp4", path: file, quality: "high", ...(valueOf("--size") ? { size: valueOf("--size") } : {}) }), 7_000_000);
    console.log(`wrote ${file} in ${((Date.now() - t0) / 1000).toFixed(0)} s`);
  }
} catch (error) {
  console.error(String(error.message ?? error));
  process.exitCode = 1;
}
photonz.close();
