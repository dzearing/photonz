#!/usr/bin/env node
// Does a device's screen keep its blacks under a real light? A dark Photonz
// window shown in the near-black MacBook Pro (set_device), framed by the
// painted light and by a real spot three ways; prints the screen's darkest
// twentieth, middle and brightest twentieth (0 to 255) for each, and writes
// the frames to <out>/scr-<name>.png. Found by the commercial-VFX reels
// (`sizzle-reels-that-compete-with-commercial-vfx-or`, reel 2): unlit the
// screen's darkest twentieth reads 22, under a spot 115, a spot behind 210.
//
//   node Scripts/device-screen-under-real-light.mjs [out-folder]
//   node Scripts/device-screen-under-real-light.mjs [out-folder] --sweep
//
// --sweep keys the spot from above and behind the camera, left to right over
// four seconds (angle 120 to 0, altitude 68), and writes 17 frames,
// <out>/sweep-NN.png, printing for each the screen's darkest and brightest
// twentieths and where the gleam on its glass is (the most a frame has over
// the median of the sweep): the gleam travels while the picture keeps its
// blacks.
//
// The probe must be running (Scripts/probe-app.sh).
import { execFileSync } from "node:child_process";
import { mkdirSync, writeFileSync } from "node:fs";
import path from "node:path";
import { fileURLToPath } from "node:url";
import { connect, idOf } from "./reel-mcp.mjs";

const repo = path.resolve(path.dirname(fileURLToPath(import.meta.url)), "..");
const args = process.argv.slice(2);
const sweep = args.includes("--sweep");
// --frames N: that many frames over the sweep (17 by default), for a reel.
const framesAt = args.indexOf("--frames");
const frameCount = framesAt >= 0 ? Math.max(2, Number(args[framesAt + 1]) || 17) : 17;
const out = path.resolve(args.find((a, i) => !a.startsWith("--") && args[i - 1] !== "--frames")
  ?? "/tmp/device-screen-under-real-light");
mkdirSync(out, { recursive: true });
const p = await connect("device-screen-under-real-light");
try {
  const made = await p.must("new_video", { width: 1920, height: 1080, seconds: 4 });
  const doc = made.video?.id ?? made.document ?? made.id;
  const on = (x) => ({ document: doc, ...x });
  await p.must("add_shape", on({ shape: "rectangle", frame: { x: 0, y: 0, width: 1920, height: 1080 }, fill: "#0E1013", name: "Set", seconds: 0, lengthSeconds: 4 }));
  const clip = idOf(await p.must("add_clip", on({ path: path.join(repo, "queue/audits/2026-12-07-lift-out-3-exploded-sc.png"), seconds: 0, lengthSeconds: 4 })));
  await p.must("set_device", on({ layer: clip, device: "macbook-pro", finish: "dark" }));
  await p.must("set_layer", on({ layer: clip, depth: 140, swing: -18, tip: -8 }));
  if (sweep) {
    // From above and behind the camera, where the lid's glass mirrors the
    // lamp to the eye.
    await p.must("set_light", on({ kind: "spot", seconds: 0, angle: 120, altitude: 68, softness: 0.2, strength: 0.9, haze: 0, dust: 0 }));
    await p.must("set_light", on({ kind: "spot", seconds: 4, angle: 0, altitude: 68 }));
    const files = [];
    const step = 4 / (frameCount - 1);
    for (let i = 0; i < frameCount; i++) {
      const t = Math.min(i * step, 3.96);
      const { image } = await p.call("video_frame", on({ seconds: t, maxSize: 960 }));
      const file = path.join(out, `sweep-${String(i).padStart(2, "0")}.png`);
      writeFileSync(file, Buffer.from(image.data, "base64"));
      files.push(file);
    }
    // The gleam is what a frame has over the screen that most frames do not:
    // each pixel's median over the sweep is the screen without it.
    console.log(execFileSync("python3", ["-c", `
import sys
from PIL import Image
box = (0.40, 0.25, 0.72, 0.65)
ims = [Image.open(f).convert("L") for f in sys.argv[1:]]
W, H = ims[0].size
cw, ch = int(box[2]*W) - int(box[0]*W), int(box[3]*H) - int(box[1]*H)
crops = [list(im.crop((int(box[0]*W), int(box[1]*H), int(box[2]*W), int(box[3]*H))).getdata()) for im in ims]
median = [sorted(c[k] for c in crops)[len(crops) // 2] for k in range(cw * ch)]
for i, c in enumerate(crops):
    v = sorted(c); n = len(v)
    over = [c[k] - median[k] for k in range(n)]
    k = max(range(n), key=lambda j: over[j])
    print(f"{min(i*${4 / (frameCount - 1)}, 3.96):.2f}s  screen darkest 5% {v[n//20]}  brightest 5% {v[n*95//100]}  gleam +{over[k]} at {(k % cw) / cw:.2f} across, {(k // cw) / ch:.2f} down")
`, ...files]).toString().trimEnd());
    p.close();
    process.exit(0);
  }
  // The screen's box in each frame, as fractions (the lit room frames the set
  // a little differently from the painted light).
  const shots = [
    ["global", { kind: "global" }, [0.40, 0.30, 0.30, 0.30]],
    ["spot", { kind: "spot", angle: 150, altitude: 40, softness: 0.2, strength: 0.9, haze: 0, dust: 0 }, [0.42, 0.35, 0.28, 0.28]],
    ["spot-haze", { kind: "spot", angle: 150, altitude: 40, softness: 0.2, strength: 0.9, haze: 0.14, dust: 0.3 }, [0.42, 0.35, 0.28, 0.28]],
    ["spot-behind", { kind: "spot", angle: 60, altitude: 70, softness: 0.2, strength: 0.9, haze: 0, dust: 0 }, [0.42, 0.35, 0.28, 0.28]],
  ];
  for (const [name, light, box] of shots) {
    await p.must("set_light", on(light));
    const { image } = await p.call("video_frame", on({ seconds: 1, maxSize: 960 }));
    const file = path.join(out, `scr-${name}.png`);
    writeFileSync(file, Buffer.from(image.data, "base64"));
    const levels = execFileSync("python3", ["-c", `
import sys
from PIL import Image
im = Image.open(sys.argv[1]).convert("L"); W, H = im.size
x, y, w, h = map(float, sys.argv[2:])
v = sorted(im.crop((int(x*W), int(y*H), int((x+w)*W), int((y+h)*H))).getdata()); n = len(v)
print(v[n//20], v[n//2], v[n*95//100])`, file, ...box.map(String)]).toString().trim();
    console.log(`${name.padEnd(12)} screen darkest 5% / middle / brightest 5%: ${levels}`);
  }
} catch (e) { console.error(e.message); process.exitCode = 1; }
p.close();
