#!/usr/bin/env node
// "The room follows the screen": the second Photonz reel of the commercial-VFX
// set, made the way an agent makes one, through the MCP bridge on the probe.
// A near-black laptop in a dark studio running Photonz (real captures of its
// windows on the screen); one real spot light in the room follows the light
// set on the screen. Treatment:
// queue/reels/treatments/photonz-the-room-follows-the-screen.md. Task
// `sizzle-reels-that-compete-with-commercial-vfx-or`.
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

// Real captures of Photonz windows (playtest -sc.png pictures).
const capture = (name) => path.join(repo, "queue/audits", name);
const SCREENS = {
  spot: capture("2026-12-07-real-light-doc-2-spot-sc.png"),
  raking: capture("2026-12-07-real-light-focus-walk-2-focus-back-sc.png"),
  window: capture("2026-12-07-real-light-doc-7-window-sc.png"),
  keys: capture("2026-12-07-lift-out-3-exploded-sc.png"),
  editor: capture("2026-12-08-match-cut-title-flying-sc.png"),
};

const W = 1920, H = 1080, LENGTH = 30;
const photonz = await connect("room-follows-the-screen");
const { must, call } = photonz;

try {
  const made = await must("new_video", { width: W, height: H, seconds: LENGTH });
  const doc = made.video?.id ?? made.document ?? made.id;
  const on = (extra) => ({ document: doc, ...extra });

  // The wall: a charcoal set filling the frame.
  await must("add_shape", on({ shape: "rectangle", frame: { x: 0, y: 0, width: W, height: H }, fill: "#0E1013", name: "Wall", seconds: 0, lengthSeconds: LENGTH }));

  // The laptop: one still per stretch, each shown in the same near-black
  // MacBook Pro, so a change of still reads as the screen changing.
  async function laptop(name, file, seconds, until, pose) {
    const id = idOf(await must("add_clip", on({ path: file, seconds, lengthSeconds: until - seconds })));
    await must("set_device", on({ layer: id, device: "macbook-pro", finish: "dark", fit: "fill" }));
    await must("set_layer", on({ layer: id, name, ...pose }));
    return id;
  }
  const lap1 = await laptop("Laptop, spot", SCREENS.spot, 0, 6.0, { depth: 140, swing: -24, tip: -8 });
  const lap2 = await laptop("Laptop, raking", SCREENS.raking, 6.0, 8.5, { depth: 140, swing: -24, tip: -8 });
  const lap3 = await laptop("Laptop, keys", SCREENS.keys, 12.5, 18.0, { depth: 140, swing: 26, tip: -10 });
  const lap4 = await laptop("Laptop, editor", SCREENS.editor, 18.0, 24.2, { depth: 120, swing: -14, tip: -12 });

  // Headlines lie flat on the wall (depth -68 under a real light), so the
  // grazing beam reveals them as it rakes across and they throw no second
  // copy of themselves (judge, pass 1).
  async function headline(name, text, x, y, size, seconds, until) {
    const id = idOf(await must("add_text", on({ text, x, y, fontSize: size, weight: 800, color: "#F3F5F8", shadow: false,
      fontName: "SF Pro Display", name, seconds, lengthSeconds: until - seconds, tracking: -0.035 })));
    await must("set_layer", on({ layer: id, depth: -68 }));
    return id;
  }
  const realLight = await headline("Real light.", "Real light.", 400, 400, 220, 8.5, 12.5);
  const everyFrame = await headline("In every frame.", "In every frame.", 560, 70, 110, 18.0, 24.2);
  // The end card: the wordmark, a thin brushed block just off the wall.
  const mark = idOf(await must("add_text", on({ text: "Photonz", x: 560, y: 380, fontSize: 230, weight: 700, color: "#C9CED6", shadow: false,
    fontName: "SF Pro Display", name: "Wordmark", seconds: 24.2, lengthSeconds: LENGTH - 24.2, tracking: -0.03 })));
  await must("extrude", on({ layer: mark, look: "brushed" }));
  // At the look's own depth its side reads as a second copy; a look also turns
  // the block, so it is laid flat again after.
  await must("extrude", on({ layer: mark, depth: 12 }));
  await must("set_layer", on({ layer: mark, depth: -48, swing: 0, tip: 0 }));
  const line = idOf(await must("add_text", on({ text: "Light anything.", x: 735, y: 700, fontSize: 64, weight: 500, color: "#B4BCC8", shadow: false,
    fontName: "SF Pro Display", name: "Line", seconds: 27.0, lengthSeconds: LENGTH - 27.0, tracking: 0.01 })));
  await must("set_layer", on({ layer: line, depth: -68 }));
  await must("set_keys", on({ layer: line, property: "opacity", keys: [{ seconds: 27.0, value: 0 }, { seconds: 27.9, value: 100 }] }));

  // One spot that follows the screen's light. It grazes (altitude 12 to 18):
  // a glowing screen is lit like paint by any light that faces it, which
  // lifts its blacks (22 unlit, 115 under a spot at 40 degrees, 12 at a graze;
  // Scripts/device-screen-under-real-light.mjs), so the light skims the wall
  // and the laptop's edges and never faces the screen.
  await must("set_light", on({ kind: "spot", angle: 178, altitude: 12, softness: 0.15, strength: 0.9, haze: 0.1, dust: 0.25,
    shaftColor: "#F2F5FF", shadowColor: "#040506" }));
  const light = [
    // seconds, angle, altitude, softness, strength
    [0, 179, 11, 0.15, 0.85], [3.9, 165, 14, 0.15, 0.9],
    [4.0, 172, 13, 0.15, 0.9], [8.4, 128, 17, 0.15, 0.9],
    [8.5, 178, 12, 0.12, 0.95], [12.4, 142, 18, 0.12, 0.95],
    [12.5, 4, 13, 0.2, 0.9], [17.9, 32, 18, 0.25, 0.9],
    [18.0, 176, 12, 0.18, 0.9], [23.5, 128, 18, 0.18, 0.95], [24.2, 128, 18, 0.18, 0.02],
    [25.0, 168, 50, 0.14, 0.02], [25.8, 160, 52, 0.14, 0.95], [29.0, 70, 56, 0.16, 1.0], [30, 85, 60, 0.3, 1.0],
  ];
  for (const [seconds, angle, altitude, softness, strength] of light) {
    await must("set_light", on({ seconds, angle, altitude, softness, strength, ease: "easeInAndOut" }));
  }

  // The camera. A key's curve is the move INTO it, so a cut is a key whose
  // curve is Hold: the frame keeps the shot's last key until that moment and
  // jumps there (Premiere's Hold).
  await must("set_camera", on({ reset: true }));
  await must("set_camera", on({ shutter: 180, perspective: 50 }));
  const cam = [
    // seconds, x, y, depth, tip, swing, curve into this key
    [0, -260, 80, 260, -6, -10],
    [3.95, -60, 40, 420, -4, -4, "Ease in out"],
    [4.0, 120, -40, 520, -2, 10, "Hold"],
    [8.3, 60, -20, 580, -4, 22, "Ease in out sine"],
    [8.5, -60, 20, 60, 0, -8, "Hold"],
    [12.45, 40, 0, 200, -2, 4, "Ease out expo"],
    [12.5, 260, 0, 360, -4, -14, "Hold"],
    [17.95, 120, -20, 560, -6, -6, "Ease in out sine"],
    [18.0, 0, -260, 160, 14, 0, "Hold"],
    [24.15, 180, 40, 480, 6, 4, "Ease in out sine"],
    [24.2, 0, 0, 0, 0, 0, "Hold"],
    [30, 0, 10, 180, 4, 0, "Ease out"],
  ];
  for (const [seconds, x, y, depth, tip, swing, curve] of cam) {
    await must("set_camera", on({ seconds, x, y, depth, tip, swing, ...(curve ? { curve } : {}) }));
  }
  // The whip into shot 3, smeared by the shutter.
  await must("set_camera", on({ seconds: 8.5, move: "whipLeft" }));
  // Focus: the laptop; the type then the laptop behind it; the laptop; type then screen; the wordmark.
  const focus = [[0, lap1], [6.0, lap2], [8.5, realLight], [12.5, lap3], [18.0, everyFrame], [20.4, everyFrame], [21.9, lap4], [24.2, mark]];
  for (const [seconds, layer] of focus) await must("set_camera", on({ seconds, focusOn: layer }));
  await must("set_camera", on({ seconds: 0, blur: 2.5 }));
  // The laptop turned away in shot 4 melts toward its far edge; less there.
  for (const [seconds, blur] of [[12.4, 2.5], [12.5, 1.0], [17.9, 1.0], [18.0, 2.5]]) await must("set_camera", on({ seconds, blur }));
  await must("set_camera", on({ seconds: 24.1, blur: 2.5 }));
  await must("set_camera", on({ seconds: 24.2, blur: 1 }));
  await must("set_camera", on({ bloom: 8, halation: 8 }));

  if (!flag("--no-music")) {
    const music = await must("make_music", on({ prompt: "dark premium product film, a low pulse with a soft tick on each cut, building through the middle, a warm wide chord opening at the reveal, then a soft sustained close",
      peakSeconds: 22.0, seconds: LENGTH, takes: 2 }), 590_000);
    console.log("music:", JSON.stringify(music).slice(0, 300));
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
