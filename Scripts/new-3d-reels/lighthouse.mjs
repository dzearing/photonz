#!/usr/bin/env node
// "Keeper": a lighthouse on a rock at night. Every bar of the score the lamp
// comes round and crosses the lens, each time nearer, until we are at the rail
// with the one who keeps it. Plan: queue/audits/2026-12-20-new-3d-reels.json.
// One unit is ten metres.
import { studio, build, slab, slabX, slabY, lathe, disc, ring, tube, rad, W, H } from "./kit.mjs";
import path from "node:path";
import { readFileSync, writeFileSync } from "node:fs";

const s = await studio("lighthouse"), { log, call } = s;
export const BAR = 4, LENGTH = 34; // 60 beats a minute, the lamp a half turn a bar
const ROCK = .46, DECK = 2.62, GLASS = [DECK + .13, DECK + .50], GR = .215;
const L = {
  rock: null,
  white: { material: "glossy-plastic", color: "#E6E1D6" }, red: { material: "glossy-plastic", color: "#A81E18" },
  iron: { material: "car-paint", color: "#1C2226", finish: { color: "#1C2226", flake: 0, gloss: .7 } }, brass: { material: "gold" },
  glass: { material: "clear-glass", color: "#F2F7FA" }, prism: { material: "clear-glass", color: "#FFF6DF" },
  lamp: { material: "light", color: "#FFE7B4", finish: { color: "#FFE7B4", brightness: 48, beam: 1 } },
  core: { material: "light", color: "#FFD89A", finish: { color: "#FFD89A", brightness: 8 } },
  warm: { material: "light", color: "#FFB65C", finish: { color: "#FFB65C", brightness: 3.2 } },
  stone: { material: "ceramic", color: "#6E6A63" }, wood: { material: "soft-touch-plastic", color: "#5B3A22" },
  coat: { material: "glossy-plastic", color: "#F2B21B" }, skin: { material: "soft-touch-plastic", color: "#D9A27E" }, dark: { material: "rubber", color: "#20242B" }, beard: { material: "soft-touch-plastic", color: "#E9E6DF" },
  air: { material: "light", color: "#FFE9C0", finish: { color: "#FFE9C0", brightness: .5 } },
};
const pieces = [], look = {};
const add = (name, group, l, steps, extra = {}) => { pieces.push({ name, group, ...(Array.isArray(steps) ? { steps } : steps), ...extra }); look[name] = l; };
let seed = 11; const rnd = () => (seed = (seed * 16807) % 2147483647) / 2147483647;
/** A rock: rings from under the water up to its top, knocked about. */
const rock = (cx, cz, rx, rz, h, rough, m = 14, top = .55) => {
  const lobes = [1, 2, 3, 5].map((k) => [k, rnd() * 6.28, rough * (k < 3 ? .5 : .34) * (.6 + rnd())]);
  return [[-.10, 1.06], [0, 1.02], [.18, .96], [.42, .88], [.68, .80], [.88, .72], [1, top], [1.015, top * .45]].map(([u, w], i) => Array.from({ length: m }, (_, j) => {
    const a = -j * 2 * Math.PI / m, bump = 1 + lobes.reduce((q, [k, p, v]) => q + v * Math.sin(k * a + p + u * 1.7), 0) + (rnd() - .5) * rough * .55 * (i < 7 ? 1 : .2);
    return [cx + rx * w * bump * Math.cos(a), h * u + (i > 1 && i < 6 ? (rnd() - .5) * h * .09 : 0), cz + rz * w * bump * Math.sin(a)];
  }));
};
add("Rock", "Rocks", "rock", { rings: rock(0, 0, 1.02, .86, ROCK, .16, 16, .62), levels: [2, 3] });
for (const [i, [x, z, rx, rz, h]] of [[-1.28, .35, .34, .27, .22], [1.18, .42, .30, .24, .17], [1.46, -.12, .18, .16, .10], [-.95, .86, .20, .17, .10], [.62, .93, .24, .16, .12]].entries()) add(`Rock ${i + 2}`, "Rocks", "rock", { rings: rock(x, z, rx, rz, h, .24, 12, .5), levels: [1, 2] });
// ---- the tower: a slow taper in five bands of paint
const rAt = (y) => { const u = (y - ROCK) / (DECK - ROCK); return .40 - .155 * u + .05 * (1 - u) ** 4; };
const bands = [ROCK - .06, .92, 1.30, 1.68, 2.06, DECK - .12];
for (let i = 0; i < 5; i++) {
  const y = (u) => bands[i] + (bands[i + 1] - bands[i]) * u, side = [0, .25, .5, .75, 1].map((u) => [rAt(y(u)), y(u)]);
  add(`Tower band ${i + 1}`, "Tower", i % 2 ? "red" : "white", lathe([[.12, y(0)], ...side, [.12, y(1)]]));
}
add("Plinth", "Tower", "stone", lathe([[.1, ROCK - .10], [.56, ROCK - .10], [.56, ROCK + .02], [.50, ROCK + .06], [.1, ROCK + .06]]));
add("Cornice", "Tower", "white", lathe([[.12, DECK - .12], [.245, DECK - .12], { curve: [[.26, DECK - .06], [.33, DECK - .05], [.40, DECK - .025]] }, [.40, DECK], [.12, DECK]]));
const win = (n, y, a) => {
  const r = rAt(y) - .02, at = (u, v, d) => { const c = rad(a); return [Math.sin(c) * (r + d) + Math.cos(c) * u, y + v, Math.cos(c) * (r + d) - Math.sin(c) * u]; };
  const arch = (w, h, d) => [[-w, -h], [w, -h], ...Array.from({ length: 9 }, (_, i) => { const t = i * Math.PI / 8; return [w * Math.cos(t), h * .45 + w * Math.sin(t)]; })].map(([u, v]) => at(u, v, d));
  add(`Window frame ${n}`, "Tower", "stone", [{ draw: "polygon", on: "air", points: arch(.047, .075, .0) }, { pushPull: "last", distance: .036 }]);
  add(`Window ${n}`, "Tower", "warm", [{ draw: "polygon", on: "air", points: arch(.033, .06, .030) }, { pushPull: "last", distance: .010 }]);
  add(`Window bars ${n}`, "Tower", "iron", [...[[-.0035, -.06, .0035, .085], [-.033, .005, .033, .012]].flatMap(([u0, v0, u1, v1]) => [{ draw: "polygon", on: "air", points: [at(u0, v0, .038), at(u1, v0, .038), at(u1, v1, .038), at(u0, v1, .038)] }, { pushPull: "last", distance: .006 }])]);
};
win(1, 1.10, 14); win(2, 1.55, -22); win(3, 2.05, 10);
// the door, with a lamp over it and steps down the rock
const DZ = rAt(.62);
add("Door frame", "Tower", "stone", slab([[-.085, ROCK + .05], [.085, ROCK + .05], [.085, .70], [.05, .745], [0, .76], [-.05, .745], [-.085, .70]], DZ - .06, DZ + .035));
add("Door", "Tower", "wood", slab([[-.058, ROCK + .06], [.058, ROCK + .06], [.058, .69], [.03, .722], [0, .73], [-.03, .722], [-.058, .69]], DZ + .02, DZ + .042));
add("Door lamp", "Tower", "warm", [...disc(.020, .795, .835, [0, 0, DZ + .05], "y", .006)]);
add("Door lamp cap", "Tower", "iron", lathe([[0, .835], [.034, .835], [.012, .86], [0, .862]], [0, 0, DZ + .05]));
// one flight, cut from a single outline so no tread runs into the next
const TREADS = 8, tread = (i) => [[.50 + .062 * i, ROCK + .05 - .052 * i], [.50 + .062 * (i + 1), ROCK + .05 - .052 * i]];
add("Steps", "Rocks", "stone", slabX([[.50, ROCK + .05 - .052 * TREADS], [.50, ROCK + .05], ...Array.from({ length: TREADS }, (_, i) => tread(i)).flat().slice(1), [.50 + .062 * TREADS, ROCK + .05 - .052 * TREADS]].reverse(), -.10, .10));
// ---- the gallery
add("Gallery", "Gallery", "iron", lathe([[.1, DECK], [.455, DECK], [.465, DECK + .012], [.455, DECK + .024], [.1, DECK + .024]]));
const FLOOR = DECK + .024, RR = .44;
add("Rail posts", "Gallery", "iron", Array.from({ length: 20 }, (_, i) => { const a = (i + .5) * Math.PI / 10; return tube([[RR * Math.sin(a), FLOOR, RR * Math.cos(a)], [RR * Math.sin(a), FLOOR + .125, RR * Math.cos(a)]], .0042); }).flat());
for (const [i, [y, r]] of [[FLOOR + .125, .0065], [FLOOR + .085, .0032], [FLOOR + .045, .0032]].entries()) add(`Rail ${i + 1}`, "Gallery", "iron", lathe(Array.from({ length: 10 }, (_, k) => { const a = k * Math.PI / 5; return [RR + r * Math.cos(a), y + r * Math.sin(a)]; })));
// ---- the lantern room
add("Lantern wall", "Lantern", "white", lathe([[.14, FLOOR], [GR + .015, FLOOR], [GR + .015, GLASS[0] - .012], [GR + .022, GLASS[0]], [.14, GLASS[0]]]));
const N = 10, pane = (r, i) => { const a = (i + .5) * 2 * Math.PI / N; return [r * Math.sin(a), r * Math.cos(a)]; };
add("Panes", "Lantern", "glass", Array.from({ length: N }, (_, i) => { const a = pane(GR, i), b = pane(GR, i + 1), c = pane(GR - .005, i + 1), d = pane(GR - .005, i); return slabY([a, b, c, d], GLASS[0], GLASS[1]); }).flat());
add("Glazing bars", "Lantern", "iron", [...Array.from({ length: N }, (_, i) => { const [x, z] = pane(GR, i); return tube([[x, GLASS[0], z], [x, GLASS[1], z]], .0055); }).flat()]);
add("Glazing ring", "Lantern", "iron", lathe([[GR - .012, GLASS[1] - .01], [GR + .012, GLASS[1] - .01], [GR + .012, GLASS[1] + .004], [GR - .012, GLASS[1] + .004]]));
add("Roof", "Lantern", "red", lathe([[0, GLASS[1]], [GR + .035, GLASS[1]], [GR + .04, GLASS[1] + .014], { curve: [[GR - .01, GLASS[1] + .05], [.14, GLASS[1] + .15], [.035, GLASS[1] + .185]] }, [0, GLASS[1] + .19]]));
add("Vent", "Lantern", "iron", lathe([[0, GLASS[1] + .18], [.03, GLASS[1] + .18], [.03, GLASS[1] + .20], { curve: [[.05, GLASS[1] + .215], [.05, GLASS[1] + .25], [.004, GLASS[1] + .262]] }, [0, GLASS[1] + .262]]));
add("Rod", "Lantern", "iron", tube([[0, GLASS[1] + .255, 0], [0, GLASS[1] + .40, 0]], .0035));
// ---- the optic, turning: two bull's eyes back to back, rings of prism above and below
const OY = (GLASS[0] + GLASS[1]) / 2, OR = .105;
add("Optic table", "Optic", "brass", disc(.10, GLASS[0] - .02, GLASS[0] + .035, [0, 0, 0], "y", .008));
add("Optic lamp", "Optic", "core", disc(.02, OY - .05, OY + .05, [0, 0, 0], "y", .008));
for (const [i, k] of [1, -1].entries()) {
  const lo = k > 0 ? OR : -OR - .016, hi = lo + .016, dome = (r) => k > 0 ? [[0, lo], [r, lo], [r * .72, hi - .004], [r * .3, hi], [0, hi]] : [[0, lo], [r * .3, lo], [r * .72, lo + .004], [r, hi], [0, hi]];
  add(`Bull's eye ${i + 1}`, "Optic", "prism", [...lathe(dome(.026), [0, OY, 0], "z"), ...[.030, .050].flatMap((r) => ring(r, r + .016, lo, hi, [0, OY, 0], "z", .004))]);
  add(`Lamp face ${i + 1}`, "Optic", "lamp", disc(.052, Math.min(k * .085, k * .094), Math.max(k * .085, k * .094), [0, OY, 0], "z"));
}
for (let q = 0; q < 4; q++) for (const u of [1, -1]) add(`Prism ${q + 1} ${u > 0 ? "up" : "down"}`, "Optic", "prism", lathe([[OR - .022 - q * .012, OY + u * (.080 + q * .022) - .008], [OR - q * .012, OY + u * (.080 + q * .022)], [OR - .022 - q * .012, OY + u * (.080 + q * .022) + .008]]));
add("Optic frame", "Optic", "brass", [0, 1, 2, 3].flatMap((i) => { const a = Math.PI / 4 + i * Math.PI / 2; return tube([[.112 * Math.sin(a), GLASS[0] + .03, .112 * Math.cos(a)], [.112 * Math.sin(a), GLASS[1] - .05, .112 * Math.cos(a)]], .004); }));
// the light in the mist: long thin cones, hardly there, one inside another
for (const [q, [r0, r1, len]] of [[.044, .34, 12], [.040, .95, 12]].entries()) add(`Air ${q + 1}`, "Optic", "air", [1, -1].flatMap((k) => lathe([[0, .24 * k], [r0, .24 * k], [r1, len * k], [0, len * k]], [0, OY, 0], "z")));
// ---- the keeper, in a yellow coat, at the rail
const KX = .255, KZ = .275, KB = FLOOR, G = "Keeper", c = [KX, KB, KZ];
add("Boots", G, "dark", [-.016, .016].flatMap((x) => [...lathe([[0, 0], [.013, 0], [.013, .012], [.011, .05], [0, .05]], [KX + x, KB, KZ]), ...lathe([[0, 0], [.011, 0], [.010, .009], [0, .012]], [KX + x, KB, KZ + .013])]));
add("Coat", G, "coat", lathe([[0, .036], [.040, .036], { curve: [[.036, .07], [.029, .095], [.027, .125]] }, { curve: [[.027, .142], [.020, .15], [.012, .152]] }, [0, .153]], c));
add("Buttons", G, "dark", [.062, .086, .110].flatMap((y, i) => disc(.0032, KZ + [.036, .032, .0295][i], KZ + [.0395, .0355, .033][i], [KX, KB + y, 0], "z")));
add("Head", G, "skin", lathe([[0, .146], [.010, .147], [.019, .154], [.0235, .166], [.0235, .180], [.018, .194], [.010, .200], [0, .201]], c));
add("Eyes", G, "dark", [-.0085, .0085].flatMap((x) => disc(.0026, KZ + .0205, KZ + .0238, [KX + x, KB + .1775, 0], "z")));
add("Nose", G, "skin", disc(.0042, KZ + .020, KZ + .0285, [KX, KB + .170, 0], "z", .0015));
add("Beard", G, "beard", lathe([[0, .138], { curve: [[.016, .139], [.0255, .150], [.0255, .1655]] }, [.018, .1655], [0, .150]], [KX, KB, KZ + .0035]));
add("Hat", G, "coat", lathe([[0, .190], [.038, .1845], [.039, .1875], [.0262, .194], { curve: [[.025, .210], [.013, .217], [.001, .217]] }], c));
add("Arm left", "Keeper left arm", "coat", tube([[KX - .022, KB + .137, KZ], [KX - .042, KB + .112, KZ + .010], [KX - .036, KB + .098, KZ + .062]], .0088));
add("Hand left", "Keeper left arm", "skin", disc(.009, -.008, .008, [KX - .035, KB + .099, KZ + .070], "y", .004));
add("Arm right", "Keeper right arm", "coat", tube([[KX + .018, KB + .130, KZ], [KX + .036, KB + .064, KZ + .004]], .0092)); // straight from the shoulder, so it waves without a wrong elbow
add("Hand right", "Keeper right arm", "skin", disc(.009, -.008, .008, [KX + .038, KB + .056, KZ + .0045], "y", .004));

if (s.mode === "build") {
  const document = (await call("new_video", { width: W, height: H, seconds: LENGTH })).json.video.id;
  const made = await build({ photonz: s.photonz, document, name: "Lighthouse", frame: { x: 600, y: 480, width: 700, height: 400 }, pieces, seconds: LENGTH, log });
  writeFileSync(path.join(s.out, "parts.json"), JSON.stringify(made, null, 1));
  await s.save(document, "lighthouse.photonz");
  await call("set_light", { document, setup: "studio" });
  await call("set_layer", { document, layer: made.layer, x: 560, y: 300, width: 800, height: 700 });
  await s.shoot(document, 1, "built");
}
if (s.mode === "film") await (await import("./lighthouse-film.mjs")).film({ s, pieces, look, L, OY, FLOOR, DECK, GLASS, KX, KZ, KB, BAR, LENGTH, parts: JSON.parse(readFileSync(path.join(s.out, "parts.json"))).parts });
s.photonz.close();
