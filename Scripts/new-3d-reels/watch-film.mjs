// The watch's film: six shots, each its own light, cut on the score. Read by
// watch.mjs: `film <folder> --shot crown --frames 1` looks at one, `--shots
// final` exports them all, and watch-edit.mjs cuts them together.
import { readFileSync } from "node:fs";
import path from "node:path";
import { placer, W, H } from "./kit.mjs";
const r3 = (v) => +v.toFixed(3);
const TIME = { hour: 10 / 12 + 9.4 / 720, minute: 9.4 / 60 };
const LUME = { day: "#CFE0D6", night: "#3DF0C0" };
/** Each shot is taken this much long at both ends and cut inside it, so the
 *  camera is already moving when it starts and still is when it goes. */
export const PAD = .5;
/** Each shot: how long, where the camera goes ([x, y, z] in the watch, how
 *  wide a view, tip and swing), its light, and what moves. */
export const SHOTS = {
  crown: { seconds: 4, from: { near: [2.25, -.02, 0], width: 1.9, tip: 10, swing: 52 }, to: { near: [2.15, -.02, 0], width: 1.65, tip: 7, swing: 44 }, light: { env: .55, turn: 20, rim: .5 }, crown: true },
  bezel: { seconds: 4, from: { near: [-.95, 1.55, .5], width: 1.75, tip: 34, swing: -26 }, to: { near: [-.55, 1.68, .5], width: 1.6, tip: 31, swing: -14 }, light: { env: .46, turn: 70, rim: .5 }, clicks: [0, .5, 1, 1.5, 2, 2.5, 3, 3.5] },
  glass: { seconds: 4, from: { near: [.35, .30, .3], width: 2.5, tip: 26, swing: 34 }, to: { near: [.10, .42, .3], width: 2.1, tip: 22, swing: 20 }, light: { env: .62, turn: -60, rim: .5 }, second: .055 },
  twelve: { seconds: 3, from: { near: [.06, 1.06, .2], width: 1.35, tip: 24, swing: -22 }, to: { near: [.02, 1.10, .2], width: 1.2, tip: 20, swing: -12 }, light: { env: .5, turn: 10, rim: .5 }, second: .972 },
  lume: { seconds: 5, from: { near: [.05, .10, .2], width: 3.5, tip: 8, swing: -16 }, to: { near: [0, .05, .2], width: 3.1, tip: 5, swing: -7 }, light: { env: .20, turn: 30, rim: .3, out: [.35, 1.5] }, lume: [.35, 1.7], second: .30 },
  whole: { seconds: 17, from: { near: [0, .05, 0], width: 5.6, tip: 5, swing: 6 }, mid: [7.6, { near: [-1.75, -.02, -1], width: 11.6, tip: 7, swing: -8 }], to: { near: [-1.85, -.10, -1.2], width: 12.4, tip: 8, swing: -15 }, light: { env: .8, turn: 20, rim: .6 }, lume: "lit", second: .42, friend: true },
};
const FRIEND = JSON.parse(readFileSync(new URL("./watch-friend.json", import.meta.url)));
/** The fish comes out of the dark, stops short, looks, and answers the tick. */
async function swim({ key, FISH, T, dress, friend, look, L }) {
  for (const p of friend) await dress(p.name, L[look[p.name]]);
  const to = ([x, y, z]) => [r3(x - FISH[0]), r3(y - FISH[1]), r3(z - FISH[2])], HOME = [-4.15, .75, 1.5], IN = 3, STOP = 6.2;
  const path = [[0, to([-10.5, -1.1, 2.4]), "Hold"], [IN, to([-10.5, -1.1, 2.4]), "cubic-bezier(0.15, 0.55, 0.3, 1)"], [STOP, to(HOME), "Auto Bezier"]];
  for (let t = STOP + 1, i = 0; t < T; t += 1, i++) path.push([t, to([HOME[0] + .10 * Math.min(i, 5), HOME[1] + (i % 2 ? .10 : -.06), HOME[2]]), "Auto Bezier"]);
  for (const g of ["Fish", "Fish tail", "Fish near fin", "Fish far fin"]) await key(g, "move", path);
  // strokes a second: quick coming in, idling once it has stopped
  const wave = (from, rate, size, until) => { const k = []; for (let t = from, i = 0; t < until; t += 1 / rate(t) / 2, i++) k.push([r3(t), r3((i % 2 ? -1 : 1) * size(t)), "Ease in out"]); return k; };
  const quick = (t) => t < STOP - 1 ? 1 : Math.max(0, 1 - (t - STOP + 1) / 1.4), [x, , z] = FISH, fin = x - .17;
  await key("Fish tail", "turn", [[0, 0, "Hold"], ...wave(IN, (t) => 1 + 2.4 * quick(t), (t) => 13 + 17 * quick(t), T)], { hinge: { from: [x - .95, -1, z], to: [x - .95, 1, z] } });
  for (const [g, k] of [["Fish near fin", 1], ["Fish far fin", -1]]) await key(g, "turn", [[0, 0, "Hold"], ...wave(IN, () => 1, () => 13, T).map(([t, v, c]) => [t, r3(k * (26 + v)), c])], { hinge: { from: [fin, -1, z + k * .8], to: [fin, 1, z + k * .8] } });
  const OFF = "#12302A", ON = "#8CFFE2", glow = [[0, OFF, "Hold"]];
  for (const [t] of FRIEND.notes) glow.push([r3(t - .04), OFF, "Ease out"], [r3(t + .05), ON, "Ease in out"], [r3(t + .42), OFF, "Hold"]);
  glow.push([16, OFF, "Ease in out"], [16.6, ON]);
  await key("Lure", "color", glow);
}
export async function film({ s, friend, FISH, pieces, look, L, LENGTH, parts }) {
  const { call, log, args } = s, O = [0, 0, 0], UP = { hinge: { from: O, to: [0, 0, 1] } };
  const box = { min: [9, 9, 9], max: [-9, -9, -9] };
  for (const p of Object.values(parts)) for (let i = 0; i < 3; i++) { box.min[i] = Math.min(box.min[i], p.bounds.min[i]); box.max[i] = Math.max(box.max[i], p.bounds.max[i]); }
  const shoot = async (name) => {
    const shot = SHOTS[name], T = shot.seconds + 2 * PAD;
    const { document, info } = await s.open(shot.friend ? "watch-friend.photonz" : "watch.photonz"), layer = info.layers.find((l) => l.name === "Watch").id;
    const put = s.key(document, layer), key = (part, property, keys, extra) => put(part, property, keys.map(([t, ...k], i) => [i || t > 0 ? r3(t + PAD) : 0, ...k]), extra), dress = s.dress(key);
    await call("trim", { document, clip: layer, toSeconds: T });
    await call("set_model", { document, layer, material: "polished-steel" });
    for (const p of pieces) if (L[look[p.name]]) await dress(p.name, L[look[p.name]]);
    // ---- the hands: second hand sweeping, even
    const sec = shot.second ?? .56;
    await key("Hour", "turn", [[0, r3(-TIME.hour * 360)]], UP); await key("Minute", "turn", [[0, r3(-TIME.minute * 360)]], UP);
    await key("Second", "turn", [[0, r3(-sec * 360), "Linear"], [T - PAD, r3(-(sec + T / 60) * 360)]], UP);
    if (shot.crown) {
      const X = { hinge: { from: [0, 0, -.15], to: [1, 0, -.15] } };
      await key("Crown", "turn", [[0, 520, "cubic-bezier(0.3, 0, 0.35, 1)"], [3.1, 0, "Hold"], [T - PAD, 0]], X);
      await key("Crown", "move", [[0, [.30, 0, 0], "cubic-bezier(0.3, 0, 0.35, 1)"], [3.1, [0, 0, 0], "Hold"], [T - PAD, [0, 0, 0]]]);
    }
    if (shot.clicks) { // one notch a beat, quick, with the spring's small give after it
      const k = [[0, 48, "Hold"]]; shot.clicks.forEach((t, i) => { const a = 48 - i * 6; if (t > 0) k.push([t, a, "Ease out"]); else k[0] = [0, a, "Ease out"]; k.push([t + .07, a - 6.9, "Ease in out"], [t + .14, a - 6, "Hold"]); });
      await key("Bezel", "turn", k, UP);
    }
    for (const p of pieces.filter((q) => look[q.name] === "lume")) {
      // once the fish has blinked, the dial blinks back
      if (shot.friend) await key(p.name, "color", [[0, LUME.night, "Hold"], ...FRIEND.answers.flatMap((t) => [[r3(t - .04), LUME.night, "Ease out"], [r3(t + .05), "#86FFE0", "Ease in out"], [r3(t + .42), LUME.night, "Hold"]])]);
      else if (shot.lume === "lit") await key(p.name, "color", [[0, LUME.night]]);
      else if (shot.lume) await key(p.name, "color", [[0, "#8FA79B", "Hold"], [shot.lume[0], "#8FA79B", "Ease in out"], [shot.lume[1], LUME.night]]);
      await key(p.name, "material", [[0, "light"]], { finish: { color: LUME.night, brightness: shot.lume ? 2.1 : .35 } });
    }
    if (shot.friend) await swim({ key, FISH, T: T - PAD, dress, friend, look, L });
    // ---- light
    const FRAME = { x: 560, y: 190, width: 800, height: 700 }, l = shot.light;
    await call("set_layer", { document, layer, ...FRAME, tip: 0, swing: 0 });
    await call("set_light", { document, setup: "studio", strength: .25, shaftColor: "#5C7F96", environmentStrength: l.env, environmentTurn: l.turn, rim: true, rimAngle: 25, rimAltitude: 30, rimStrength: l.rim, rimSoftness: .8, rimColor: "#9BD8FF", haze: 0, dust: 0, floor: "glossy", floorGloss: .8, floorColor: "#05090C", ...(l.shimmer ? { shimmer: l.shimmer } : {}) });
    await call("set_camera", { document, focalLength: 70, bloom: 7, ...(shot.camera ?? {}) });
    await call("fly_camera", { document, stops: [{ seconds: 0, layer, fill: .5 }, { seconds: T, x: W / 2, y: H / 2, z: 0, width: 100, height: 100 }] });
    const [middle, zero] = (await call("read_document", { document })).json.camera.flight.stops; middle.z -= zero.z;
    const scale = Number(s.valueOf("--scale") ?? 63.4), place = placer({ box, middle, scale });
    const stop = ({ near, width, ...o }, seconds) => ({ seconds, hold: 0, ...place(near), width: width * scale, height: width * scale * .4, fill: 1, ...o });
    const flat = { near: [0, 0, .4], width: 6, tip: 0, swing: 0 };
    await call("fly_camera", { document, bank: 0, arc: 0, creep: 0, ease: .1, stops: args.includes("--calibrate") ? [stop(flat, 0), stop(flat, T)] : [stop(shot.from, 0), ...(shot.mid ? [stop(shot.mid[1], shot.mid[0])] : []), stop(shot.to, T)] });
    for (const t of s.valueOf("--frames")?.split(",").map(Number) ?? []) log(`${name} ${t}: ${await s.shoot(document, Math.min(t + PAD, T - .05), `${name}-${t}`, Number(s.valueOf("--size") ?? 960))} ms`);
    const kind = s.valueOf("--shots"); if (!kind) return;
    const t0 = Date.now();
    await call("export", { document, format: "mp4", path: path.join(s.out, `shot-${name}${kind === "draft" ? "-draft" : ""}.mp4`), ...(kind === "draft" ? { draft: true, size: "720p" } : { size: "1080p", quality: "high" }) }, 10_800_000);
    log(`${name} exported in ${Math.round((Date.now() - t0) / 1000)} s`);
  };
  for (const name of s.valueOf("--shot")?.split(",") ?? Object.keys(SHOTS)) await shoot(name);
}
