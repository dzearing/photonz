#!/usr/bin/env node
// Does a device's screen stay sharp when the camera pushes in on it? A Retina
// sized card of fine black and white stripes (16 px a pair) plays on the
// near-black MacBook Pro (set_device); the camera frames it wide (depth 0) and
// close (depth 760, about 2x), unlit and under a real spot at a graze. Prints
// the stripes' contrast in the middle of the screen for each, 0 (mush) to 1
// (black and white), and writes the frames to <out>/close-<name>.png. Found by
// the commercial-VFX reels (`sizzle-reels-that-compete-with-commercial-vfx-or`,
// reel 2 pass 4): both blind judges' first note was the app on the laptop
// reading soft and smeary in every close shot.
//
// At depth 760 a stripe pair is about 7.5 px on the frame, which a sharp
// screen resolves easily; at depth 0 it is about 3.5 px.
//
//   node Scripts/device-screen-close-up.mjs [out-folder] [--picture <png>]
//
// --picture plays that picture (a capture of the app) instead of the stripes,
// for a before and after a person can look at; the contrasts it prints then
// mean nothing.
//
// The probe must be running (Scripts/probe-app.sh).
import { execFileSync } from "node:child_process";
import { mkdirSync, writeFileSync } from "node:fs";
import path from "node:path";
import { connect, idOf } from "./reel-mcp.mjs";

const args = process.argv.slice(2);
const pictureAt = args.indexOf("--picture");
const picture = pictureAt >= 0 ? path.resolve(args[pictureAt + 1]) : null;
const out = path.resolve(args.find((a, i) => !a.startsWith("--") && i !== pictureAt + 1) ?? "/tmp/device-screen-close-up");
mkdirSync(out, { recursive: true });

// The card: 3456 x 2234 (a 16 inch Retina screen), vertical stripes 8 px black, 8 px white.
const card = picture ?? path.join(out, "stripes.png");
if (!picture) execFileSync("ffmpeg", ["-loglevel", "error", "-y", "-f", "lavfi", "-i", "color=c=black:s=3456x2234",
  "-vf", "geq=lum='if(lt(mod(X,16),8),16,235)':cb=128:cr=128", "-frames:v", "1", card]);

// Contrast of the middle of the frame's screen: (p95 - p5) / (p95 + p5) of grey.
function contrast(file, box) {
  const [x, y, w, h] = box;
  const raw = execFileSync("ffmpeg", ["-loglevel", "error", "-i", file, "-vf", `crop=${w}:${h}:${x}:${y},format=gray`, "-f", "rawvideo", "-"]);
  const values = Array.from(raw).sort((a, b) => a - b);
  const lo = values[Math.floor(values.length * 0.05)], hi = values[Math.floor(values.length * 0.95)];
  return { lo, hi, contrast: +((hi - lo) / Math.max(1, hi + lo)).toFixed(3) };
}

const p = await connect("device-screen-close-up");
const results = {};
try {
  for (const [name, depth, lit, box] of [
    ["wide-unlit", 0, false, [900, 300, 120, 120]],
    ["close-unlit", 760, false, [900, 380, 120, 120]],
    ["close-lit", 760, true, [900, 380, 120, 120]],
  ]) {
    const made = await p.must("new_video", { width: 1920, height: 1080, seconds: 2 });
    const doc = made.video?.id ?? made.document ?? made.id;
    const on = (x) => ({ document: doc, ...x });
    const clip = idOf(await p.must("add_clip", on({ path: card, seconds: 0, lengthSeconds: 2 })));
    await p.must("set_device", on({ layer: clip, device: "macbook-pro", finish: "dark", fit: "fill" }));
    await p.must("set_layer", on({ layer: clip, depth: 140 }));
    if (lit) await p.must("set_light", on({ kind: "spot", angle: 178, altitude: 12, softness: 0.15, strength: 0.9, haze: 0, dust: 0 }));
    await p.must("set_camera", on({ reset: true }));
    await p.must("set_camera", on({ seconds: 0, x: 0, y: 80, depth, tip: 0, swing: 0 }));
    const { image } = await p.call("video_frame", on({ seconds: 1, maxSize: 1920 }), 300_000);
    const file = path.join(out, `close-${name}.png`);
    writeFileSync(file, Buffer.from(image.data, "base64"));
    results[name] = contrast(file, box);
    console.log(name.padEnd(12), JSON.stringify(results[name]));
  }
} finally {
  p.close();
}
writeFileSync(path.join(out, "close-up.json"), JSON.stringify(results, null, 1) + "\n");
