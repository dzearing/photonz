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
// Pass 5 (2026-12-09) shoots on the three tools this reel was waiting on: a
// device screen drawn as sharp as the camera sees it, a screen that keeps its
// blacks under a light facing it (so the key comes up off the graze, 30 to 40
// degrees), and a key, a cool rim and a glossy floor. The judge's pass 4 note,
// "the same hero framing loops", is answered by giving each laptop shot its own
// framing (macro on the lid as it turns through the light, the screen filling
// the frame, floor level with its reflection, the profile against the rim, the
// timeline, a high angle) and the headlines are brushed solids standing off the
// wall instead of flat words.
//
// Pass 10 (2026-12-09) shoots the laptop Photonz now draws as machined
// aluminium (key caps, a polished chamfer, an etched glass trackpad), which a
// real light meets as its own 3D parts rather than a flat picture of it. Lit,
// it now stands as big as it is drawn unlit, where the picture of it stood
// about a sixth smaller, so each laptop stands a little nearer the wall. Its
// metal shows the colour of whatever lights it, and in passes 8 and 9 only
// the cool rim reached the deck (the key's pool fell on the wall above it), so
// the deck read blue: the key now comes in higher (46 to 52 degrees) so it
// lands on the laptop, softer (0.35 to 0.4), and the key and rim are a
// near-white cool. The real lid leans back, so where the camera is close on
// the screen a key from the front left is mirrored in the glass as a blown
// dot over the app; those shots are keyed from the right instead.
// Pass 11 (2026-12-09): pass 10 judged 4 and 3 for materials, "soft screen
// UI", and every laptop shot was out of focus. Each shot's focus now holds to
// its last frame (it slid toward the next headline), the lit room focuses on
// where a laptop really stands, and the laptop shots blur 0.5, not 1.2.
// Pass 12: the timeline close frames lower (y 150), off the editor's black
// canvas, which three of the four judges of passes 10 and 11 called dead.
// Pass 13 answers the user's note on pass 4, "every frame is blurry and
// fake", measured by Scripts/reel-sharpness.py (films crisp 0.82 to 0.92, every
// pass of ours 0.36 to 0.53). Two causes were Photonz's own and are fixed in
// the app: under a real light the camera's motion blur smeared a pushed-in pan
// with a swing 1.4 to 2.3 times as far as the picture moved, and a whip on a
// pushed-in camera threw the laptop clean out of the frame (the judges' flash
// at 9.9 s). In the reel: shot 3's screen is a full-size capture of the editor
// (it was an 850 px clip stretched to the screen), shot 8 shows the extruded
// Glass headline under a spot (its capture's caption ran off the frame), the
// end card is 4 s (it held 6) under a harder spot with little depth of field
// (its pool was a big soft blob), shot 2's screen is crisp UI (a callout in a
// zoom) instead of a soft lit render, bloom and halation are halved again,
// the rim is back down at 40 degrees and 0.15 (at 72 its soft box lay on the
// screen glass as a big soft disc, judge 15's blob), and the haze is 0.6 of
// what it was.
// Pass 14: pass 13 judged 4 and 4 like pass 12. Its judges: blown highlights
// wash out the type (the spot on the headline shots and the end card is 0.35,
// was 0.9 to 1.0), a 7 s editor hold from 15 to 22 s (shot 7 now shows the
// Glass render, the payoff, and shot 8 a match cut), and the opening crops the
// UI at the frame edge (shot 1 pulls back to the whole laptop, shot 2 frames
// the whole screen). Shot 3's key comes down to 0.75 (a blown gleam on the lid).
//
//   node Scripts/room-follows-the-screen-reel.mjs <out-folder> [--frames 2,6,12] [--sheet] [--export] [--size 720p] [--no-music] [--music <file.wav>]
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
const out = path.resolve(args.find((a, i) => !a.startsWith("--") && !["--frames", "--size", "--music", "--rim", "--frame-size", "--lift", "--blur-scale", "--mark-blur", "--head", "--bloom", "--shutter", "--dust", "--haze-scale"].includes(args[i - 1])) ?? "/tmp/room-follows-the-screen");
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
  // Pass 6: captures with no headline in them (the in-app "Real light." with
  // its own shadow read as doubled text to both judges).
  glossy: capture("2026-12-09-lit-set-4-glossy-sc.png"),
  rim: capture("2026-12-09-lit-set-3-rim-sc.png"),
  windowAfter: capture("2026-12-08-real-light-window-after-sc.png"),
  // Pass 13: full-size captures, no caption in them.
  paused: capture("2026-12-09-real-light-plays-paused-sc.png"),
  glass: capture("2026-12-07-real-light-glass-walk-3-angle-sc.png"),
  callout: capture("2026-12-07-callouts-keycaps-2-callout-in-zoom-sc.png"),
  lifted: capture("2026-12-07-lift-out-app-lifted-sc.png"),
  matchCut: capture("2026-12-08-match-cut-every-shared-part-sc.png"),
};

const W = 1920, H = 1080, LENGTH = 28;
// How near the wall each laptop stands against the lift its shot names
// (pass 10: the lit laptop is drawn as big as the unlit one now).
const LIFT = Number(valueOf("--lift") ?? 0.45);
// Diagnostics for what softens a frame: scale every shot's depth-of-field blur
// and the light's haze, and set bloom,halation, the shutter and the dust.
const BLUR_SCALE = Number(valueOf("--blur-scale") ?? 1);
const HAZE_SCALE = Number(valueOf("--haze-scale") ?? 0.6);
const [BLOOM, HALATION] = (valueOf("--bloom") ?? "0.5,0.25").split(",").map(Number);
const SHUTTER = Number(valueOf("--shutter") ?? 180);
const DUST = Number(valueOf("--dust") ?? 0.1);
// How strong the spot is on the headline shots and the end card. Pass 13:
// at 0.9 to 1.0 the pool behind the type burned to near white, white type on
// white (crisp 0.20 at 10 to 11 s); half that keeps the wall dark round it.
const HEAD = Number(valueOf("--head") ?? 0.35);
// The rim: --rim angle,altitude,strength[,softness] to try another. Pass 9
// (2026-12-09) puts it back up at 72 degrees and 0.25, where it outlines the
// lid, as a soft box (softness 1): at pass 5 the same rim as small as the key
// was a blown-out dot on the screen (57 by 56 px at 13 s), and passes 6 to 8
// hid it low at 40 degrees and 0.12.
const RIM = (() => {
  const [rimAngle, rimAltitude, rimStrength, rimSoftness] = (valueOf("--rim") ?? "24,40,0.15,1").split(",").map(Number);
  return { rimAngle, rimAltitude, rimStrength, ...(Number.isFinite(rimSoftness) ? { rimSoftness } : {}) };
})();
// Bar lines of the music (120 bpm; make_music answers beats at .45 and .95, and
// counts bars back by fours from the peak at 24).
const BAR = (n) => +(1.95 + 2 * (n - 1)).toFixed(2); // bar 1 line at 1.95 s

// The shots. Each: when, what the laptop shows and how it stands, the camera's
// first and last key (x, y, depth, tip, swing) and the curve into the last, the
// spot's first and last key (angle, altitude, softness, strength), and what is
// in focus. A shot's first camera key is a Hold, so every boundary is a cut.
const SHOTS = [
  // spin: the laptop's own turn through the shot (rotationY keys), so the key's
  // gleam travels along the lid and the rim outlines it. light keys: angle,
  // altitude, softness, strength, haze (none where the screen must be read).
  { name: "1 lid macro", from: 0, to: BAR(2), screen: "lifted", pose: { depth: 140, swing: -30, tip: -8 }, spin: [-40, -22],
    cam: [[-120, -170, 700, -6, -20], [0, -60, 380, -4, -10]], blur: 0.3, light: [[60, 40, 0.4, 0.9, 0.04], [70, 44, 0.4, 0.95, 0.04]] },
  { name: "2 screen fills", from: BAR(2), to: BAR(3) + 1, screen: "callout", pose: { depth: 140, swing: 0, tip: -4 },
    cam: [[30, -60, 560, -2, 4], [0, -50, 640, -2, 0]], blur: 0.3, light: [[34, 32, 0.4, 0.9, 0], [42, 36, 0.4, 0.95, 0]] },
  { name: "3 floor level, editor playing", from: BAR(3) + 1, to: BAR(5), screen: "paused", pose: { depth: 140, swing: -18, tip: -8 }, spin: [-26, -12], blur: 0.5,
    cam: [[-160, 160, 200, 8, -12], [40, 140, 320, 6, 6]], light: [[150, 48, 0.35, 0.75, 0.03], [124, 52, 0.35, 0.8, 0.03]] },
  { name: "4 Real light.", from: BAR(5), to: BAR(6), headline: "realLight",
    cam: [[-60, 20, 60, 0, -8], [40, 0, 200, -2, 4]], light: [[100, 66, 0.15, HEAD, 0.05], [84, 70, 0.15, HEAD, 0.05]], whip: true, blur: 0.6 },
  { name: "5 profile on the rim", from: BAR(6), to: BAR(7) + 1, screen: "keys", pose: { depth: 140, swing: 52, tip: -8 }, spin: [58, 44], blur: 0.5,
    cam: [[260, 40, 360, 2, -26], [140, 30, 460, 2, -16]], light: [[40, 40, 0.35, 0.75, 0.03], [60, 44, 0.35, 0.8, 0.03]] },
  { name: "6 timeline close", from: BAR(7) + 1, to: BAR(9), screen: "editor", pose: { depth: 140, swing: -6, tip: -2 },
    cam: [[-150, 150, 760, 4, 6], [130, 150, 760, 4, -2]], blur: 0.25, light: [[60, 40, 0.4, 0.9, 0], [70, 44, 0.4, 0.9, 0]] },
  { name: "7 In every frame.", from: BAR(9), to: BAR(11), headline: "everyFrame", screen: "glass", pose: { depth: 120, swing: -14, tip: -12 },
    cam: [[0, -120, 120, 6, 0], [90, -80, 240, 4, 4]], light: [[100, 66, 0.18, HEAD, 0.02], [86, 70, 0.18, HEAD, 0.02]], pull: true },
  { name: "8 high angle, window light", from: BAR(11), to: BAR(12), screen: "matchCut", pose: { depth: 140, swing: 16, tip: -30 }, spin: [12, 22], blur: 0.5,
    cam: [[60, -220, 340, -14, -10], [20, -240, 410, -16, -4]], light: [[60, 44, 0.35, 0.9, 0.03], [80, 50, 0.4, 0.95, 0.03]] },
  { name: "9 wordmark", from: BAR(12), to: LENGTH, mark: true, blur: Number(valueOf("--mark-blur") ?? 0.3),
    cam: [[0, 0, 0, 0, 0], [0, 10, 180, 4, 0]] },
];

const photonz = await connect("room-follows-the-screen");
const { must, call } = photonz;

try {
  const made = await must("new_video", { width: W, height: H, seconds: LENGTH });
  const doc = made.video?.id ?? made.document ?? made.id;
  const on = (extra) => ({ document: doc, ...extra });

  // The wall: a charcoal set filling the frame.
  await must("add_shape", on({ shape: "rectangle", frame: { x: 0, y: 0, width: W, height: H }, fill: "#08090B", name: "Wall", seconds: 0, lengthSeconds: LENGTH }));

  // Headlines lie flat on the wall (depth -66) under a high key (66 to 70
  // degrees), so each light's shadow sits under the glyphs as a thin contact
  // edge. A solid standing off the wall, or a key or rim from low at the side,
  // throws an offset copy that both judges read as doubled type (passes 5-7).
  async function headline(name, text, x, y, size, seconds, until) {
    const id = idOf(await must("add_text", on({ text, x, y, fontSize: size, weight: 800, color: "#E4E8EE", shadow: false,
      fontName: "SF Pro Display", name, seconds, lengthSeconds: until - seconds, tracking: -0.035 })));
    await must("set_layer", on({ layer: id, depth: -66 }));
    return id;
  }

  const shotLayer = {};
  for (const shot of SHOTS) {
    if (shot.screen) {
      const id = idOf(await must("add_clip", on({ path: SCREENS[shot.screen], seconds: shot.from, lengthSeconds: shot.to - shot.from })));
      await must("set_device", on({ layer: id, device: "macbook-pro", finish: "light", fit: "fill" }));
      await must("set_layer", on({ layer: id, name: `Laptop, ${shot.name}`, ...shot.pose, depth: shot.pose.depth * LIFT }));
      if (shot.spin) await must("set_keys", on({ layer: id, property: "rotationY", keys: [
        { seconds: shot.from, value: shot.spin[0] }, { seconds: shot.to, value: shot.spin[1], curve: "Ease in out sine" }] }));
      shotLayer[shot.name] = id;
    }
    if (shot.headline === "realLight") shotLayer[shot.name] = await headline("Real light.", "Real light.", 400, 400, 220, shot.from, shot.to);
    if (shot.headline === "everyFrame") shotLayer[`${shot.name} type`] = await headline("In every frame.", "In every frame.", 540, 128, 110, shot.from, shot.to);
  }
  const markShot = SHOTS.at(-1);
  // The end card: the wordmark flat on the wall like the headlines.
  const mark = idOf(await must("add_text", on({ text: "Photonz", x: 560, y: 260, fontSize: 230, weight: 700, color: "#C9CED6", shadow: false,
    fontName: "SF Pro Display", name: "Wordmark", seconds: markShot.from, lengthSeconds: LENGTH - markShot.from, tracking: -0.03 })));
  await must("set_layer", on({ layer: mark, depth: -66 }));
  const line = idOf(await must("add_text", on({ text: "Light anything.", x: 735, y: 540, fontSize: 64, weight: 500, color: "#B4BCC8", shadow: false,
    fontName: "SF Pro Display", name: "Line", seconds: markShot.from + 1.8, lengthSeconds: LENGTH - markShot.from - 1.8, tracking: 0.01 })));
  await must("set_layer", on({ layer: line, depth: -68 }));
  await must("set_keys", on({ layer: line, property: "opacity", keys: [{ seconds: markShot.from + 1.8, value: 0 }, { seconds: markShot.from + 2.4, value: 100 }] }));

  // A key spot that follows the screen's light, now up at 30 to 40 degrees
  // (the screen keeps its blacks under it), a cool rim from the right and
  // behind that outlines the lid, and a glossy black floor under the laptop.
  await must("set_light", on({ kind: "spot", angle: 150, altitude: 30, softness: 0.15, strength: 0.9, haze: 0.03 * HAZE_SCALE, dust: DUST, cone: 22,
    rim: true, ...RIM, rimColor: "#EEF1F8", floor: "glossy", floorColor: "#05060A",
    shaftColor: "#F8F8F8", shadowColor: "#040506" }));
  for (const shot of SHOTS.slice(0, -1)) {
    const [a, b] = shot.light;
    await must("set_light", on({ seconds: shot.from, angle: a[0], altitude: a[1], softness: a[2], strength: a[3], haze: a[4] * HAZE_SCALE, ease: "easeInAndOut" }));
    await must("set_light", on({ seconds: +(shot.to - 0.05).toFixed(2), angle: b[0], altitude: b[1], softness: b[2], strength: b[3], haze: b[4] * HAZE_SCALE, ease: "easeInAndOut" }));
  }
  // The end card: blackout on the cut, the last sweep comes up on the hit.
  const m0 = markShot.from;
  for (const [seconds, angle, altitude, softness, strength] of [
    [m0, 112, 62, 0.06, 0.0], [m0 + 0.4, 112, 62, 0.06, 0.02], [m0 + 1.0, 108, 64, 0.06, HEAD], [m0 + 3.0, 84, 68, 0.08, HEAD], [LENGTH, 80, 70, 0.1, HEAD],
  ]) await must("set_light", on({ seconds, angle, altitude, softness, strength, haze: 0.05 * HAZE_SCALE, ease: "easeInAndOut" }));

  // The camera. A key's curve is the move INTO it, so each shot's first key is
  // a Hold (a cut) and its last eases in through the shot.
  await must("set_camera", on({ reset: true }));
  await must("set_camera", on({ shutter: SHUTTER, perspective: 50 }));
  for (const [i, shot] of SHOTS.entries()) {
    const [a, b] = shot.cam;
    const end = i === SHOTS.length - 1 ? LENGTH : +(shot.to - 0.05).toFixed(2);
    await must("set_camera", on({ seconds: shot.from, x: a[0], y: a[1], depth: a[2], tip: a[3], swing: a[4], ...(i ? { curve: "Hold" } : {}) }));
    await must("set_camera", on({ seconds: end, x: b[0], y: b[1], depth: b[2], tip: b[3], swing: b[4], curve: i === SHOTS.length - 1 ? "Ease out" : "Ease in out sine" }));
    if (shot.whip) await must("set_camera", on({ seconds: shot.from, move: "whipLeft" }));
  }
  // Focus: each laptop; the type then the laptop behind it; the wordmark.
  // Focus keys between shots interpolate too, so each shot holds its focus
  // to its last frame: until pass 11 a laptop's focus slid toward the next
  // shot's headline (-66) all through its shot, and every laptop came out
  // soft (at 8.4 s the focus was at -34, the laptop at 63).
  const hold = (shot, layer) => shot.to < LENGTH
    ? must("set_camera", on({ seconds: +(shot.to - 0.05).toFixed(2), focusOn: layer })) : null;
  for (const shot of SHOTS) {
    if (shot.mark) { await must("set_camera", on({ seconds: shot.from, focusOn: mark })); continue; }
    if (shot.pull) {
      await must("set_camera", on({ seconds: shot.from, focusOn: shotLayer[`${shot.name} type`] }));
      await must("set_camera", on({ seconds: shot.from + 1.4, focusOn: shotLayer[`${shot.name} type`] }));
      await must("set_camera", on({ seconds: shot.from + 2.6, focusOn: shotLayer[shot.name] }));
      await hold(shot, shotLayer[shot.name]);
      continue;
    }
    await must("set_camera", on({ seconds: shot.from, focusOn: shotLayer[shot.name] }));
    await hold(shot, shotLayer[shot.name]);
  }
  // Depth of field per shot: close shots keep more of the screen sharp.
  // Keys between shots interpolate, so each shot holds its blur to its last frame.
  for (const shot of SHOTS) {
    await must("set_camera", on({ seconds: shot.from, blur: (shot.blur ?? 1.2) * BLUR_SCALE }));
    if (shot.to < LENGTH) await must("set_camera", on({ seconds: +(shot.to - 0.05).toFixed(2), blur: (shot.blur ?? 1.2) * BLUR_SCALE }));
  }
  // Pass 12: bloom 1 and halation 0.5 (from 2 and 1): all four judges of
  // passes 10 and 11 asked for less glow smearing the headlines. Pass 13
  // halves them again (0.5 and 0.25): pass 12's judges still asked.
  await must("set_camera", on({ bloom: BLOOM, halation: HALATION }));

  if (valueOf("--music")) {
    await must("add_clip", on({ path: path.resolve(valueOf("--music")), seconds: 0, untilSeconds: LENGTH }));
    console.log("music: reused", valueOf("--music"));
  } else if (!flag("--no-music")) {
    const music = await must("make_music", on({ prompt: "dark premium product film, deep pulsing synth bass and taut orchestral percussion, a crisp tick on every bar, building steadily through the middle, a wide warm chord and big hit on the reveal, then a soft sustained close, cinematic, wide dynamic range",
      bpm: 120, peakSeconds: BAR(12), seconds: LENGTH, takes: 2 }), 590_000);
    writeFileSync(path.join(out, "music.json"), JSON.stringify(music, null, 1));
    const inUse = (music.takes ?? []).find((t) => t.inUse) ?? music;
    console.log("music: take", inUse.take, "jump", inUse.jumpDB, "dB; first beats", (inUse.beats ?? []).slice(0, 4).join(", "));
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
