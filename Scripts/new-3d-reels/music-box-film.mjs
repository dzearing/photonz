// The film of the music box: what moves when, the light, and the one camera
// move. Read by music-box.mjs.
import path from "node:path";
import { placer, rad, W, H } from "./kit.mjs";
import { COMB, NOTES, LAST, START, STOPPED, LID, WIND, LAST_AT, LENGTH, beatAt, timeOf } from "./music-box-tune.mjs";

const r3 = (v) => +v.toFixed(3);
export async function film({ s, pieces, look, L, AY, AZ, PER_BEAT, LETS_GO, TIP, PIN, TOOTH, toothX, rootZ, X, Z, RIM, TOP, KY, KZ, GY, GZ, FX, FZ }) {
  const { call, log, args } = s;
  const { document, info } = await s.open("box.photonz"), layer = info.layers.find((l) => l.name === "Music box").id;
  await call("trim", { document, clip: layer, toSeconds: LENGTH }).catch(() => {});
  const key = s.key(document, layer), dress = s.dress(key);
  // ---- what it is made of: walnut all through, then each part that differs
  await call("set_model", { document, layer, material: "varnished-wood", pattern: { kind: "rings", species: "walnut", cut: "plain", grain: .02, contrast: 1, relief: .00003, roughness: .34 }, shift: [3, 0] });
  for (const p of pieces) if (look[p.name] !== "wood") await dress(p.name, L[look[p.name]]);
  // ---- moving
  // an even curve sampled, straight between samples: nothing eases at a key
  const sampled = (f, t0, t1, step) => { const k = []; for (let t = t0; t < t1 + 1e-6; t += step) k.push([r3(t), r3(f(t)), "Linear"]); return k; };
  const lidAt = [[0, 0, "Hold"], [LID.opens[0], 0, "cubic-bezier(0.45, 0, 0.2, 1)"], [LID.opens[1], 102, "Hold"], [LID.shuts[0], 102, "cubic-bezier(0.5, 0, 0.7, 0.9)"], [LID.shuts[1], 0, "Hold"], [LENGTH, 0]];
  await key("Lid", "turn", lidAt, { hinge: { from: [1, RIM, -Z], to: [-1, RIM, -Z] } });
  const beats = [[0, beatAt(0), "Hold"], ...sampled(beatAt, START - 1.6 / 1.95 - .3, START - 1.6 / 1.95 + .3, .05), ...sampled(beatAt, timeOf(13), STOPPED, .1), [r3(STOPPED), 20.86, "Hold"]];
  // the last pin lets go after the lid is down
  beats.push([LAST_AT - .12, 20.86, "Ease in"], [LAST_AT, 21.02, "Hold"], [LENGTH, 21.02]);
  const axle = (y, z, dir = -1) => ({ hinge: { from: [-dir, y, z], to: [dir, y, z] } });
  await key("Cylinder", "turn", beats.map(([t, b, c]) => [t, r3(b * PER_BEAT), c]), axle(AY, AZ));
  await key("Pinion", "turn", beats.map(([t, b, c]) => [t, r3(b * PER_BEAT * 4.4), c]), axle(GY, GZ, 1));
  await key("Fan", "turn", beats.map(([t, b, c]) => [t, r3(b * PER_BEAT * 4.4 * 3.2), c]), { hinge: { from: [FX, 0, FZ], to: [FX, 1, FZ] } });
  // three winds of the key, each a half turn that settles back a little on its pawl
  const wound = [[0, 0, "Hold"]]; WIND.forEach((t, i) => wound.push([t, i * 172, "cubic-bezier(0.3, 0, 0.3, 1)"], [t + .42, (i + 1) * 172 + 5, "Ease in out"], [t + .52, (i + 1) * 172, "Hold"]));
  wound.push([START - .9, 516, "Linear"], [r3(STOPPED), 480, "Hold"], [LENGTH, 480]);
  await key("Key", "turn", wound, axle(KY, KZ, 1));
  // each tooth rides up on its pin and is let go on its note
  const lift = (a) => { const y = PIN * Math.sin(rad(a)) + .0085 + TOOTH; return y <= 0 ? 0 : y; };
  for (const [i, name] of COMB.entries()) {
    const length = rootZ(toothX(i)) - TIP, up = (y) => r3(Math.asin(Math.min(.5, y / length)) * 180 / Math.PI), keys = [[0, 0, "Linear"]];
    const from = -Math.asin((.0085 + TOOTH) / PIN) * 180 / Math.PI;
    for (const [b, n] of [...NOTES, LAST]) {
      if (n !== name) continue;
      const last = b === LAST[0], lets = last ? LAST_AT : timeOf(b);
      for (let q = 0; q <= 5; q++) {
        const a = from + (LETS_GO - from) * q / 5, beat = b - (LETS_GO - a) / PER_BEAT;
        const t = last && beat > 20.86 ? LAST_AT - .02 : timeOf(beat);
        if (t > keys.at(-1)[0] + .005) keys.push([r3(Math.min(t, lets - .001)), up(lift(a)), "Linear"]);
      }
      for (const [d, v] of [[.034, -1.6], [.067, 1.1], [.1, -.7], [.15, .35], [.22, 0]]) keys.push([r3(lets + d), v, "Linear"]);
    }
    await key(`Tooth ${i + 1}`, "turn", keys, { hinge: { from: [0, AY, rootZ(toothX(i))], to: [1, AY, rootZ(toothX(i))] } });
  }
  log("keyed");
  // ---- the room: dusk blue, one tall window on the left
  const FRAME = { x: 720, y: 640, width: 480, height: 260 };
  await call("set_layer", { document, layer, ...FRAME, tip: 0, swing: 0 });
  await call("set_light", { document, on: true, kind: "window", angle: 128, altitude: 50, softness: .55, strength: .6, haze: 0, dust: 0, shaftColor: "#78634A", environment: "window room", environmentStrength: 1.75, rim: true, rimAngle: 20, rimAltitude: 35, rimStrength: .35, rimSoftness: .9, rimColor: "#BFD4FF", environmentTurn: 40, floor: "glossy", floorGloss: .72, floorColor: "#1B2A30", floorSweep: .5 });
  await call("set_camera", { document, focalLength: 70, bloom: 4 });
  // ---- the camera
  await call("fly_camera", { document, stops: [{ seconds: 0, layer, fill: .5 }, { seconds: LENGTH, x: W / 2, y: H / 2, z: 0, width: 100, height: 100 }] });
  const flight = (await call("read_document", { document })).json.camera.flight; log(JSON.stringify(flight));
  const [middle, zero] = flight.stops; middle.z -= zero.z;
  const box = { min: [-X - .05, 0, -Z - .05], max: [X + .25, TOP + .0065, Z + .05] };
  const scale = Number(s.valueOf("--scale") ?? 94), at = placer({ box, middle, scale });
  const stop = ({ near, width, ...o }) => near ? { hold: 0, ...o, ...at(near), width: width * scale, height: width * scale * .4, fill: 1 } : { hold: 0, layer, ...o };
  const STOPS = s.args.includes("--calibrate") ? [{ seconds: 0, near: [X, .46, Z], width: 1, tip: 0, swing: 0 }, { seconds: LENGTH, near: [X, .46, Z], width: 1, tip: 0, swing: 0 }] : [
    { seconds: 0, near: [.06, .55, 0], width: 4.6, tip: 13, swing: 25 }, { seconds: 2.4, near: [.06, .62, 0], width: 4.3, tip: 15, swing: 22 },
    { seconds: 5.0, near: [0, 1.30, -.2], width: 5.1, tip: 23, swing: 18 },
    { seconds: 9.4, near: [-.16, .63, .05], width: 1.75, tip: 40, swing: 7 }, { seconds: 13.2, near: [.10, .62, .12], width: 1.05, tip: 37, swing: -12 },
    { seconds: 17.2, near: [toothX(9) + .02, .64, .13], width: .70, tip: 30, swing: -28 }, { seconds: 19.9, near: [toothX(9) + .02, .65, .13], width: .60, tip: 28, swing: -32 },
    { seconds: 24.9, near: [.04, .60, 0], width: 4.5, tip: 13, swing: -25 }, { seconds: LENGTH, near: [.04, .58, 0], width: 4.15, tip: 11.5, swing: -22 },
  ];
  await call("fly_camera", { document, bank: 0, arc: 0, creep: 0, ease: .5, stops: STOPS.map(stop) });
  if (args.includes("--sound")) await call("add_clip", { document, path: path.join(s.out, "tune.wav"), seconds: 0 });
  await s.save(document, "film.photonz");
  await s.finish(document, "the-last-note");
}
