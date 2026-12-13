#!/usr/bin/env node
// The test film for the camera flight (task
// a-reel-that-flies-one-seamless-path-through-a-3d): one take, no cut, through
// a world laid out once in depth. Not Lamplighter: the user ruled that this
// task makes no more Lamplighter films.
//
// For: someone on a Mac who takes screenshots and has never heard of Photonz.
// The one thing: a screenshot can go all the way to a finished film in one
// place. Messages, in order: you capture it, you measure it, you cut it into a
// film, you share it (and where to get it). Form: a journey, because the
// message IS a journey: four stations of the work stand along a winding road
// into the dark, each further away than the last, and the camera travels the
// road. Distant points at many depths give the flight its parallax.
//
// Made the way an agent makes it, through the MCP bridge on the probe.
//
//   node Scripts/one-take-flight-reel.mjs <out-folder> [--frames 0.8,2.6,...] [--export] [--size 720p]
//        [--scale 0.5] [--name file]
//
// The probe must be running or startable (Scripts/photonz-mcp.sh starts it).

import { mkdirSync, writeFileSync } from "node:fs";
import path from "node:path";
import { connect, idOf } from "./reel-mcp.mjs";

const args = process.argv.slice(2);
const flag = (name) => args.includes(name);
const valueOf = (name) => { const i = args.indexOf(name); return i >= 0 ? args[i + 1] : undefined; };
const valued = ["--frames", "--size", "--scale", "--name"];
const out = path.resolve(args.find((a, i) => !a.startsWith("--") && !valued.includes(args[i - 1])) ?? "/tmp/one-take-flight");
mkdirSync(out, { recursive: true });

// Drawn at a fraction of 1080p for quick drafts; every length scales with it.
const S = Number(valueOf("--scale") ?? 1);
const W = 1920 * S, H = 1080 * S, LENGTH = 18;
const s = (v) => v * S;

const INK = "#0A0F1C", WORD = "#F4F1EA", DIM = "#8C96AA", RED = "#FF453A";

const photonz = await connect("one-take-flight");
const { must, call } = photonz;
const made = await must("new_video", { width: W, height: H, seconds: LENGTH });
const doc = made.video?.id ?? made.document ?? made.id;
const on = (extra) => ({ document: doc, ...extra });
const whole = { seconds: 0, lengthSeconds: LENGTH };

let OX = 0, OY = 0;
async function shape(name, frame, fill, depth, extra = {}) {
  frame = [frame[0] + OX, frame[1] + OY, frame[2], frame[3]];
  const id = idOf(await must("add_shape", on({ shape: extra.shape ?? "rectangle", name, fill,
    frame: { x: s(frame[0]), y: s(frame[1]), width: s(frame[2]), height: s(frame[3]) },
    cornerRadius: extra.radius === undefined ? undefined : s(extra.radius), ...whole })));
  if (depth) await must("set_layer", on({ layer: id, depth: s(depth) }));
  return id;
}
async function words(name, text, x, y, size, depth, extra = {}) {
  x += OX; y += OY;
  const id = idOf(await must("add_text", on({ text, x: s(x), y: s(y), fontSize: s(size), name,
    color: extra.color ?? WORD, weight: extra.weight ?? 700, fontName: extra.font, shadow: false, ...whole })));
  if (depth) await must("set_layer", on({ layer: id, depth: s(depth) }));
  return id;
}

// The dark the road runs into, far behind everything.
await shape("Night", [-9000, -5500, 19920, 12080], INK, -6000);

// Distant points at many depths: they slide past at different speeds, which
// is what makes the move read as travel through space rather than a pan.
let seed = 7;
const rand = () => ((seed = (seed * 16807) % 2147483647) / 2147483647);
for (let i = 0; i < 110; i++) {
  const depth = -300 - rand() * 4600;
  const spread = 1 + -depth / 900;
  const x = 400 + (rand() - 0.5) * 5200 * spread, y = 300 + (rand() - 0.5) * 2800 * spread;
  const r = 4 + rand() * 5;
  await shape(`Point ${i + 1}`, [x - r, y - r, 2 * r, 2 * r], rand() < 0.2 ? "#E2CB98" : "#6479A6", depth, { shape: "ellipse" });
}

OX = 0; OY = 0;
// Station 1, near and to the left: a screenshot being captured.
const D1 = 0;
const shot = await shape("Screenshot", [140, 250, 600, 360], "#E6EAF0", D1, { radius: 18 });
const bar = await shape("Screenshot bar", [140, 250, 600, 44], "#C9CFD9", D1, { radius: 18 });
const sel = await shape("Selection", [230, 340, 420, 210], "#2F7BF6", D1, { radius: 6 });
const cap = await words("Capture", "Capture", 140, 650, 132, D1);

// Station 2, further and down to the right: two pieces and the distance
// between them, ruled in red.
const D2 = -1000;
OX = 1500; OY = 500;
const a = await shape("Piece A", [1120, 470, 220, 220], "#3D4B68", D2, { radius: 22 });
const b = await shape("Piece B", [1560, 470, 220, 220], "#3D4B68", D2, { radius: 22 });
const rule = await shape("Rule", [1340, 578, 220, 5], RED, D2);
const tickA = await shape("Tick A", [1338, 560, 5, 40], RED, D2);
const tickB = await shape("Tick B", [1555, 560, 5, 40], RED, D2);
const gap = await words("Gap", "220", 1408, 512, 40, D2, { color: RED, weight: 600 });
const mea = await words("Measure", "Measure", 1120, 730, 132, D2);

// Station 3, further still and up to the left: clips on a track, a playhead.
const D3 = -2100;
OX = -1900; OY = -700;
const clips = [];
let cx = 120;
for (const [w, c] of [[300, "#3B82F6"], [180, "#F59E0B"], [380, "#22C55E"], [240, "#E5484D"]]) {
  clips.push(await shape(`Clip ${clips.length + 1}`, [cx, 120, w - 8, 96], c, D3, { radius: 10 }));
  cx += w;
}
const head = await shape("Playhead", [560, 96, 5, 144], WORD, D3);
const cut = await words("Cut", "Cut", 120, 260, 132, D3);

// Station 4, deepest, in the middle: the name and where to get it.
const D4 = -3300;
OX = 900; OY = 300;
const name = await words("Wordmark", "Photonz", 700, 400, 170, D4);
const link = await words("Link", "github.com/dzearing/photonz", 712, 610, 46, D4, { color: DIM, weight: 500 });

// The flight: one take through the four stations, each seen a little from
// the side the road comes from, held long enough to read, the last held to
// the end. The lens is a quiet 35 mm.
await must("set_camera", on({ seconds: 0, focalLength: 35 }));
const flight = await must("fly_camera", on({ arc: 0.05, creep: 0.02, bank: 7, stops: [
  { seconds: 0, hold: 2.0, layers: [shot, cap], fill: 0.62, swing: -20, tip: 6 },
  { seconds: 4.8, hold: 2.0, layers: [a, b, mea], fill: 0.62, swing: 22, tip: -8 },
  { seconds: 9.6, hold: 2.0, layers: [...clips, cut], fill: 0.6, swing: -22, tip: 10 },
  { seconds: 14.4, hold: 3.6, layers: [name, link], fill: 0.55, swing: 0, tip: 0 },
] }));
// Each station comes up out of the dark as the camera sets off toward it and
// goes back down once the camera has left it, so only the place the camera is
// heading for is lit up: the road reveals itself as it is travelled. Every
// change is a tween (floor 11).
const stations = [[shot, bar, sel, cap], [a, b, rule, tickA, tickB, gap, mea], [...clips, head, cut], [name]];
const arrive = [0, 4.8, 9.6, 14.4], leave = [2.0, 6.8, 11.6, 18];
for (const [k, layers] of stations.entries()) {
  const keys = [];
  if (k > 0) keys.push({ seconds: leave[k - 1], value: 0 }, { seconds: leave[k - 1] + 1.4, value: 100, curve: "Ease in out" });
  else keys.push({ seconds: 0, value: 100 });
  if (k < 3) keys.push({ seconds: leave[k] + 1.2, value: 100 }, { seconds: arrive[k + 1] - 0.2, value: 0, curve: "Ease in out" });
  for (const layer of layers) await must("set_keys", on({ layer, property: "opacity", keys }));
}
// The address comes up only as the camera settles on the name, so it is
// never read half there in flight; it holds to the end (floor 8).
await must("set_keys", on({ layer: link, property: "opacity", keys: [
  { seconds: arrive[3] - 0.4, value: 0 }, { seconds: arrive[3] + 0.5, value: 100, curve: "Ease out" }] }));
const read = await must("read_document", on({}));
const flown = read.camera?.flight ?? read.document?.camera?.flight ?? flight;
console.log(JSON.stringify({ roughness: flown?.roughness, travel: flown?.travel, depth: flown?.depth, turn: flown?.turn, lifted: flown?.lifted }));

writeFileSync(path.join(out, "set.json"), JSON.stringify({ doc, flight: flown }, null, 1));
for (const seconds of (valueOf("--frames") ?? "").split(",").filter(Boolean).map(Number)) {
  const { image } = await call("video_frame", on({ seconds, maxSize: 1280 }), 900_000);
  if (image) writeFileSync(path.join(out, `frame-${seconds}s.png`), Buffer.from(image.data, "base64"));
  console.log(`frame ${seconds}s`);
}
if (flag("--export")) {
  const file = path.join(out, `${valueOf("--name") ?? "one-take-flight"}.mp4`);
  const started = Date.now();
  await must("export", on({ format: "mp4", path: file, quality: "high", size: valueOf("--size") ?? "720p" }), 3_000_000);
  console.log(`exported ${file} in ${((Date.now() - started) / 1000).toFixed(0)} s`);
}
photonz.close();
