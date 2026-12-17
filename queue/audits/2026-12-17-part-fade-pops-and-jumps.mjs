// Reproduction (sports car reel, 2026-12-17): under a real light, a model
// part keyed to fade in (opacity 0 to 100 over 2 s) does not fade. It is not
// drawn at all for the first part of the fade, then appears at full strength,
// and on the frame it appears the whole model is framed larger for one frame.
//   node queue/audits/2026-12-17-part-fade-pops-and-jumps.mjs <out-prefix>
import { connect } from "../../Scripts/reel-mcp.mjs";
import { writeFileSync } from "node:fs";
const out = process.argv[2] ?? "/tmp/fade";
const p = await connect("fade-repro");
const doc = (await p.must("new_video", { width: 960, height: 540, seconds: 4 })).video.id;
const box = (name, x, w) => ({ part: name, steps: [{ draw: "rectangle", on: "ground", center: [x, 0, 0], width: w, height: 0.6 }, { pushPull: "last", distance: 0.5 }] });
const first = await p.must("model_solid", { document: doc, name: "Fade", frame: { x: 80, y: 80, width: 800, height: 380 }, ...box("Base", 0, 0.6) });
const layer = first.layer;
await p.call("trim", { document: doc, clip: layer, toSeconds: 4 }).catch(() => {}); // already the video's length
await p.must("model_solid", { document: doc, layer, ...box("Fading", 1.2, 1.4) });
await p.must("key_part", { document: doc, layer, part: "Fading", property: "opacity", keys: [{ seconds: 0, value: 0, curve: "Hold" }, { seconds: 1, value: 0, curve: "Linear" }, { seconds: 3, value: 100 }], replace: true });
await p.must("set_light", { document: doc, on: true, kind: "window", angle: 100, altitude: 60, softness: 0.8, strength: 0.6, haze: 0, dust: 0, window: 0, floor: "glossy", floorColor: "#000000", environment: "studio", environmentStrength: 0.4 });
const rows = [];
for (let s = 1.0; s <= 3.01; s += 0.2) {
  const { image } = await p.call("video_frame", { document: doc, seconds: +s.toFixed(2), maxSize: 480 });
  const file = `${out}-${s.toFixed(1)}.png`;
  writeFileSync(file, Buffer.from(image.data, "base64"));
  rows.push(file);
}
console.log(rows.join("\n"));
p.close();
