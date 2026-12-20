// The robot's film: what it does when, the moonlight, the one locked camera.
// Read by robot.mjs. Its sounds (robot-tune.py) are laid on the same times.
import path from "node:path";
import { placer, W, H } from "./kit.mjs";
const r3 = (v) => +v.toFixed(3);
// the tune it hums, as button presses: [seconds, which button]
const BEAT = .42, line = (t, n) => [[0, .75], [.75, .25], [1, 1], [2, 1], [3, 1], [4, 2]].map(([b, d], i) => [r3(t + b * BEAT), n[i], d * BEAT]);
export const HUM = [...line(14.6, [1, 1, 2, 1, 3, 2]), ...line(17.7, [1, 1, 2, 1, 3, 3])];
export async function film({ s, pieces, look, L, LENGTH, GA, BD, DOOR, KY, HB, CK, parts }) {
  const { call, log, args } = s;
  const { document, info } = await s.open("robot.photonz"), layer = info.layers.find((l) => l.name === "Shelf").id;
  const key = s.key(document, layer), dress = s.dress(key);
  await call("trim", { document, clip: layer, toSeconds: LENGTH }).catch(() => {});
  await call("set_model", { document, layer, material: "varnished-wood", pattern: { kind: "stripes", species: "walnut", cut: "plain", contrast: .8, roughness: .45 } });
  for (const p of pieces) if (L[look[p.name]]) await dress(p.name, L[look[p.name]]);
  const EASE = "cubic-bezier(0.45, 0, 0.2, 1)", SNAP = "cubic-bezier(0.6, 0, 0.3, 1.0)";
  // ---- eyes: a flicker, then on; out when the noise comes; one looks first
  const OFF = "#15120D", ON = "#FFE9B8", at = (...k) => k.map(([t, v, c]) => [t, v, c ?? "Hold"]);
  await key("Eye 1", "color", at([0, OFF], [3.0, ON], [3.07, OFF], [3.22, ON], [3.28, OFF], [3.5, OFF, "Ease out"], [3.75, ON], [22.95, ON, "Ease out"], [23.1, OFF], [28.3, OFF, "Ease out"], [28.6, ON], [30.6, OFF], [30.95, ON], [32.2, ON, "Ease in"], [32.8, OFF]));
  await key("Eye 2", "color", at([0, OFF], [3.6, OFF, "Ease out"], [3.95, ON], [22.95, ON, "Ease out"], [23.1, OFF], [26.2, OFF, "Ease out"], [26.7, ON], [32.2, ON, "Ease in"], [32.8, OFF]));
  // ---- the head: left, right past the lens, back; down to see; up like a shot
  const UP = (x, z) => ({ hinge: { from: [x, 0, z], to: [x, 1, z] } });
  await key("Head", "turn", [[0, 0, "Hold"], [4.6, 0, EASE], [5.4, -52, "Hold"], [6.4, -52, EASE], [7.9, 50, "Hold"], [8.8, 50, EASE], [9.5, 0, "Hold"], [14.6, 0, "Ease in out"], [15.4, 7, "Ease in out"], [16.6, -7, "Ease in out"], [18.0, 7, "Ease in out"], [19.4, -7, "Ease in out"], [20.6, 0, "Hold"], [26.9, 0, EASE], [27.6, 24, "Hold"], [28.5, 24, EASE], [29.2, 0, "Hold"], [LENGTH, 0]], UP(0, 0));
  await key("Skull", "turn", [[0, 9, "Hold"], [3.6, 9, EASE], [4.1, 0, "Hold"], [12.5, 0, EASE], [13.3, 17, "Hold"], [20.9, 17, EASE], [21.35, 23, "Hold"], [21.7, 23, "Ease in out"], [22.1, 18, "Hold"], [22.62, 18, SNAP], [22.82, -3, "Ease in out"], [23.1, 0, "Hold"], [32.2, 0, EASE], [33.0, 9, "Hold"], [LENGTH, 9]], { hinge: { from: [-1, HB, 0], to: [1, HB, 0] } });
  // ---- the door, and what is behind it
  await key("Door", "turn", [[0, 0, "Hold"], [11.2, 0, "cubic-bezier(0.4, 0, 0.3, 1)"], [12.6, -118, "Hold"], [22.55, -118, "cubic-bezier(0.5, 0, 0.8, 0.6)"], [22.8, 0, "Ease out"], [22.87, -5, "Ease in"], [22.94, 0, "Hold"], [LENGTH, 0]], UP(DOOR[0] - .012, BD + .012));
  const flame = [[0, 100, "Linear"]]; for (let t = 11; t < 21.2; t += .13) flame.push([r3(t), r3(96 + 9 * Math.sin(t * 9.1) * Math.sin(t * 3.7)), "Ease in out"]);
  flame.push([21.3, 104, "Ease in"], [21.42, 60, "Ease in"], [21.5, 1, "Hold"], [LENGTH, 1]);
  await key("Flame", "size", flame, { pivot: [CK[0], CK[1] + .487, CK[2]] });
  await key("Flame", "opacity", at([0, 100], [21.5, 0], [LENGTH, 0]));
  // ---- lamps on its chest, and the one on its head: they are its voice
  const lamps = { 1: ["#FF4B32", "#1E0805"], 2: ["#FFB02E", "#1E1405"], 3: ["#49E07B", "#071A0D"] };
  const blink = (n) => { const [on, off] = lamps[n], k = [[0, off, "Hold"]]; const p = (t, d) => k.push([r3(t), on, "Hold"], [r3(t + d * .55), on, "Ease out"], [r3(t + d * .86), off, "Hold"]); p(9.8 + .25 * n, .22); for (const [t, m, d] of HUM) if (m === n) p(t, d); if (n === 2) { p(29.6, .3); } if (n === 3) p(29.95, .5); return k; };
  for (const n of [1, 2, 3]) await key(`Button ${n}`, "color", blink(n));
  await key("Antenna lamp", "color", [[0, lamps[1][1], "Hold"], ...[...HUM.map(([t, , d]) => [t, d]), [29.6, .3], [29.95, .6]].flatMap(([t, d]) => [[r3(t), "#FF4B32", "Ease in"], [r3(t + Math.min(d * .85, d - .05)), lamps[1][1], "Hold"]])]);
  // ---- the gauge, the key in its side, the arms
  const needle = [[0, 118, "Hold"], [3.3, 118, "Ease out"], [3.8, -20, "Ease in out"], [4.1, 8, "Ease in out"], [4.4, 0, "Linear"]]; for (let t = 5; t < 22.4; t += .5) needle.push([t, r3(7 * Math.sin(t * 2.3)), "Ease in out"]); needle.push([22.6, 0, "Ease out"], [22.8, -78, "Ease in"], [23.6, 118, "Hold"], [26.3, 118, "Ease out"], [26.8, 0, "Hold"], [32.2, 0, "Ease in"], [33, 118]);
  await key("Needle", "turn", needle, { hinge: { from: [...GA, 0], to: [...GA, 1] } });
  await key("Key", "turn", [[0, 0, "Hold"], [3.6, 0, "Linear"], [22.7, 660, "Hold"], [26.5, 660, "Linear"], [32.4, 850, "Hold"], [LENGTH, 850]], { hinge: { from: [-1, KY, -.30], to: [0, KY, -.30] } });
  const arm = (d) => [[0, 0, "Hold"], [11.0, 0, EASE], [11.9, -16 - d, "Hold"], [14.6, -16 - d, "Ease in out"], ...[15.4, 16.6, 18, 19.4].map((t, i) => [t, (i % 2 ? -10 : -24) - d, "Ease in out"]), [20.6, -16 - d, "Hold"], [22.6, -16 - d, SNAP], [22.85, -62, "Hold"], [23.2, -62, "cubic-bezier(0.5, 0, 0.9, 0.7)"], [23.55, 0, "Ease out"], [23.65, -6, "Ease in"], [23.75, 0, "Hold"], [LENGTH, 0]];
  for (const i of [1, 2]) await key(`Arm ${i}`, "turn", arm(i === 1 ? 5 : 0), { hinge: { from: [-1, 1.86, 0], to: [1, 1.86, 0] } });
  log("keyed");
  // ---- a shop after hours: the moon through a window on the left
  await call("set_layer", { document, layer, x: 360, y: 240, width: 1200, height: 700, tip: 0, swing: 0 });
  await call("set_light", { document, on: true, kind: "window", angle: 140, altitude: 48, softness: .45, strength: .5, haze: 0, dust: 0, shaftColor: "#2F4668", environment: "window room", environmentStrength: .36, rim: true, rimAngle: 30, rimAltitude: 40, rimStrength: .12, rimSoftness: .7, rimColor: "#8FB4FF" });
  await call("set_camera", { document, focalLength: 60, bloom: 10 });
  await call("fly_camera", { document, stops: [{ seconds: 0, layer, fill: .5 }, { seconds: LENGTH, x: W / 2, y: H / 2, z: 0, width: 100, height: 100 }] });
  const [middle, zero] = (await call("read_document", { document })).json.camera.flight.stops; middle.z -= zero.z;
  const box = { min: [9, 9, 9], max: [-9, -9, -9] };
  for (const p of Object.values(parts)) for (let i = 0; i < 3; i++) { box.min[i] = Math.min(box.min[i], p.bounds.min[i]); box.max[i] = Math.max(box.max[i], p.bounds.max[i]); }
  const scale = Number(s.valueOf("--scale") ?? 92), place = placer({ box, middle, scale }), width = args.includes("--calibrate") ? 6 : 6.8;
  const stop = (seconds) => ({ seconds, hold: 0, ...place(args.includes("--calibrate") ? [0, 1.8, .46] : [.02, 1.74, .2]), width: width * scale, height: width * scale * .4, fill: 1, tip: args.includes("--calibrate") ? 0 : 4, swing: 0 });
  await call("fly_camera", { document, bank: 0, arc: 0, creep: 0, ease: .5, stops: [stop(0), stop(LENGTH)] });
  if (args.includes("--sound")) await call("add_clip", { document, path: path.join(s.out, "tune.wav"), seconds: 0 });
  await s.save(document, "film.photonz");
  await s.finish(document, "night-shift");
}
