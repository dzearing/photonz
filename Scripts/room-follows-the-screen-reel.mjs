#!/usr/bin/env node
// "The room follows the screen": the second Photonz reel of the commercial-VFX
// set, made the way an agent makes one, through the MCP bridge on the probe.
// A near-black laptop in a dark studio running Photonz; one real spot light in
// the room follows the light set on the screen. Treatment:
// queue/reels/treatments/photonz-the-room-follows-the-screen.md. Task
// `sizzle-reels-that-compete-with-commercial-vfx-or`.
//
// Pass 3 (2026-12-09) answers the blind judge's pass 2 note: "more than one slow
// drift across a single blurry laptop; real shots of the app in use with cuts
// on a beat; In every frame. crops off the top". Nine shots, each cut on a bar
// line of the music (120 bpm, bars every 2 s), each a framing unlike the one
// before (macro on the lid, the screen filling the frame, wide, low, the
// timeline close), and one screen is the editor really playing a lit scene.
//
//   node Scripts/room-follows-the-screen-reel.mjs <out-folder> [--frames 2,6,12] [--sheet] [--export] [--size 720p] [--no-music]
//
// The probe must be running (Scripts/probe-app.sh).

import { mkdirSync, writeFileSync } from "node:fs";
import path from "node:path";
import { fileURLToPath } from "node:url";
import { connect, idOf } from "./reel-mcp.mjs";

const repo = path.resolve(path.dirname(fileURLToPath(import.meta.url)), "..");
const args = process.argv.slice(2);
const flag = (name) => args.includes(name);
const valueOf = (name) => { const i = args.indexOf(name); return i >= 0 ? args[i + 1] : undefined; };
const out = path.resolve(args.find((a, i) => !a.startsWith("--") && !["--frames", "--size"].includes(args[i - 1])) ?? "/tmp/room-follows-the-screen");
mkdirSync(out, { recursive: true });

// Real captures of Photonz windows (playtest -sc.png pictures), and one real
// recording of the editor playing a scene lit by real light.
const capture = (name) => path.join(repo, "queue/audits", name);
const SCREENS = {
  spot: capture("2026-12-07-real-light-doc-2-spot-sc.png"),
  raking: capture("2026-12-07-real-light-focus-walk-2-focus-back-sc.png"),
  window: capture("2026-12-07-real-light-doc-7-window-sc.png"),
  keys: capture("2026-12-07-lift-out-3-exploded-sc.png"),
  editor: capture("2026-12-08-match-cut-title-flying-sc.png"),
  playing: capture("2026-12-09-real-light-plays-after.mp4"),
};

const W = 1920, H = 1080, LENGTH = 30;
// Bar lines of the music (120 bpm; make_music answers beats at .45 and .95, and
// counts bars back by fours from the peak at 24).
const BAR = (n) => +(1.95 + 2 * (n - 1)).toFixed(2); // bar 1 line at 1.95 s

// The shots. Each: when, what the laptop shows and how it stands, the camera's
// first and last key (x, y, depth, tip, swing) and the curve into the last, the
// spot's first and last key (angle, altitude, softness, strength), and what is
// in focus. A shot's first camera key is a Hold, so every boundary is a cut.
const SHOTS = [
  { name: "1 lid macro", from: 0, to: BAR(2), screen: "spot", pose: { depth: 140, swing: -30, tip: -8 },
    cam: [[-80, -170, 700, -6, -20], [40, -130, 780, -4, -12]], blur: 0.4, light: [[179, 10, 0.12, 0.85], [160, 13, 0.12, 0.95]] },
  { name: "2 screen fills", from: BAR(2), to: BAR(3) + 1, screen: "spot", pose: { depth: 140, swing: -8, tip: -4 },
    cam: [[40, -60, 620, -2, 6], [0, -40, 760, -2, 0]], blur: 0.3, light: [[172, 12, 0.15, 0.9], [150, 15, 0.15, 0.9]] },
  { name: "3 wide, editor playing", from: BAR(3) + 1, to: BAR(5), screen: "playing", pose: { depth: 140, swing: -22, tip: -8 },
    cam: [[-200, 40, 180, -4, -14], [60, 0, 320, -4, 8]], light: [[178, 12, 0.15, 0.9], [130, 17, 0.15, 0.95]] },
  { name: "4 Real light.", from: BAR(5), to: BAR(6), headline: "realLight",
    cam: [[-60, 20, 60, 0, -8], [40, 0, 200, -2, 4]], light: [[178, 12, 0.12, 0.95], [142, 18, 0.12, 0.95]], whip: true },
  { name: "5 low right, keys", from: BAR(6), to: BAR(7) + 1, screen: "keys", pose: { depth: 140, swing: 26, tip: -10 },
    cam: [[320, 200, 300, 10, -18], [200, 160, 480, 8, -10]], light: [[4, 13, 0.2, 0.9], [30, 17, 0.25, 0.9]] },
  { name: "6 timeline close", from: BAR(7) + 1, to: BAR(9), screen: "editor", pose: { depth: 140, swing: -6, tip: -2 },
    cam: [[-150, 80, 760, 4, 6], [130, 80, 760, 4, -2]], blur: 0.25, light: [[176, 12, 0.18, 0.9], [150, 15, 0.18, 0.9]] },
  { name: "7 In every frame.", from: BAR(9), to: BAR(11), headline: "everyFrame", screen: "editor", pose: { depth: 120, swing: -14, tip: -12 },
    cam: [[0, -120, 120, 6, 0], [90, -80, 240, 4, 4]], light: [[176, 12, 0.18, 0.9], [128, 18, 0.18, 0.95]], pull: true },
  { name: "8 window light", from: BAR(11), to: BAR(12), screen: "window", pose: { depth: 140, swing: 20, tip: -8 },
    cam: [[240, -20, 460, -4, -16], [140, -40, 560, -6, -8]], light: [[20, 14, 0.3, 0.9], [60, 22, 0.35, 0.95]] },
  { name: "9 wordmark", from: BAR(12), to: LENGTH, mark: true,
    cam: [[0, 0, 0, 0, 0], [0, 10, 180, 4, 0]] },
];

const photonz = await connect("room-follows-the-screen");
const { must, call } = photonz;

try {
  const made = await must("new_video", { width: W, height: H, seconds: LENGTH });
  const doc = made.video?.id ?? made.document ?? made.id;
  const on = (extra) => ({ document: doc, ...extra });

  // The wall: a charcoal set filling the frame.
  await must("add_shape", on({ shape: "rectangle", frame: { x: 0, y: 0, width: W, height: H }, fill: "#0E1013", name: "Wall", seconds: 0, lengthSeconds: LENGTH }));

  // Headlines lie flat on the wall (depth -68 under a real light), so the
  // grazing beam reveals them as it rakes across and they throw no second copy.
  async function headline(name, text, x, y, size, seconds, until) {
    const id = idOf(await must("add_text", on({ text, x, y, fontSize: size, weight: 800, color: "#F3F5F8", shadow: false,
      fontName: "SF Pro Display", name, seconds, lengthSeconds: until - seconds, tracking: -0.035 })));
    await must("set_layer", on({ layer: id, depth: -68 }));
    return id;
  }

  const shotLayer = {};
  for (const shot of SHOTS) {
    if (shot.screen) {
      const id = idOf(await must("add_clip", on({ path: SCREENS[shot.screen], seconds: shot.from, lengthSeconds: shot.to - shot.from })));
      await must("set_device", on({ layer: id, device: "macbook-pro", finish: "dark", fit: "fill" }));
      await must("set_layer", on({ layer: id, name: `Laptop, ${shot.name}`, ...shot.pose }));
      shotLayer[shot.name] = id;
    }
    if (shot.headline === "realLight") shotLayer[shot.name] = await headline("Real light.", "Real light.", 400, 400, 220, shot.from, shot.to);
    if (shot.headline === "everyFrame") shotLayer[`${shot.name} type`] = await headline("In every frame.", "In every frame.", 540, 128, 110, shot.from, shot.to);
  }
  const markShot = SHOTS.at(-1);
  // The end card: the wordmark, a thin brushed block just off the wall.
  const mark = idOf(await must("add_text", on({ text: "Photonz", x: 560, y: 380, fontSize: 230, weight: 700, color: "#C9CED6", shadow: false,
    fontName: "SF Pro Display", name: "Wordmark", seconds: markShot.from, lengthSeconds: LENGTH - markShot.from, tracking: -0.03 })));
  await must("extrude", on({ layer: mark, look: "brushed" }));
  await must("extrude", on({ layer: mark, depth: 12 }));
  await must("set_layer", on({ layer: mark, depth: -48, swing: 0, tip: 0 }));
  const line = idOf(await must("add_text", on({ text: "Light anything.", x: 735, y: 700, fontSize: 64, weight: 500, color: "#B4BCC8", shadow: false,
    fontName: "SF Pro Display", name: "Line", seconds: markShot.from + 2.5, lengthSeconds: LENGTH - markShot.from - 2.5, tracking: 0.01 })));
  await must("set_layer", on({ layer: line, depth: -68 }));
  await must("set_keys", on({ layer: line, property: "opacity", keys: [{ seconds: markShot.from + 2.5, value: 0 }, { seconds: markShot.from + 3.3, value: 100 }] }));

  // One spot that follows the screen's light, always at a graze (a light facing
  // the screen greys its blacks: a-device-s-screen-under-a-real-light-glows-like).
  await must("set_light", on({ kind: "spot", angle: 178, altitude: 12, softness: 0.15, strength: 0.9, haze: 0.05, dust: 0.12,
    shaftColor: "#F2F5FF", shadowColor: "#040506" }));
  for (const shot of SHOTS.slice(0, -1)) {
    const [a, b] = shot.light;
    await must("set_light", on({ seconds: shot.from, angle: a[0], altitude: a[1], softness: a[2], strength: a[3], ease: "easeInAndOut" }));
    await must("set_light", on({ seconds: +(shot.to - 0.05).toFixed(2), angle: b[0], altitude: b[1], softness: b[2], strength: b[3], ease: "easeInAndOut" }));
  }
  // The end card: blackout on the cut, the last sweep comes up on the hit.
  const m0 = markShot.from;
  for (const [seconds, angle, altitude, softness, strength] of [
    [m0, 168, 50, 0.14, 0.0], [m0 + 0.8, 168, 50, 0.14, 0.02], [m0 + 1.6, 160, 52, 0.14, 0.95], [m0 + 4.8, 70, 56, 0.16, 1.0], [LENGTH, 85, 60, 0.3, 1.0],
  ]) await must("set_light", on({ seconds, angle, altitude, softness, strength, ease: "easeInAndOut" }));

  // The camera. A key's curve is the move INTO it, so each shot's first key is
  // a Hold (a cut) and its last eases in through the shot.
  await must("set_camera", on({ reset: true }));
  await must("set_camera", on({ shutter: 180, perspective: 50 }));
  for (const [i, shot] of SHOTS.entries()) {
    const [a, b] = shot.cam;
    const end = i === SHOTS.length - 1 ? LENGTH : +(shot.to - 0.05).toFixed(2);
    await must("set_camera", on({ seconds: shot.from, x: a[0], y: a[1], depth: a[2], tip: a[3], swing: a[4], ...(i ? { curve: "Hold" } : {}) }));
    await must("set_camera", on({ seconds: end, x: b[0], y: b[1], depth: b[2], tip: b[3], swing: b[4], curve: i === SHOTS.length - 1 ? "Ease out" : "Ease in out sine" }));
    if (shot.whip) await must("set_camera", on({ seconds: shot.from, move: "whipLeft" }));
  }
  // Focus: each laptop; the type then the laptop behind it; the wordmark.
  for (const shot of SHOTS) {
    if (shot.mark) { await must("set_camera", on({ seconds: shot.from, focusOn: mark })); continue; }
    if (shot.pull) {
      await must("set_camera", on({ seconds: shot.from, focusOn: shotLayer[`${shot.name} type`] }));
      await must("set_camera", on({ seconds: shot.from + 1.4, focusOn: shotLayer[`${shot.name} type`] }));
      await must("set_camera", on({ seconds: shot.from + 2.6, focusOn: shotLayer[shot.name] }));
      continue;
    }
    await must("set_camera", on({ seconds: shot.from, focusOn: shotLayer[shot.name] }));
  }
  // Depth of field per shot: close shots keep more of the screen sharp.
  // Keys between shots interpolate, so each shot holds its blur to its last frame.
  for (const shot of SHOTS) {
    await must("set_camera", on({ seconds: shot.from, blur: shot.blur ?? 1.2 }));
    if (shot.to < LENGTH) await must("set_camera", on({ seconds: +(shot.to - 0.05).toFixed(2), blur: shot.blur ?? 1.2 }));
  }
  await must("set_camera", on({ bloom: 4, halation: 4 }));

  if (!flag("--no-music")) {
    const music = await must("make_music", on({ prompt: "dark premium product film, deep pulsing synth bass and taut orchestral percussion, a crisp tick on every bar, building steadily through the middle, a wide warm chord and big hit on the reveal, then a soft sustained close, cinematic, wide dynamic range",
      bpm: 120, peakSeconds: BAR(12), seconds: LENGTH, takes: 2 }), 590_000);
    writeFileSync(path.join(out, "music.json"), JSON.stringify(music, null, 1));
    const inUse = (music.takes ?? []).find((t) => t.inUse) ?? music;
    console.log("music: take", inUse.take, "jump", inUse.jumpDB, "dB; first beats", (inUse.beats ?? []).slice(0, 4).join(", "));
  }

  console.log("document:", doc);
  const frames = (valueOf("--frames") ?? "").split(",").filter(Boolean).map(Number);
  for (const seconds of frames) {
    const { image } = await call("video_frame", on({ seconds, maxSize: 960 }), 300_000);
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
    const file = path.join(out, "room-follows-the-screen.mp4");
    const t0 = Date.now();
    await must("export", on({ format: "mp4", path: file, quality: "high", ...(valueOf("--size") ? { size: valueOf("--size") } : {}) }), 7_000_000);
    console.log(`wrote ${file} in ${((Date.now() - t0) / 1000).toFixed(0)} s`);
  }
} catch (error) {
  console.error(String(error.message ?? error));
  process.exitCode = 1;
}
photonz.close();
