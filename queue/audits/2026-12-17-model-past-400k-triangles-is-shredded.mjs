// Reproduction (sports car reel, 2026-12-17): six coil springs swept with a
// round profile. A round profile is cut into 96 sides at standard detail, so
// each 6-turn spring is about 110,000 triangles and six pass the renderer's
// 400,000 cap (LitMesh.mostTriangles). Past it the mesh is thinned by keeping
// every nth triangle (LitMesh.thin), which punches holes through every
// surface: the springs and the plate under them render shredded and striped.
// The same six springs with an 8-sided profile render whole.
//   node queue/audits/2026-12-17-model-past-400k-triangles-is-shredded.mjs <out-prefix>
import { connect } from "../../Scripts/reel-mcp.mjs";
import { writeFileSync } from "node:fs";
const out = process.argv[2] ?? "/tmp/thin";
const ngon = (r, n) => Array.from({ length: n }, (_, i) => [r * Math.cos((i + 0.5) * 2 * Math.PI / n), r * Math.sin((i + 0.5) * 2 * Math.PI / n)]);
const p = await connect("thin-repro");
for (const [name, profile] of [["round", { circle: { radius: 0.0075 } }], ["eight-sided", ngon(0.0075, 8)]]) {
  const doc = (await p.must("new_video", { width: 960, height: 540, seconds: 2 })).video.id;
  let layer, triangles = 0;
  const plate = await p.must("model_solid", { document: doc, name: "Springs", frame: { x: 80, y: 60, width: 800, height: 420 }, part: "Plate",
    steps: [{ draw: "rectangle", on: "ground", center: [0.15, 0, 0], width: 0.5, height: 0.2 }, { pushPull: "last", distance: 0.02 }] });
  layer = plate.layer;
  for (let i = 0; i < 6; i++) {
    await p.must("model_solid", { document: doc, layer, part: `Spring ${i + 1}`, steps: [{ followPath: { profile, path: { helix: { center: [i * 0.06, 0.02, 0], radius: 0.046, rise: 0.3, turns: 6 } } } }] });
  }
  await p.must("set_light", { document: doc, on: true, kind: "window", angle: 100, altitude: 60, softness: 0.8, strength: 0.6, haze: 0, dust: 0, window: 0, floor: "matte", environment: "studio", environmentStrength: 0.4 });
  await p.must("set_layer", { document: doc, layer, tip: -20, swing: 20 });
  const { image } = await p.call("render_picture", { document: doc });
  writeFileSync(`${out}-${name}.png`, Buffer.from(image.data, "base64"));
  console.log(name, "written");
}
p.close();
