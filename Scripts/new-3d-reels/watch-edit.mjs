#!/usr/bin/env node
// Cuts the watch's shots on the score, with a depth gauge that drops at every
// cut. node Scripts/new-3d-reels/watch-edit.mjs <folder> [--draft] [--export draft|final] [--frames 1,2]
import path from "node:path";
import { SHOTS, PAD } from "./watch-film.mjs";
process.argv.splice(2, 0, "edit");
const { studio, W, H } = await import("./kit.mjs");
const s = await studio("watch"), { call, log, out, args } = s;
const DEPTH = [0, 40, 90, 140, 200, 200], names = Object.keys(SHOTS), END = names.reduce((q, n) => q + SHOTS[n].seconds, 0);
const document = (await call("new_video", { width: W, height: H, seconds: 1 })).json.video.id;
let t = 0; const cuts = [];
for (const n of names) {
  const id = (await call("add_clip", { document, path: path.join(out, `shot-${n}${args.includes("--draft") ? "-draft" : ""}.mp4`), seconds: t })).json;
  const clip = id.clip?.id ?? id.id ?? id.layer ?? id.clip; await call("trim", { document, clip, fromSeconds: PAD, toSeconds: PAD + SHOTS[n].seconds });
  await call("move_clip", { document, clip, seconds: t }).catch((e) => log(e.message.slice(-160)));
  await call("set_layer", { document, layer: clip, x: 0, y: 0, width: W, height: H });
  cuts.push(t); t += SHOTS[n].seconds;
}
await call("add_clip", { document, path: path.join(out, "tune.wav"), seconds: 0 });
// ---- the gauge: a hairline down the left, a tick that drops, the metres beside it
const X = 110, TOP = 250, TALL = 580, GONE = cuts[5] - .0, y = (d) => TOP + TALL * d / 200, INK = "#DCE9EE";
const shape = async (a) => (await call("add_shape", { document, seconds: 0, lengthSeconds: GONE, ...a })).json, idOf = (j) => j.layer?.id ?? j.id ?? j.layer;
await shape({ shape: "rectangle", name: "Gauge", frame: { x: X, y: TOP, width: 2, height: TALL }, fill: INK, stroke: "none", opacity: .34 });
for (const d of [0, 50, 100, 150, 200]) await shape({ shape: "rectangle", name: `Mark ${d}`, frame: { x: X, y: y(d) - 1, width: 14, height: 2 }, fill: INK, stroke: "none", opacity: .5 });
const mark = idOf(await shape({ shape: "rectangle", name: "Depth", frame: { x: X - 12, y: y(0) - 2, width: 34, height: 4 }, fill: "#FF6A2B", stroke: "none" }));
const drop = (dx, dy) => cuts.slice(0, 5).flatMap((c, i) => i ? [{ seconds: c, value: { x: dx, y: y(DEPTH[i - 1]) + dy }, curve: "cubic-bezier(0.2, 0.9, 0.25, 1)" }, { seconds: +(c + .7).toFixed(2), value: { x: dx, y: y(DEPTH[i]) + dy }, curve: "Hold" }] : [{ seconds: 0, value: { x: dx, y: y(0) + dy }, curve: "Hold" }]);
const word = async (text, a) => idOf((await call("add_text", { document, text, color: INK, shadow: false, fontSize: 46, ...a })).json);
await call("set_keys", { document, layer: mark, property: "position", keys: drop(X - 12, -2), replace: true }).catch((e) => log(e.message.slice(-300)));
for (let i = 0; i < 5; i++) {
  const id = await word(`${DEPTH[i]} m`, { x: X + 44, y: y(DEPTH[i]) - 30, seconds: cuts[i] + (i ? .12 : 0), lengthSeconds: SHOTS[names[i]].seconds - (i ? .12 : 0), name: `${DEPTH[i]} m` });
  await call("set_keys", { document, layer: id, property: "opacity", keys: [{ seconds: cuts[i] + (i ? .12 : 0), value: 0, curve: "Ease out" }, { seconds: cuts[i] + (i ? .45 : .5), value: 100 }], replace: true }).catch((e) => log(e.message.slice(-300)));
}
// ---- the last shot's words, on the left where the watch leaves room
const last = cuts[5], say = async (text, at, a) => { const id = await word(text, { seconds: at, lengthSeconds: END - at, ...a }); await call("set_keys", { document, layer: id, property: "opacity", keys: [{ seconds: at, value: 0, curve: "Ease out" }, { seconds: at + .9, value: 100 }], replace: true }); };
await say("Two hundred metres down.", last + 10, { x: X, y: 800, fontSize: 64, tracking: -.02, name: "Line 1" });
await say("Still ticking.", last + 12.5, { x: X, y: 886, fontSize: 64, tracking: -.02, color: "#3DF0C0", name: "Line 2" });
await s.save(document, "edit.photonz");
await s.finish(document, "two-hundred-metres");
s.photonz.close();
