// Reproduction (sports car reel, 2026-12-17): three boxes coloured #000000
// under a studio light, rubber, soft-touch plastic and glossy plastic. Only
// the glossy one renders black; rubber and soft-touch render a light grey,
// because NaturalMaterial's subsurface colour is the colour mixed 45 percent
// toward white (Sources/PhotonzCore/NaturalMaterial.swift, `lighter`).
//   node queue/audits/2026-12-17-dark-rubber-renders-grey.mjs <out.png>
import { connect } from "../../Scripts/reel-mcp.mjs";
import { writeFileSync } from "node:fs";
const p = await connect("rubber-repro");
const doc = (await p.must("new_video", { width: 960, height: 540, seconds: 2 })).video.id;
let layer;
for (const [i, m] of ["rubber", "soft-touch-plastic", "glossy-plastic"].entries()) {
  const r = await p.must("model_solid", { document: doc, ...(layer ? { layer } : { name: "Boxes", frame: { x: 80, y: 100, width: 800, height: 340 } }), part: m,
    steps: [{ draw: "rectangle", on: "ground", center: [i * 0.6 - 0.6, 0, 0], width: 0.4, height: 0.4 }, { pushPull: "last", distance: 0.4 }] });
  if (!layer) await p.call("trim", { document: doc, clip: r.layer, toSeconds: 2 }).catch(() => {});
  layer = r.layer;
}
for (const m of ["rubber", "soft-touch-plastic", "glossy-plastic"]) {
  await p.must("key_part", { document: doc, layer, part: m, property: "color", keys: [{ seconds: 0, value: "#000000" }], replace: true });
  await p.must("key_part", { document: doc, layer, part: m, property: "material", keys: [{ seconds: 0, value: m }], replace: true });
}
// the sports car reel's stage: black sweep, light overhead, studio behind the camera
await p.must("set_light", { document: doc, on: true, kind: "window", angle: 100, altitude: 75, softness: 0.9, strength: 0.6, haze: 0, dust: 0, window: 0, shafts: 0,
  floor: "glossy", floorColor: "#000000", floorSweep: 1, environment: "studio", environmentStrength: 0.6, environmentTurn: 180 });
await p.must("set_layer", { document: doc, layer, tip: -15, swing: 0 });
await p.must("set_layer", { document: doc, layer, x: 60, y: 120, width: 840, height: 300 });
const { image } = await p.call("render_picture", { document: doc });
writeFileSync(process.argv[2] ?? "/tmp/rubber.png", Buffer.from(image.data, "base64"));
p.close();
