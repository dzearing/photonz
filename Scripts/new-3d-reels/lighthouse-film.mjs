// The film of the lighthouse: a light climbs the stairs window by window, the
// lamp strikes on the bar line and comes round once a bar, and we cross the
// water to whoever lit it. Read by lighthouse.mjs. The sky and the sound:
//   uv run -q --with numpy --with scipy --with pillow python night-sky.py <folder>/night.hdr 1.2 <folder>/sky.png
//   uv run -q --with numpy --with scipy python lighthouse-tune.py <folder>/tune.wav
import path from "node:path";
import { placer, W, H } from "./kit.mjs";
const r3 = (v) => +v.toFixed(3);
export const CLIMB = [4, 6, 8], GLOW = 10, STRIKE = 12, OUT = 16; // seconds
export async function film({ s, pieces, look, L, OY, FLOOR, KX, KZ, KB, BAR, LENGTH, parts }) {
  const { call, log, args } = s;
  const { document, info } = await s.open("lighthouse.photonz"), layer = info.layers.find((l) => l.name === "Lighthouse").id;
  const key = s.key(document, layer), dress = s.dress(key);
  await call("trim", { document, clip: layer, toSeconds: LENGTH }).catch(() => {});
  await call("set_model", { document, layer, material: "ceramic", finish: { color: "#837D73" }, pattern: { kind: "noise", size: .16, color: "#15171A", contrast: .7, warp: .6, roughness: .62, relief: .006 } });
  for (const p of pieces) if (look[p.name] !== "rock") await dress(p.name, L[look[p.name]]);
  // ---- lights that come on: a dark lamp is a black one
  const DARK = "#0B0805", on = (t, c, d = .5) => [[0, DARK, "Hold"], [t, DARK, "Ease in out"], [r3(t + d), c]];
  for (const [i, t] of CLIMB.entries()) await key(`Window ${i + 1}`, "color", [...on(t, "#FFB65C", .45).slice(0, 2), [t + .45, "#FFB65C", "Hold"], [t + 2.5, "#FFB65C", "Ease in out"], [t + 3.6, i === 2 ? "#FFB65C" : "#1A1008"]]);
  await key("Optic lamp", "color", on(GLOW, "#FFD89A", 1.2));
  for (const i of [1, 2]) await key(`Lamp face ${i}`, "color", on(STRIKE - .35, "#FFE7B4", .35));
  // ---- the camera, so the lamp can look down it on every bar line
  const STOPS = [
    { t: 0, near: [2.1, 1.75, 0], width: 12, tip: 1.6, swing: -8 }, { t: 8, near: [1.7, 1.85, 0], width: 9.8, tip: 1, swing: -6 },
    { t: 16, near: [.8, 2.2, 0], width: 6, tip: .8, swing: 0 }, { t: 23, near: [.28, 2.74, .05], width: 2.5, tip: 2.6, swing: 7 },
    { t: 28.5, near: [.13, 2.81, .12], width: 1.25, tip: 5, swing: 11 }, { t: LENGTH, near: [.12, 2.815, .12], width: 1.05, tip: 4, swing: 12 },
  ];
  // the whole way across at the lamp's own height, so it looks straight at us
  const FOCAL = 50, away = (q) => q.width * FOCAL / 36;
  for (const q of STOPS) q.tip = r3(Math.asin((OY - q.near[1]) / away(q)) * 180 / Math.PI);
  // where the camera is round the lamp, in degrees: not its swing, since it looks past the tower
  const round = (q) => Math.atan2(q.near[0] + away(q) * Math.sin(q.swing * Math.PI / 180), q.near[2] + away(q) * Math.cos(q.swing * Math.PI / 180)) * 180 / Math.PI;
  const roundAt = (t) => { const i = Math.max(0, Math.min(STOPS.length - 2, STOPS.findIndex((q) => q.t >= t) - 1)), a = STOPS[i], b = STOPS[i + 1], u = (t - a.t) / (b.t - a.t); return round(a) + (round(b) - round(a)) * u; };
  // from rest in the dark at 8 s to half a turn a bar, facing us at the strike
  const RATE = 180 / BAR, face = (t) => Number(s.valueOf("--sign") ?? 1) * roundAt(t), turn = [[0, 0, "Hold"]], start = STRIKE - 4;
  const speed = (t) => t <= start ? 0 : t >= STRIKE ? 1 : (1 - Math.cos(Math.PI * (t - start) / 4)) / 2;
  const at = (t) => { let a = 0; for (let q = STRIKE; q > t; q -= .02) a -= RATE * speed(q - .01) * .02; return t >= STRIKE ? RATE * (t - STRIKE) : a; };
  turn[0][1] = r3(at(start) + face(STRIKE));
  for (let t = start; t <= LENGTH + 1e-6; t += t < STRIKE ? .2 : .5) turn.push([r3(t), r3(at(t) + face(Math.max(t, STRIKE))), "Linear"]);
  await key("Optic", "turn", turn, { hinge: { from: [0, OY - 1, 0], to: [0, OY, 0] } });
  // a beam in the air shows from the side; looked down, it is only the lamp
  for (const [i, v] of [13, 6].entries()) {
    const k = [[0, 0, "Hold"]]; for (let t = STRIKE - .35; t <= LENGTH; t += .25) k.push([r3(t), r3(v * Math.min(1, (t - STRIKE + .35) / .6) * Math.max(0, (Math.abs(Math.sin((RATE * (t - STRIKE)) * Math.PI / 180)) - .5) / .5) ** 1.4), "Linear"]);
    await key(`Air ${i + 1}`, "opacity", k);
  }
  // ---- the keeper comes out behind the second pass, and lifts a hand to us
  for (const p of ["Keeper", "Keeper left arm", "Keeper right arm"]) await key(p, "opacity", [[0, 0, "Hold"], [OUT, 100, "Hold"], [LENGTH, 100]]);
  const shoulder = [KX + .020, KB + .127, KZ];
  await key("Keeper right arm", "turn", [[0, 0, "Hold"], [27.6, 0, "cubic-bezier(0.4, 0, 0.2, 1)"], [28.7, 128, "Ease in out"], [29.1, 108, "Ease in out"], [29.5, 132, "Ease in out"], [29.9, 108, "Ease in out"], [30.3, 130, "Ease in out"], [31.4, 118]], { hinge: { from: shoulder, to: [shoulder[0] + .3, shoulder[1], shoulder[2] + 1] } });
  log("keyed");
  // ---- the night
  const FRAME = { x: 0, y: -100, width: 1920, height: 1480 };
  await call("set_layer", { document, layer, ...FRAME, tip: 0, swing: 0 });
  await call("add_clip", { document, path: path.join(s.out, "sky.png"), behind: true, seconds: 0, lengthSeconds: LENGTH });
  const sky = (await call("read_document", { document })).json.layers.find((l) => /sky/i.test(l.name));
  await call("set_layer", { document, layer: sky.id, x: -W * 4, y: -H * 5.2, width: W * 9, height: H * 9, depth: -5000 }).catch((e) => log(e.message));
  await call("set_light", { document, on: true, kind: "sun", angle: 160, altitude: 30, softness: .5, strength: .2, haze: 0, dust: 0, shaftColor: "#2C3B58", environment: path.join(s.out, "night.hdr"), environmentStrength: 1.2, environmentTurn: Number(s.valueOf("--turn") ?? -50), rim: true, rimAngle: 150, rimAltitude: 28, rimStrength: .45, rimSoftness: .6, rimColor: "#9DBBFF", floor: "mirror", floorGloss: .93, floorColor: "#060B12", floorSweep: 0 });
  await call("set_camera", { document, focalLength: FOCAL, bloom: 12 });
  await call("fly_camera", { document, stops: [{ seconds: 0, layer, fill: .5 }, { seconds: LENGTH, x: W / 2, y: H / 2, z: 0, width: 100, height: 100 }] });
  log(JSON.stringify((await call("read_document", { document })).json.layers.find((l) => l.id === layer)).slice(0, 500));
  const [middle, zero] = (await call("read_document", { document })).json.camera.flight.stops; middle.z -= zero.z;
  const box = { min: [9, 9, 9], max: [-9, -9, -9] };
  for (const p of Object.values(parts)) for (let i = 0; i < 3; i++) { box.min[i] = Math.min(box.min[i], p.bounds.min?.[i] ?? p.bounds[0][i]); box.max[i] = Math.max(box.max[i], p.bounds.max?.[i] ?? p.bounds[1][i]); }
  const scale = Number(s.valueOf("--scale") ?? 55.5), place = placer({ box, middle, scale });
  log(JSON.stringify({ box, scale }));
  const stop = ({ t, near, width, ...o }) => ({ seconds: t, hold: 0, ...place(near), width: width * scale, height: width * scale * .4, fill: 1, ...o });
  await call("fly_camera", { document, bank: 0, arc: 0, creep: 0, ease: .5, stops: (args.includes("--calibrate") ? [{ t: 0, near: [0, 1.68, 0], width: 1, tip: 0, swing: 0 }, { t: LENGTH, near: [0, 1.68, 0], width: 1, tip: 0, swing: 0 }]
    // --hold <t>: the camera locked off at its stop at t, so frames differ only by what moves in the set and by noise
    : s.valueOf("--hold") ? (({ t, ...q }) => [{ ...q, t: 0 }, { ...q, t: LENGTH }])(STOPS.find((q) => q.t === Number(s.valueOf("--hold"))) ?? STOPS[3]) : STOPS).map(stop) });
  if (args.includes("--sound")) await call("add_clip", { document, path: path.join(s.out, "tune.wav"), seconds: 0 });
  await s.save(document, "film.photonz");
  await s.finish(document, "keeper");
}
