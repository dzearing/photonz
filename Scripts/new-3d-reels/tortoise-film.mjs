// "A leaf": a small tortoise watches a leaf come down and land on its nose.
// The creature is sculpted by an agent's calls from a skeleton of balls, over
// front and side drawings (tortoise.mjs), then lit and keyed here.
//
//   node Scripts/new-3d-reels/tortoise-film.mjs build <folder>
//   node Scripts/new-3d-reels/tortoise-film.mjs film <folder> [--frames 1,4.5] [--export draft|final]
import path from "node:path";
import { studio, placer, W, H } from "./kit.mjs";
import { body, eye, shell, iris, pupil, leaf, stem, skin, EYE } from "./tortoise.mjs";

const s = await studio("tortoise"), { call, log } = s, LENGTH = 9;
if (s.mode === "build") {
  const document = (await call("new_video", { width: W, height: H, seconds: LENGTH })).json.video.id;
  let layer;
  for (const [part, group, steps] of [["Body", 0, skin(body)], ["Shell", 0, skin(shell)], ["Eye", "Eyes", skin(eye)], ["Iris", "Eyes", iris], ["Pupil", "Eyes", pupil], ["Blade", "Leaf", leaf], ["Stem", "Leaf", stem]]) {
    const t = Date.now(), a = (await call("model_solid", { document, ...(layer ? { layer } : { name: "Tortoise", frame: { x: 460, y: 330, width: 1000, height: 600 } }), part, ...(group ? { group } : {}), steps })).json;
    layer ??= a.layer; log(part, `${Date.now() - t} ms`, JSON.stringify((a.parts ?? []).find((p) => p.name === part)?.bounds ?? a.body?.bounds));
  }
  await call("trim", { document, clip: layer, toSeconds: LENGTH }).catch(() => {});
  await s.save(document, "tortoise.photonz");
} else {
  const { document, info } = await s.open("tortoise.photonz"), layer = info.layers.find((l) => l.name === "Tortoise").id;
  const key = s.key(document, layer), dress = s.dress(key);
  for (const [part, material, color] of [["Body", "soft-touch-plastic", "#6E5C40"], ["Eye", "glossy-plastic", "#1A120C"], ["Iris", "glossy-plastic", "#A8621C"], ["Pupil", "glossy-plastic", "#060404"], ["Blade", "leaf", "#7E3A14"], ["Stem", "raw-wood", "#7B4A22"]]) await dress(part, { material, color });
  await call("set_model", { document, layer, surface: "Shell", material: "soft-touch-plastic", pattern: { kind: "noise", size: .035, color: "#2B1A10", contrast: .75, sharpness: .35, warp: .4 } }).catch((e) => log("pattern", e.message.slice(-300)));
  await key("Shell", "color", [[0, "#7A4C28"]]);
  // the leaf swings down like a pendulum let go: side to side, turning as it swings
  const LAND = 4.6, REST = [.004, .1905, .3035], from = .62, fall = (t) => Math.min(1, t / LAND);
  const keys = (f, a, b, n) => Array.from({ length: n + 1 }, (_, i) => { const t = a + (b - a) * i / n; return [+t.toFixed(3), f(t), "Auto Bezier"]; });
  const sway = (t) => Math.sin(t * 2.7) * .085 * (1 - fall(t) ** 2);
  await key("Leaf", "move", [...keys((t) => [REST[0] + sway(t), REST[1] + from * (1 - fall(t)) ** 1.25 + Math.abs(Math.cos(t * 2.7)) * .02 * (1 - fall(t)), REST[2] + .02 * (1 - fall(t))].map((v) => +v.toFixed(4)), 0, LAND, 18), [LENGTH, REST, "Hold"]]);
  await key("Leaf", "turn", [...keys((t) => +(sway(t) * 420 + 62 * (1 - fall(t))).toFixed(1), 0, LAND, 18), [LENGTH, 0, "Hold"]], { hinge: { from: [0, 0, -1], to: [0, 0, 1] } });
  // the eyes find it, follow it down, and end up on its own nose
  const [, ey, ez] = EYE, up = (y) => Math.max(-26, Math.min(48, Math.atan2(y - ey, .11) * 180 / Math.PI));
  await key("Eyes", "turn", [[0, 0, "Ease in out"], [.55, 0, "Ease in out"], [.95, 48, "Auto Bezier"], ...keys((t) => +up(REST[1] + from * (1 - fall(t)) ** 1.25).toFixed(1), 1.9, LAND, 9), [LAND + .3, 20, "Hold"], [6.7, 20, "Ease in out"], [6.95, -4, "Hold"], [LENGTH, -4, "Hold"]], { hinge: { from: [1, ey, ez], to: [-1, ey, ez] } });
  // ---- a sheltered patch of earth, low sun from the left
  const GROUND = s.valueOf("--ground") ?? "#4A3826";
  await call("set_light", { document, on: true, kind: "window", angle: 150, altitude: 34, softness: .5, strength: .6, haze: 0, dust: 0, shaftColor: "#FFE6C6", environment: "overcast", environmentStrength: .28, floor: "matte", floorColor: GROUND, floorSweep: .35, rim: true, rimAngle: 25, rimAltitude: 30, rimStrength: .4, rimSoftness: .8, rimColor: "#FFD2A0" });
  if (s.valueOf("--light")) await call("set_light", { document, ...JSON.parse(s.valueOf("--light")) });
  await call("set_camera", { document, focalLength: 85 });
  // ---- the camera: slow, close, a little below its eye
  await call("fly_camera", { document, stops: [{ seconds: 0, layer, fill: .5 }, { seconds: LENGTH, x: W / 2, y: H / 2, z: 0, width: 100, height: 100 }] });
  const { camera, layers } = (await call("read_document", { document })).json, [middle, zero] = camera.flight.stops, f = layers.find((l) => l.id === layer).frame; middle.z -= zero.z;
  const box = { min: [-.1775, .004, -.224], max: [.1775, .2745, .3208] }, scale = f.width / (box.max[0] - box.min[0]), at = placer({ box, middle, scale });
  log(JSON.stringify(f), "points a metre", scale.toFixed(0));
  const stop = ({ near, width, ...o }) => ({ hold: 0, ...o, ...at(near), width: width * scale, height: width * scale * .5625, fill: 1 });
  const STOPS = s.valueOf("--stops") ? JSON.parse(s.valueOf("--stops")) : [
    { seconds: 0, near: [0, .165, .02], width: .40, tip: 4, swing: -44 }, { seconds: LENGTH, near: [0, .155, .09], width: .23, tip: 3, swing: -38 }];
  await call("fly_camera", { document, bank: 0, arc: 0, creep: 0, ease: .5, stops: STOPS.map(stop) });
  if (s.exists("tune.wav")) await call("add_clip", { document, path: path.join(s.out, "tune.wav"), seconds: 0 });
  await s.save(document, "film.photonz");
  await s.finish(document, "a-leaf");
}
s.photonz.close();
