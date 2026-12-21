// node queue/audits/2026-12-21-solid-words-in-a-lit-room.mjs [out-dir]
// Three solid words on a lit floor through a 50 mm lens beside the same words
// flat, at five places on the canvas, measured off the pictures. Needs the
// probe running (Scripts/probe-app.sh).
import { execFileSync } from "node:child_process";
import { writeFileSync, readFileSync, mkdirSync } from "node:fs";
const { connect } = await import(new URL("../../Scripts/reel-mcp.mjs", import.meta.url));
const out = process.argv[2] ?? "/tmp/solid-words"; mkdirSync(out, { recursive: true });
const p = await connect("solid-words"), { call, must } = p, W = 1920, H = 1080;
const id = (a) => a.layer ?? a.id ?? a.layers?.[0];
const WORDS = ["It", "all", "clicks."];
const shot = async (doc, name) => {
  const { image } = await call("render_picture", { document: doc, maxSize: W });
  writeFileSync(`${out}/${name}.png`, Buffer.from(image.data, "base64"));
  return pixels(`${out}/${name}.png`);
};
function pixels(png) {
  const bmp = png.replace(/\.png$/, ".bmp"); execFileSync("sips", ["-s", "format", "bmp", png, "--out", bmp], { stdio: "ignore" });
  const b = readFileSync(bmp), at = b.readUInt32LE(10), w = b.readInt32LE(18), hh = b.readInt32LE(22), h = Math.abs(hh), n = b.readUInt16LE(28) / 8, row = Math.ceil(w * n / 4) * 4;
  execFileSync("rm", [bmp]);
  return { w, h, luma: (x, y) => { const o = at + (hh > 0 ? h - 1 - y : y) * row + x * n; return 0.11 * b[o] + 0.59 * b[o + 1] + 0.3 * b[o + 2]; } };
}
// Where each word stands: its ink against the same room without it, above the
// last tenth of the letters, where the floor's shadow lies.
function measure(room, pic, frames) {
  return frames.map((f) => {
    let [l, r, t] = [1e9, -1, 1e9];
    for (let y = Math.max(0, f.y); y < Math.min(H, f.y + f.height * 0.72); y++) for (let x = Math.max(0, f.x - 40); x < Math.min(W, f.x + f.width + 40); x++)
      if (room.luma(x, y) - pic.luma(x, y) > 0.3 * room.luma(x, y)) { l = Math.min(l, x); r = Math.max(r, x); t = Math.min(t, y); }
    return { l, r, t };
  });
}
const place = { left: [60, 700], middle: [620, 560], right: [1060, 700], high: [500, 120], low: [420, 850] };
for (const [name, [x0, y]] of Object.entries(place)) {
  const made = await must("new_video", { width: W, height: H, seconds: 2 }), doc = made.video?.id ?? made.document ?? made.id, on = (a) => ({ document: doc, ...a });
  await must("add_shape", on({ shape: "rectangle", name: "Wall", fill: "#D8C8B0", frame: { x: 0, y: 0, width: W, height: H }, seconds: 0, lengthSeconds: 2 }));
  let x = x0; const ids = [], frames = [];
  for (const t of WORDS) {
    const l = id(await must("add_text", on({ text: t, fontSize: 200, color: "#14101C", x, y, seconds: 0, lengthSeconds: 2 })));
    ids.push(l); const f = (await must("read_document", on({}))).layers.find((v) => v.id === l).frame; frames.push(f); x += f.width + 50;
  }
  await must("set_light", on({ on: true, kind: "window", angle: 140, altitude: 42, softness: 0.55, strength: 0.3, haze: 0, dust: 0, floor: "matte", floorColor: "#D8C8B0", floorSweep: 0.25, environment: "overcast", environmentStrength: 0.5 }));
  await must("set_camera", on({ focalLength: 50 }));
  const flat = await shot(doc, `${name}-flat`);
  for (const l of ids) await must("extrude", on({ layer: l, look: "satin" }));
  const solid = await shot(doc, `${name}-solid`);
  for (const l of ids) await must("set_layer", on({ layer: l, visible: false }));
  const room = await shot(doc, `${name}-room`);
  const a = measure(room, flat, frames), b = measure(room, solid, frames);
  const gaps = (m) => [m[1].l - m[0].r, m[2].l - m[1].r];
  console.log(name.padEnd(7), "tops flat", a.map((m) => m.t).join(" "), "solid", b.map((m) => m.t).join(" "),
    "| widths flat", a.map((m) => m.r - m.l).join(" "), "solid", b.map((m) => m.r - m.l).join(" "),
    "| gaps flat", gaps(a).join(" "), "solid", gaps(b).join(" "));
}
p.close(); process.exit(0);
