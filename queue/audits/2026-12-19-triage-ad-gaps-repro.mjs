// node 2026-12-19-triage-ad-gaps-repro.mjs <wall|words|keys> [film.photonz]
// Triage's own check of three gaps filed from the 3D ad. Needs the probe running; writes /tmp/tri.
import { writeFileSync, mkdirSync } from "node:fs";
const { connect } = await import(new URL("../../Scripts/reel-mcp.mjs", import.meta.url));
mkdirSync("/tmp/tri", { recursive: true });
const what = process.argv[2], p = await connect("triage"), { call, must } = p, W = 1280, H = 720;
const id = (a) => a.layer ?? a.id ?? a.layers?.[0];
const shot = async (doc, name) => { const { image } = await call("render_picture", { document: doc, maxSize: W }); writeFileSync(`/tmp/tri/${name}.png`, Buffer.from(image.data, "base64")); };
const set = async () => {
  const made = await must("new_video", { width: W, height: H, seconds: 2 }), doc = made.video?.id ?? made.document ?? made.id, on = (a) => ({ document: doc, ...a });
  const back = id(await must("add_shape", on({ shape: "rectangle", name: "Wall", fill: "#B08040", frame: { x: 0, y: 0, width: W, height: H }, seconds: 0, lengthSeconds: 2 })));
  return { doc, on, back };
};
const light = (on) => must("set_light", on({ on: true, kind: "window", angle: 140, altitude: 42, softness: 0.55, strength: 0.7, haze: 0, dust: 0, floor: "matte", floorColor: "#B08040", floorSweep: 0.25, environment: "overcast", environmentStrength: 0.35 }));
if (what === "wall") {
  const { doc, on } = await set(); await light(on);
  for (const swing of [0, 10, 20, 25]) { await must("set_camera", on({ focalLength: 50, swing, tip: 0 })); await shot(doc, `wall-${swing}`); }
}
if (what === "words") {
  const { doc, on } = await set(), words = ["It", "all", "clicks."]; let x = 140; const flat = [];
  for (const t of words) { const l = id(await must("add_text", on({ text: t, fontSize: 150, color: "#2A1C44", x, y: 420, seconds: 0, lengthSeconds: 2 }))); flat.push(l); const q = (await must("read_document", on({}))).layers.find((v) => v.id === l); console.log(t, "flat", JSON.stringify(q.frame)); x += q.frame.width + 40; }
  await light(on); await must("set_camera", on({ focalLength: 50 })); await shot(doc, "words-flat");
  for (const l of flat) await must("extrude", on({ layer: l, look: "satin" })); await shot(doc, "words-solid");
}
if (what === "keys") {
  const o = await must("open_document", { path: process.argv[3] }), doc = o.document ?? o.id ?? o.documents?.[0]?.id, on = (a) => ({ document: doc, ...a });
  const d = await must("read_document", on({})), solid = d.layers.find((l) => !/Light|Trail|Wall|Music|Word/.test(l.name));
  console.log("layers", d.layers.length, "timing on", solid?.name);
  const time = async (n, f) => { const t = performance.now(); try { await f(); } catch (e) { n += " (" + e.message.slice(-160) + ")"; } console.log(n, Math.round(performance.now() - t), "ms"); };
  for (let i = 0; i < 3; i++) await time("set_camera one key", () => must("set_camera", on({ seconds: 3.1 + i, ease: "autoBezier", swing: 5 + i })));
  for (let i = 0; i < 3; i++) await time("set_light one key", () => must("set_light", on({ seconds: 3.3 + i, strength: 0.2 + i / 10 })));
  await time("read_document", () => must("read_document", on({})));
}
p.close(); process.exit(0);
