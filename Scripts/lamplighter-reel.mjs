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
// glass (seconds and lengthSeconds keep them for the whole reel), each
// terminal is a text layer laid over its pane and put ON the pane's front
// face with set_model (surface Front), so it is part of the glass: it moves,
// lifts and blurs with the pane under one set of keys and never slides off it
// under a close lens (task `words-and-pictures-put-on-a-3d-pane-stay-on-it-t`).
// `--cards` builds it the old way, for a before: the words as their own
// layers standing 16 in front of the glass with their own keys. The lantern
// is set_light kind bulb keyed round the set, the floor is glossy black.
// All the panes stand at one depth so their feet share the floor.
//
// Pass 2 (2026-12-10) answers pass 1's judges: twelve shots whose framings
// differ (a macro on a glass foot, terminals filling the frame, the floor
// level with its reflection, a high angle), cut on and between the bar lines;
// a real lens (focalLength, aperture, focusOn, pullFrom) instead of the older
// blur; the headline framed with a margin; less haze; an end card that keeps
// moving while the focus pulls from the window to the wordmark.
//
// Pass 3 (2026-12-10) answers pass 2's judges: the product's hero moment (the
// first terminal types `agent split right` and the second pane slides out of
// it, the way Ghoztty opens a pane on command), one pane dolly fewer in the
// middle, a cool shot where the lantern drops and the moonlit rim leads, a
// 4 s end card on an 85 mm lens so the pull from the window to the wordmark
// reads, less glow (bloom 3, the lantern lower under the headline).
//
// Pass 6 (2026-12-12, --hero <png>) answers pass 5's judges ("one bright,
// readable hero shot of the real app"): a capture of a real Ghoztty window on
// one glass pane takes over from the six after the second line. Judged 4 and
// 3 overall, a point under pass 5: as captured (small grey type, commit logs,
// source code) it read as a flat screen recording. A hero has to be staged.
//
// Pass 7 (2026-12-12) stages it: --hero takes the still that
// Scripts/ghoztty-hero-still.mjs builds in Photonz (Ghoztty's split window,
// its pane headers, big SF Mono in the set's amber, each agent doing one
// short job), and the 85 mm close-up is square on agent 1's pane with its
// right edge inside that pane, so no neighbour's words are cut at the frame.
//
//   node Scripts/lamplighter-reel.mjs <out-folder> [--frames 2,6,12] [--sheet] [--export] [--size 720p] [--no-music] [--music <file>]
//   ... --doc <id>   re-keys only the camera of a set this script built before
//                    (its layer ids from <out-folder>/set.json), so framings are
//                    tried in seconds without building the set again.
//   ... --shots 3,5  with --doc: only these shots' first frames (1-based).
//   ... --save <file.photonz>  saves the document there when it is made.
//   ... --cards      the terminals as separate layers in front of the glass (the old way).
//   ... --hero <png>  the real window as the hero shot (shots 12 and 13); --hero-light,
//                    --hero-lamp angle,altitude, --hero-depth, --hero-turn tune it.
//   ... --keep       with --doc: neither camera nor lantern is keyed again (re-keying
//                    the camera of a built set puts its cuts' Holds on the lantern).
//
// The probe must be running (Scripts/probe-app.sh).

import { mkdirSync, writeFileSync, readFileSync } from "node:fs";
import path from "node:path";
import { connect, idOf } from "./reel-mcp.mjs";

const args = process.argv.slice(2);
const flag = (name) => args.includes(name);
const valued = ["--lock-alt", "--rim-softness", "--save", "--rack-from", "--end-light", "--dust", "--floor", "--frames", "--size", "--music", "--frame-size", "--haze", "--bloom", "--doc", "--shots", "--hero", "--hero-light", "--hero-depth", "--hero-lamp", "--rim-alt", "--hero-turn"];
const valueOf = (name) => { const i = args.indexOf(name); return i >= 0 ? args[i + 1] : undefined; };
const out = path.resolve(args.find((a, i) => !a.startsWith("--") && !valued.includes(args[i - 1])) ?? "/tmp/lamplighter");
mkdirSync(out, { recursive: true });

const W = 1920, H = 1080, LENGTH = 30;
const CARDS = flag("--cards");
const HAZE = Number(valueOf("--haze") ?? 0.035);
const DUST = Number(valueOf("--dust") ?? 0.1);
const FLOOR_FINISH = valueOf("--floor") ?? "glossy";
const BLOOM = Number(valueOf("--bloom") ?? 3); // percent
// The moonlit rim's size: at 1 (pass 3) its reflection lay on a pane as a big
// speckled disc whenever a pane faced it; at 0.4 it is a glint.
const RIM_SOFTNESS = Number(valueOf("--rim-softness") ?? 0.4);
// The moonlit rim's height. At 72 (passes 3 to 5) it stood near the lens's
// own axis, so every pane facing the camera mirrored it as a hot dot on its
// words (the glint on the window at 25 s); at 35 it rakes the panes' edges
// and its mirror falls off their faces.
const RIM_ALT = Number(valueOf("--rim-alt") ?? 35);
const [END_ANGLE, END_ALT] = (valueOf("--end-light") ?? "270,60").split(",").map(Number);
// Bar lines of a 120 bpm take (make_music counts bars back from the peak).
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
// No vendor names on screen: the agents are "agent".
const TERMINALS = [
  "$ agent split right\n  pane 2 ready\n  ~ %",
  "$ npm run dev\n  ready on :3000\n  watching 214 files",
  "$ agent review\n  3 notes, 0 blockers\n  ok to merge",
  "$ git log --oneline\n  a3f9 split right\n  71c2 new pane",
  "$ tail -f build.log\n  linking\n  done in 4.1 s",
  "$ ssh studio\n  last login 09:41\n  ~ %",
];
// When the lantern reaches each pane and it wakes: inside the shot that shows it.
const WAKE = [3.0, 4.75, 7.2, 8.7, 10.3, 14.2];
// The split: the first terminal types its command, then the second pane slides out of it.
const TYPE_AT = 3.05, SPLIT = [3.95, 4.6];
// The cool shot: the lantern drops so the moonlit rim leads.
const COOL = [BAR(5), BAR(6)];
// The end card: 4 s.
const END = 26;
// The gather: the top row's three lift (start, length) in the lift shot, then
// all six slide on one curve in the gather shot, landing just before the peak.
const LIFT = [BAR(8) + 0.3, 1.2];
const GATHER = [BAR(9) + 0.05, LOCK - 0.1];
// Where the second feature line sits on the wall (x, y of its top left).
const HEAD2 = [500, 250];
// How high the lantern rises over the window as it locks: at 64 (pass 4) its
// flare sat on the second line's words; at 78 the bulb hangs mid-frame.
const LOCK_ALT = Number(valueOf("--lock-alt") ?? 52);
// The hero: the real Ghoztty window (a capture of three agents at work,
// --hero <png>) on the front face of one glass pane the size of the gathered
// window. It takes over from the six panes on a cut after the second line,
// so the last shots before the logo are the product, readable, full frame.
// Pass 6 answers pass 5's judges ("add one bright, readable hero shot of the
// real app window").
const HERO_AT = BAR(11) + 0.5;
const HERO_DEPTH = (valueOf("--hero-depth") ?? "-200,-110,1500,1580").split(",").map(Number);
const HERO = valueOf("--hero");
// The lantern on the real window: pass 5 dropped it to 0.15 here so the
// moonlit rim led, which a screenshot on a face cannot be read by.
// The real window turns slowly through its two shots (rotationY, degrees),
// so the key's gleam travels along its glass edge and its face never squares
// up to the lamp's mirror.
const HERO_TURN = (valueOf("--hero-turn") ?? "-20,-10,-6").split(",").map(Number);
const HERO_LAMP = (valueOf("--hero-lamp") ?? "0,14").split(",").map(Number);
const HERO_LIGHT = Number(valueOf("--hero-light") ?? (HERO ? 0.5 : 0.15));
// The music's level line (seconds, dB): a dip through the middle and on the
// hit, so the loudest moment is the reveal and no rise is over 6 LU.
const MUSIC_LEVEL = [[0, 0], [9.8, 0], [10.8, -2.5], [12.8, -2.5], [14.5, 0], [20.1, 0], [20.3, -2], [20.6, -2], [23, 0]];
// Where the lantern sits (its angle round the set) as it reaches each pane.
const LANTERN_AT = [166, 139, 113, 86, 60, 33];

// Canvas point -> camera x, y that centre it (the camera slides from the middle).
const at = (px, py) => [px - W / 2, py - H / 2];
const paneMid = (i) => { const a = hall(i); return at(a.x + PW / 2, a.y + PH / 2); };

// The shots: from, to, camera first and last key [x, y, depth, tip, swing],
// the lens (focal length, aperture) and what holds focus. Every shot's first
// key is a Hold (a cut). Cuts fall on bar lines and on the half bar between,
// so the grid is not a metronome.
const SHOTS = [
  { name: "1 glass foot macro", from: 0, to: BAR(2) - 1, focus: ["pane", 0], lens: [85, 2.0],
    cam: [[...at(70, 850), 2650, 4, -34], [...at(150, 850), 2720, 4, -28]] },
  { name: "2 the split: a command opens a pane", from: BAR(2) - 1, to: BAR(3) - 1, focus: ["term", 0], lens: [85, 2.8],
    cam: [[...at(180, 700), 2600, 0, 8], [...at(330, 720), 2150, 0, 2]] },
  { name: "3 floor level, the row", from: BAR(3) - 1, to: BAR(4) + 0.5, focus: ["term", 1], lens: [35, 2.0],
    cam: [[...at(420, 790), 480, 3, -40], [...at(640, 790), 560, 3, -30]] },
  { name: "5 fourth terminal close", from: BAR(4) + 0.5, to: BAR(5), focus: ["term", 3], lens: [85, 2.8],
    cam: [[...at(1110, 690), 2900, 0, -6], [...at(1110, 690), 2990, 0, -3]] },
  { name: "6 the row in moonlight, high", from: COOL[0], to: COOL[1], focus: ["pane", 4], lens: [35, 2.8],
    cam: [[...at(1250, 700), 180, 30, 12], [...at(1150, 700), 230, 26, 8]] },
  { name: "7 the headline", from: BAR(6), to: BAR(7), focus: ["head"], lens: [50, 4],
    cam: [[...at(700, 400), 380, 2, -8], [...at(700, 400), 460, 2, -4]] },
  { name: "8 last pane wakes", from: BAR(7), to: BAR(8), focus: ["term", 5], lens: [85, 2.4],
    cam: [[...at(1745, 700), 2950, 2, -22], [...at(1745, 700), 3020, 2, -15]] },
  { name: "9 the panes lift", from: BAR(8), to: BAR(9), focus: ["pane", 2], lens: [24, 2.8],
    cam: [[...at(960, 760), 300, 2, 22], [...at(960, 740), 260, 4, 14]] },
  { name: "10 the panes gather", from: BAR(9), to: LOCK, focus: ["grid"], lens: [35, 4],
    cam: [[...at(960, 600), 120, 12, -8], [...at(960, 620), 220, 6, 0]] },
  { name: "11 one window", from: LOCK, to: BAR(11) + 0.5, focus: ["grid"], lens: [50, 4],
    cam: [[...at(960, 515), 560, 4, 18], [...at(960, 525), 640, 3, -8]] },
  { name: "12 the real window", from: HERO_AT, to: BAR(12) + 0.5, focus: ["hero"], lens: [50, 4],
    cam: [[...at(960, 590), HERO_DEPTH[0], 0, 6], [...at(960, 590), HERO_DEPTH[1], 0, 2]] },
  { name: "13 agent 1 at work", from: BAR(12) + 0.5, to: END, focus: ["hero"], lens: [85, 4],
    cam: [[...at(385, 470), HERO_DEPTH[2], 0, 0], [...at(398, 458), HERO_DEPTH[3], 0, 0]] },
  { name: "14 wordmark", from: END, to: LENGTH, focus: ["mark"], lens: [85, 1.4],
    cam: [[...at(960, 380), 1600, 2, 0], [...at(960, 300), 1950, 0, 0]] },
];

const photonz = await connect("lamplighter");
const { must, call } = photonz;

async function buildSet() {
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
  const headline = await wallWords("A pane per agent.", "A pane per agent.", 200, 230, 120, 800, "#EDE6DA", BAR(6) + 0.2, BAR(7) + 0.3);
  await must("set_layer", on({ layer: headline, reveal: { style: "maskReveal", unit: "word", seconds: BAR(6) + 0.2, staggerSeconds: 0.12, curve: "Ease out expo" } }));
  // The second feature line, on the wall above the window as it locks.
  // 84 pt at weight 700 and open tracking: pass 4's 96 pt 800 at -0.03 sat
  // against the frame's top edge with its letters touching (both judges).
  const headline2 = await wallWords("Every agent, one window.", "Every agent, one window.", HEAD2[0], HEAD2[1], 84, 700, "#EDE6DA", LOCK + 0.3, HERO ? HERO_AT : BAR(11) + 0.8, 0);
  await must("set_layer", on({ layer: headline2, reveal: { style: "maskReveal", unit: "word", seconds: LOCK + 0.3, staggerSeconds: 0.1, curve: "Ease out expo" } }));
  const MARK_AT = END;
  const mark = await wallWords("Ghoztty", "Ghoztty", 650, 60, 180, 700, "#D8D1C5", MARK_AT, LENGTH);
  const line = await wallWords("Panes on command.", "Panes on command.", 735, 298, 56, 500, "#B9B2A6", MARK_AT + 1.2, LENGTH, 0.01);
  await must("set_keys", on({ layer: line, property: "opacity", keys: [{ seconds: MARK_AT + 1.2, value: 0 }, { seconds: MARK_AT + 1.8, value: 100 }] }));

  const panes = [], terms = [];
  for (let i = 0; i < 6; i++) {
    const a = hall(i), b = grid(i);
    const pane = idOf(await must("add_solid", on({ kind: "box", frame: { x: a.x, y: a.y, width: PW, height: PH }, height: PH / PW, depth: 0.05,
      material: "clear-glass", color: "#D6E6EE", roundness: 0.3, name: `Pane ${i + 1}`, seconds: 0, lengthSeconds: HERO ? HERO_AT : LENGTH })));
    await must("set_layer", on({ layer: pane, depth: DEPTH }));
    // Brighter and heavier than pass 5's #C9FFD9 at 500: judge 10 found
    // the terminal text dim on the glass.
    const term = idOf(await must("add_text", on({ text: TERMINALS[i], x: a.x + 20, y: a.y + 22, fontSize: 18, fontName: "SF Mono", weight: 600,
      color: "#E6FFEE", shadow: false, seconds: 0, lengthSeconds: HERO ? HERO_AT : LENGTH, name: `Terminal ${i + 1}` })));
    // On the pane's face: part of the glass from here on, carried by the pane's keys.
    if (CARDS) await must("set_layer", on({ layer: term, depth: DEPTH + TEXT_LIFT }));
    else await must("set_model", on({ layer: pane, surface: "Front", show: term }));
    if (i === 0) await must("set_layer", on({ layer: term, reveal: { style: "typewriter", unit: "letter", seconds: TYPE_AT, staggerSeconds: 0.035 } }));
    // It wakes as the lantern reaches it: a flicker, then on.
    const w = WAKE[i];
    await must("set_keys", on({ layer: term, property: "opacity", keys: [
      { seconds: 0, value: 0, curve: "Hold" }, { seconds: w, value: 0 }, { seconds: w + 0.08, value: 80, curve: "Hold" },
      { seconds: w + 0.16, value: 15 }, { seconds: w + 0.3, value: 100 }] }));
    // Then the six come together into one window, locking on the peak, in
    // two moves so no pane ever passes through another (pass 3's gather
    // crossed them, and the user called it jank): the three bound for the
    // top row rise straight up in their own columns, then all six slide
    // sideways on one shared curve, so each row closes like a zip.
    const rises = b.y < a.y;
    const lift = LIFT[0] + [0, 0, 0, 0.18, 0, 0.36][i];
    // The second pane comes out of the first on its command.
    const from = i === 1 ? hall(0) : a;
    for (const [layer, dx, dy] of CARDS ? [[pane, 0, 0], [term, 20, 22]] : [[pane, 0, 0]]) {
      await must("set_keys", on({ layer, property: "position", keys: [
        { seconds: 0, value: { x: from.x + dx, y: from.y + dy } },
        ...(i === 1 ? [{ seconds: SPLIT[0], value: { x: from.x + dx, y: from.y + dy } }, { seconds: SPLIT[1], value: { x: a.x + dx, y: a.y + dy }, curve: "Ease out expo" }] : []),
        ...(rises ? [{ seconds: lift, value: { x: a.x + dx, y: a.y + dy } },
          { seconds: lift + LIFT[1], value: { x: a.x + dx, y: b.y + dy }, curve: "Ease in out sine" }] : []),
        { seconds: GATHER[0], value: { x: a.x + dx, y: b.y + dy } },
        { seconds: GATHER[1], value: { x: b.x + dx, y: b.y + dy }, curve: "Ease in out sine" }] }));
    }
    panes.push(pane); terms.push(term);
  }

  // The lantern: a warm bulb drifting left to right at knee height, reaching
  // each pane as it wakes, rising over the window as it forms, then below
  // the wordmark. A cool dim rim from high behind so the hall reads before
  // the lantern reaches it.
  await must("set_light", on({ kind: "bulb", angle: 178, altitude: 16, softness: 0.12, strength: 0.9, haze: HAZE, dust: DUST,
    shaftColor: "#FFC98A", rim: true, rimAngle: 70, rimAltitude: RIM_ALT, rimStrength: 0.18, rimColor: "#B9CBFF", rimSoftness: RIM_SOFTNESS,
    floor: FLOOR_FINISH, floorColor: "#07080A", shadowColor: "#030304" }));

  let hero = null;
  if (HERO) {
    const g = { x: GX, y: FLOOR - 2 * PH, width: 3 * PW + 2 * 8, height: 2 * PH };
    hero = idOf(await must("add_solid", on({ kind: "box", frame: g, height: g.height / g.width, depth: 0.05,
      material: "clear-glass", color: "#D6E6EE", roundness: 0.3, name: "Ghoztty window", seconds: HERO_AT, lengthSeconds: END - HERO_AT })));
    await must("set_layer", on({ layer: hero, depth: DEPTH }));
    // Gone at the end card: its face is opaque, so it would stand in front of
    // the wordmark where the six glass panes let it show through.
    const shot = idOf(await must("add_clip", on({ path: path.resolve(HERO), seconds: HERO_AT, lengthSeconds: END - HERO_AT })));
    await must("set_model", on({ layer: hero, surface: "Front", show: shot }));
    await must("set_keys", on({ layer: hero, property: "rotationY", keys: [
      { seconds: HERO_AT, value: HERO_TURN[0] }, { seconds: BAR(12) + 0.5, value: HERO_TURN[1], curve: "Ease in out sine" },
      { seconds: END, value: HERO_TURN[2], curve: "Ease in out sine" }] }));
  }

  const set = { doc, panes, terms, headline, headline2, mark, line, hero };
  writeFileSync(path.join(out, "set.json"), JSON.stringify(set, null, 1));
  return set;
}

// The lantern's keys. They are laid AFTER the camera's: a set_camera curve
// (each shot's Hold cut) is also written onto the scene light's key nearest
// it, so a lantern keyed first sat still for seconds and jumped in one frame
// (at 4.75, 7.2, 14.2 and 16.35 s in pass 3; task
// a-keyed-scene-light-glides-between-its-keys-inst). Keying it last puts every
// stretch back to the ease asked for.
async function keyLantern(set) {
  const on = (extra) => ({ document: set.doc, ...extra });
  // Dimmed under the headline shot so its glow does not sit behind the words.
  const lantern = [[0, 178, 16, 0.9], ...WAKE.map((w, i) => [w, LANTERN_AT[i], 18 + i, w >= COOL[0] && w < COOL[1] ? 0.12 : 0.9]),
    [COOL[0] - 0.05, 72, 20, 0.9],
    [COOL[0], 70, 20, 0.12], [COOL[1] - 0.05, 60, 21, 0.12],
    [BAR(6), 52, 22, 0.35], [BAR(7) - 0.05, 36, 23, 0.35],
    [BAR(8) + 0.4, 20, 24, 0.9], [LOCK, 92, LOCK_ALT, 0.8], [(HERO ? HERO_AT : SHOTS[10].to) - 0.05, 100, LOCK_ALT + 4, 0.65],
    // On the real window: low from the side, so neither its bulb nor its
    // mirror in the window's face sits on the code. Keyed from the hero cut
    // (pass 5 keyed this from the start of shot 13, after the seam).
    [HERO ? HERO_AT : SHOTS[11].from, ...(HERO ? HERO_LAMP : [END_ANGLE, END_ALT]), HERO_LIGHT], [END - 0.05, ...(HERO ? HERO_LAMP : [END_ANGLE, END_ALT]), HERO_LIGHT],
    [END, END_ANGLE, END_ALT, 0.7], [LENGTH, END_ANGLE + 10, END_ALT, 0.7]];
  lantern.sort((a, b) => a[0] - b[0]);
  for (const [seconds, angle, altitude, strength] of lantern)
    await must("set_light", on({ seconds, angle, altitude, strength, ease: "easeInAndOut" }));
}

async function keyCamera(set) {
  const on = (extra) => ({ document: set.doc, ...extra });
  const focusLayer = ([kind, i]) => kind === "mark" ? set.mark : kind === "head" ? set.headline : kind === "head2" ? set.headline2
    : kind === "hero" ? (set.hero ?? set.panes[1]) : kind === "grid" ? set.panes[1] : kind === "pane" ? set.panes[i] : set.terms[i];
  await must("set_camera", on({ reset: true }));
  await must("set_camera", on({ shutter: 180, bloom: BLOOM, halation: 4, blades: 7, catsEye: 0.3 }));
  for (const [i, shot] of SHOTS.entries()) {
    const [a, b] = shot.cam;
    const last = i === SHOTS.length - 1;
    const end = last ? LENGTH : +(shot.to - 0.05).toFixed(2);
    const [focal, aperture] = shot.lens;
    await must("set_camera", on({ seconds: shot.from, x: a[0], y: a[1], depth: a[2], tip: a[3], swing: a[4], focalLength: focal, aperture,
      ...(i ? { curve: "Hold" } : {}) }));
    await must("set_camera", on({ seconds: end, x: b[0], y: b[1], depth: b[2], tip: b[3], swing: b[4], focalLength: focal, aperture,
      curve: last ? "Ease out" : "Ease in out sine" }));
    if (shot.focus[0] === "mark") {
      // The end card racks in: it opens with the lens focused short of
      // everything, so the whole frame is soft, and the wordmark comes sharp.
      await must("set_camera", on({ seconds: shot.from, focusDistance: Number(valueOf("--rack-from") ?? 1.5) }));
      await must("set_camera", on({ seconds: shot.from + 0.3, focusDistance: Number(valueOf("--rack-from") ?? 1.5) }));
      await must("set_camera", on({ seconds: shot.from + 1.5, focusOn: set.mark }));
    } else {
      await must("set_camera", on({ seconds: shot.from, focusOn: focusLayer(shot.focus) }));
      await must("set_camera", on({ seconds: end, focusOn: focusLayer(shot.focus) }));
    }
    if (shot.name.startsWith("5 ")) await must("set_camera", on({ seconds: shot.from, move: "whipRight" }));
  }
}

try {
  let set;
  if (valueOf("--doc")) {
    set = { ...JSON.parse(readFileSync(path.join(out, "set.json"), "utf8")), doc: valueOf("--doc") };
  } else {
    set = await buildSet();
  }
  // Re-keying the camera of a set that already has its lantern keyed puts
  // the cuts' Holds back on the lantern (see keyLantern), so --keep leaves
  // both as they are: for exports and frames of a set built in one go.
  if (!flag("--keep")) {
    await keyCamera(set);
    await keyLantern(set);
  }
  const on = (extra) => ({ document: set.doc, ...extra });

  if (!valueOf("--doc")) {
    if (valueOf("--music")) {
      const clip = idOf(await must("add_clip", on({ path: path.resolve(valueOf("--music")), seconds: 0, untilSeconds: LENGTH })));
      // Mastered so the big moment is the reveal and nothing jumps more than
      // 6 LU in half a second: take 3 rose 6.3 LU on the hit, and its middle
      // (10 to 13 s) was within half a dB of the hit's level.
      await must("set_sound", on({ layer: clip, level: MUSIC_LEVEL.map(([seconds, dB]) => ({ seconds, dB })) }));
      console.log("music: reused", valueOf("--music"), "with its level line");
    } else if (!flag("--no-music")) {
      const music = await must("make_music", on({ prompt: "nocturnal and patient, a low warm drone, a soft glassy click as each light comes on, a slow pulse entering in the middle, building into a wide shimmering chord and a deep hit on the reveal, then a quiet resolved close, cinematic, wide dynamic range",
        bpm: 120, peakSeconds: LOCK, seconds: LENGTH, takes: 2 }), 590_000);
      writeFileSync(path.join(out, "music.json"), JSON.stringify(music, null, 1));
      const inUse = (music.takes ?? []).find((t) => t.inUse) ?? music;
      console.log("music: take", inUse.take, "jump", inUse.jumpDB, "dB");
    }
  }

  console.log("document:", set.doc);
  if (valueOf("--save")) {
    await must("run_command", on({ command: "save_as", arguments: { path: path.resolve(valueOf("--save")) } }), 300_000);
    console.log("saved:", path.resolve(valueOf("--save")));
  }
  let frames = (valueOf("--frames") ?? "").split(",").filter(Boolean).map(Number);
  if (valueOf("--shots")) frames = valueOf("--shots").split(",").map((n) => +(SHOTS[Number(n) - 1].from + 0.4).toFixed(2));
  for (const seconds of frames) {
    const t0 = Date.now();
    const { image } = await call("video_frame", on({ seconds, maxSize: Number(valueOf("--frame-size") ?? 960) }), 300_000);
    const file = path.join(out, `f-${seconds}.png`);
    writeFileSync(file, Buffer.from(image.data, "base64"));
    console.log("frame:", file, `${((Date.now() - t0) / 1000).toFixed(1)} s`);
  }
  if (flag("--sheet")) {
    const { image } = await call("contact_sheet", on({ count: 16, columns: 4, cellWidth: 400 }), 590_000);
    writeFileSync(path.join(out, "sheet.png"), Buffer.from(image.data, "base64"));
    console.log("sheet:", path.join(out, "sheet.png"));
  }
  if (flag("--export")) {
    const file = path.join(out, "lamplighter.mp4");
    const t0 = Date.now();
    await must("export", on({ format: "mp4", path: file, quality: "high", ...(valueOf("--size") ? { size: valueOf("--size") } : {}) }), 9_000_000);
    console.log(`wrote ${file} in ${((Date.now() - t0) / 1000).toFixed(0)} s`);
  }
} catch (error) {
  console.error(String(error.message ?? error));
  process.exitCode = 1;
}
photonz.close();
