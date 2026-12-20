#!/usr/bin/env node
// "Night shift": the shop is shut, the tin robot on the shelf has a birthday
// and nobody to tell. One locked-off shot, no words. Plan:
// queue/audits/2026-12-20-new-3d-reels.json. One unit is ten centimetres.
import { studio, build, box, slab, slabX, lathe, disc, ring, tube, gear, rad, W, H } from "./kit.mjs";
import path from "node:path";
import { readFileSync, writeFileSync } from "node:fs";

const s = await studio("robot"), { log, call } = s;
export const LENGTH = 34;
const car = (color, gloss = .8, flake = 0) => ({ material: "car-paint", finish: { color, flake, gloss } });
const lamp = (color, brightness, beam = 0) => ({ material: "light", color, finish: { color, brightness, beam } });
const L = {
  wood: null, tin: car("#2F8F8A", .78, .12), cream: car("#EFE3C8", .7), red: car("#C8321F", .82), dark: car("#15191B", .45), chrome: { material: "chrome" }, brass: { material: "anodized-aluminum", color: "#C9922E" },
  inside: car("#8E2A1C", .35), glass: { material: "clear-glass" }, eye: lamp("#FFE9B8", 9, .55), red1: lamp("#FF4B32", 5), amber: lamp("#FFB02E", 5), green: lamp("#49E07B", 5), flame: lamp("#FFC25A", 16, 0),
  cake: { material: "soft-touch-plastic", color: "#8A5230" }, paper: { material: "paper", color: "#F3C9D3" }, icing: { material: "glossy-plastic", color: "#FFF3EC" }, candle: { material: "glossy-plastic", color: "#7CC7E8" },
  cloth1: { material: "fabric", color: "#3C4250" }, cloth2: { material: "fabric", color: "#7A3A34" }, cloth3: { material: "fabric", color: "#8F7B4A" }, cloth4: { material: "fabric", color: "#4A5A44" }, page: { material: "paper", color: "#EADFC8" },
  m1: car("#2E7BD6", .95), m2: car("#E0682E", .95), m3: car("#E8C53A", .95), rubber: { material: "rubber", color: "#1B1D1F" },
};
const pieces = [], look = {};
const add = (name, group, l, steps, arrange) => { pieces.push({ name, group, steps, ...(arrange ? { arrange } : {}) }); look[name] = l; };
const O = [0, 0, 0];
/** A rounded rectangle, anticlockwise: corners of radius r. */
const rr = (x0, y0, x1, y1, r, n = 5) => [[x1 - r, y0 + r, -90], [x1 - r, y1 - r, 0], [x0 + r, y1 - r, 90], [x0 + r, y0 + r, 180]].flatMap(([x, y, a]) => Array.from({ length: n + 1 }, (_, i) => { const q = rad(a + 90 * i / n); return [x + r * Math.cos(q), y + r * Math.sin(q)]; }));
const plate = (x0, y0, x1, y1, r, z0, z1, soft) => [...slab(rr(x0, y0, x1, y1, r), z0, z1), ...(soft ? [{ soften: "all", size: soft }] : [])];
const rivets = (pts, z, r = .018) => pts.flatMap(([x, y]) => disc(r, z, z + .014, [x, y, 0], "z", .006));

// ---- legs and feet
const HIP = .62, BODY = [HIP, 2.12], BW = .74, BD = .46;
for (const [i, x] of [-.36, .36].entries()) {
  add(`Foot ${i + 1}`, "Legs", "red", plate(x - .25, 0, x + .25, .24, .08, -.34, .48, .035));
  add(`Leg ${i + 1}`, "Legs", "chrome", [0, 1, 2, 3].flatMap((k) => lathe([[.06, .25 + k * .093], [.145, .25 + k * .093], [.165, .27 + k * .093], [.165, .315 + k * .093], [.145, .335 + k * .093], [.06, .335 + k * .093]], [x, 0, 0])));
}
// ---- the body: a tin box with a room in it
const DOOR = [-.44, .80, .44, 1.52];
add("Body back", "Body", "tin", plate(-BW, BODY[0], BW, BODY[1], .10, -BD, -.12));
{ const [a, b, c, d] = DOOR, side = (k) => { const p = [[0, BODY[0]], [k * (BW - .1), BODY[0]], ...Array.from({ length: 5 }, (_, i) => { const q = rad(-90 + 90 * (i + 1) / 5); return [k * (BW - .1 + .1 * Math.cos(q)), BODY[0] + .1 + .1 * Math.sin(q)]; }), ...Array.from({ length: 6 }, (_, i) => { const q = rad(90 * i / 5); return [k * (BW - .1 + .1 * Math.cos(q)), BODY[1] - .1 + .1 * Math.sin(q)]; }), [0, BODY[1]], [0, d], [k * c, d], [k * c, b], [0, b]]; return p; };
  add("Body right", "Body", "tin", slab(side(1), -.12, BD)); add("Body left", "Body", "tin", slab(side(-1), -.12, BD));
  add("Room", "Body", "inside", slab([[a - .02, b - .02], [c + .02, b - .02], [c + .02, d + .02], [a - .02, d + .02]], -.14, -.112));
  const rim = (k) => { const g = .035; return slab([[0, b - g], [k * (c + g), b - g], [k * (c + g), d + g], [0, d + g], [0, d], [k * c, d], [k * c, b], [0, b]], BD, BD + .016); };
  add("Door frame right", "Body", "chrome", rim(1)); add("Door frame left", "Body", "chrome", rim(-1));
  add("Door", "Door", "cream", [...slab(rr(a + .012, b + .012, c - .012, d - .012, .05), BD - .035, BD + .012)]);
  add("Door star", "Door", "red", slab(Array.from({ length: 10 }, (_, i) => { const q = rad(90 + 36 * i), r = i % 2 ? .085 : .21; return [r * Math.cos(q), (b + d) / 2 + r * Math.sin(q)]; }), BD + .011, BD + .026));
  add("Door rivets", "Door", "chrome", rivets([[a + .07, b + .07], [a + .07, d - .07], [c - .07, b + .07], [c - .07, d - .07]], BD + .011));
  add("Door knob", "Door", "chrome", [...disc(.022, BD + .01, BD + .05, [c - .09, (b + d) / 2, 0], "z"), ...disc(.045, BD + .05, BD + .09, [c - .09, (b + d) / 2, 0], "z", .012)]);
  add("Hinges", "Body", "chrome", [b + .14, d - .14].flatMap((y) => disc(.024, y - .06, y + .06, [a - .012, 0, BD + .012], "y", .006)));
}
add("Body rivets", "Body", "chrome", rivets([-.64, .64].flatMap((x) => [.74, 1.10, 1.46, 1.99].map((y) => [x, y])), BD - .001));
// a row of things to look at: a pressure gauge under glass, and three lamps
const GA = [-.40, 1.80];
add("Gauge rim", "Body", "brass", ring(.135, .175, BD - .002, BD + .05, [...GA, 0], "z", .01));
add("Gauge face", "Body", "cream", disc(.136, BD - .002, BD + .008, [...GA, 0], "z"));
add("Gauge marks", "Body", "dark", Array.from({ length: 7 }, (_, i) => { const q = rad(210 - 40 * i), c = Math.cos(q), n = Math.sin(q), w = .006; return slab([[GA[0] + .085 * c + w * n, GA[1] + .085 * n - w * c], [GA[0] + .12 * c + w * n, GA[1] + .12 * n - w * c], [GA[0] + .12 * c - w * n, GA[1] + .12 * n + w * c], [GA[0] + .085 * c - w * n, GA[1] + .085 * n + w * c]], BD + .008, BD + .012); }).flat());
add("Needle", "Needle", "red", [...slab([[GA[0] - .011, GA[1] - .03], [GA[0] + .011, GA[1] - .03], [GA[0] + .003, GA[1] + .10], [GA[0] - .003, GA[1] + .10]], BD + .016, BD + .022), ...disc(.018, BD + .022, BD + .030, [...GA, 0], "z")]);
add("Gauge glass", "Body", "glass", lathe([[0, BD + .038], [.134, BD + .036], [.134, BD + .046], { curve: [[.12, BD + .058], [.06, BD + .066], [.001, BD + .067]] }], [...GA, 0], "z"));
for (const [i, [x, l]] of [[.06, "red1"], [.30, "amber"], [.54, "green"]].entries()) { add(`Button rim ${i + 1}`, "Body", "chrome", ring(.058, .082, BD - .002, BD + .03, [x, 1.80, 0], "z", .008)); add(`Button ${i + 1}`, "Body", l, disc(.057, BD - .002, BD + .04, [x, 1.80, 0], "z", .016)); }
// ---- arms, each turning at its shoulder, with claws
for (const [i, k] of [-1, 1].entries()) {
  const G = `Arm ${i + 1}`, X = k * 1.0, SY = 1.86;
  add(`Shoulder ${i + 1}`, G, "chrome", disc(.15, Math.min(k * .74, k * .86), Math.max(k * .74, k * .86), [0, SY, 0], "x", .02));
  add(`Upper arm ${i + 1}`, G, "tin", [...disc(.165, Math.min(k * .86, k * 1.10), Math.max(k * .86, k * 1.10), [0, SY, 0], "x", .03), ...slabX([[-.09, SY - .13], [.09, SY - .13], [.075, 1.36], [-.075, 1.36]], Math.min(k * .905, k * 1.055), Math.max(k * .905, k * 1.055))]);
  add(`Forearm ${i + 1}`, G, "chrome", [0, 1, 2, 3].flatMap((q) => lathe([[.03, 1.275 - q * .075], [.07, 1.275 - q * .075], [.088, 1.292 - q * .075], [.088, 1.325 - q * .075], [.07, 1.342 - q * .075], [.03, 1.342 - q * .075]], [k * .98, 0, 0])));
  add(`Cuff ${i + 1}`, G, "red", lathe([[0, .94], [.10, .94], [.125, .97], [.125, 1.02], [.10, 1.045], [0, 1.045]], [k * .98, 0, 0]));
  add(`Claw ${i + 1}`, G, "chrome", [1, -1].flatMap((z) => tube([[k * .98, .955, z * .045], [k * .98, .87, z * .115], [k * .98, .77, z * .10], [k * .98, .71, z * .035]], .024)));
}
// ---- the head, which turns on its neck and nods in its collar
const HB = 2.30, HT = 3.02, HW = .56, HD = .44;
add("Neck", "Body", "chrome", [0, 1].flatMap((q) => lathe([[.06, 2.12 + q * .085], [.16, 2.12 + q * .085], [.185, 2.14 + q * .085], [.185, 2.185 + q * .085], [.16, 2.204 + q * .085], [.06, 2.204 + q * .085]])));
add("Skull", "Skull", "tin", plate(-HW, HB, HW, HT, .12, -HD, HD, .03));
add("Face", "Skull", "cream", plate(-HW + .08, HB + .08, HW - .08, HT - .08, .07, HD - .01, HD + .018));
for (const [i, x] of [-.215, .215].entries()) {
  add(`Eye rim ${i + 1}`, "Skull", "chrome", ring(.112, .152, HD + .01, HD + .10, [x, 2.76, 0], "z", .012));
  add(`Eye ${i + 1}`, "Skull", "eye", disc(.112, HD + .012, HD + .06, [x, 2.76, 0], "z", .02));
  add(`Ear ${i + 1}`, "Skull", "red", disc(.13, Math.min(Math.sign(x) * HW, Math.sign(x) * (HW + .09)), Math.max(Math.sign(x) * HW, Math.sign(x) * (HW + .09)), [0, 2.68, 0], "x", .02));
}
add("Mouth", "Skull", "dark", plate(-.25, 2.42, .25, 2.53, .03, HD + .012, HD + .024));
add("Teeth", "Skull", "chrome", Array.from({ length: 7 }, (_, i) => slab([[-.213 + i * .066, 2.428], [-.183 + i * .066, 2.428], [-.183 + i * .066, 2.522], [-.213 + i * .066, 2.522]], HD + .024, HD + .038)).flat());
add("Antenna", "Skull", "chrome", [...lathe([[0, HT - .01], [.09, HT - .01], [.07, HT + .05], [0, HT + .06]]), ...tube([[0, HT + .05, 0], [0, HT + .30, 0]], .014)]);
add("Antenna lamp", "Skull", "red1", lathe([[.002, HT + .29], { curve: [[.035, HT + .29], [.062, HT + .32], [.062, HT + .352]] }, { curve: [[.062, HT + .385], [.035, HT + .414], [.002, HT + .414]] }]), [{ do: "group", part: ["Skull"], name: "Head" }]);
// ---- what is in the room: a small cake with one candle
const CK = [0, DOOR[1] + .002, .14];
add("Cake case", "Cake", "paper", slabYgear(CK));
add("Sponge", "Cake", "cake", lathe([[0, .16], [.165, .16], [.175, .20], [0, .22]], CK));
add("Icing", "Cake", "icing", [...lathe([[0, .195], [.185, .195], { curve: [[.20, .24], [.155, .27], [.13, .27]] }, [0, .27]], CK), ...lathe([[0, .265], [.125, .265], { curve: [[.135, .30], [.10, .325], [.075, .325]] }, [0, .325]], CK)]);
add("Candle", "Cake", "candle", lathe([[0, .31], [.017, .31], [.017, .47], [0, .47]], CK));
add("Wick", "Cake", "dark", lathe([[0, .465], [.003, .465], [.003, .49], [0, .49]], CK));
add("Flame", "Flame", "flame", lathe([[.001, .485], { curve: [[.014, .485], [.021, .50], [.020, .516]] }, { curve: [[.018, .54], [.006, .56], [.001, .585]] }], CK));
function slabYgear(c) { return lathe([[0, 0], [.125, 0], [.168, .175], [.160, .175], [0, .012]], c); }
// ---- the key in its side
const KY = 1.30;
add("Key shaft", "Key", "brass", disc(.028, -1.06, -.74, [0, KY, -.30], "x"));
add("Key wings", "Key", "brass", [1, -1].flatMap((z) => [...ring(.06, .115, -1.085, -1.045, [0, KY, -.30 + z * .135], "x", .008)]));
// ---- the shelf, and who else is on it
add("Shelf", "Shelf", "wood", box([-5.2, -.22, -1.35], [5.2, -.002, 1.5], .03));
let bx = -2.95; for (const [i, [w, h, d, l]] of [[.30, 2.35, 1.5, "cloth1"], [.42, 2.02, 1.4, "cloth2"], [.24, 2.5, 1.55, "cloth4"], [.34, 2.2, 1.45, "cloth3"]].entries()) {
  add(`Book ${i + 1}`, "Books", l, [...box([bx, 0, -1.0], [bx + .03, h, -1.0 + d]), ...box([bx + w - .03, 0, -1.0], [bx + w, h, -1.0 + d]), ...slab([[bx, 0], [bx + w, 0], [bx + w, h], [bx, h]], -1.0 + d + .001, -1.0 + d + .031)]);
  add(`Bands ${i + 1}`, "Books", "brass", [.22, h - .34, h - .24].flatMap((y) => slab([[bx + .012, y], [bx + w - .012, y], [bx + w - .012, y + .028], [bx + .012, y + .028]], -1.0 + d + .030, -1.0 + d + .036)));
  add(`Pages ${i + 1}`, "Books", "page", box([bx + .031, .03, -.98], [bx + w - .031, h - .05, -1.0 + d - .002])); bx += w + .012;
}
const JX = 2.12, JZ = -.12;
add("Jar", "Jar", "glass", lathe([[0, 0], [.46, 0], { curve: [[.50, 0], [.52, .03], [.52, .08]] }, [.52, 1.06], { curve: [[.52, 1.16], [.42, 1.18], [.42, 1.27]] }, [.42, 1.36], [.385, 1.36], [.385, 1.26], { curve: [[.385, 1.18], [.485, 1.14], [.485, 1.05]] }, [.485, .10], [.44, .04], [0, .04]], [JX, 0, JZ]));
add("Jar lid", "Jar", "red", disc(.45, 1.28, 1.44, [JX, 0, JZ], "y", .03));
const ball = (x, y, z, r) => lathe([[.002, -r], { curve: [[r * .55, -r], [r, -r * .55], [r, 0]] }, { curve: [[r, r * .55], [r * .55, r], [.002, r]] }], [x, y, z]);
const spots = []; for (let ly = 0; ly < 3; ly++) for (let i = 0; i < 7 - ly; i++) { const a = i * 2 * Math.PI / (i ? 6 : 1) + ly * .5, r = i === 6 || (ly && !i) ? 0 : .285 - ly * .01; spots.push([JX + r * Math.cos(a), .04 + .137 + ly * .235, JZ + r * Math.sin(a), .134]); }
const apart = spots.filter((p, i) => spots.slice(0, i).every((q) => Math.hypot(p[0] - q[0], p[1] - q[1], p[2] - q[2]) > .262));
for (let k = 0; k < 3; k++) add(`Marbles ${k + 1}`, "Jar", `m${k + 1}`, apart.filter((_, i) => i % 3 === k).flatMap((p) => ball(...p)));

if (s.mode === "build") {
  const document = (await call("new_video", { width: W, height: H, seconds: LENGTH })).json.video.id;
  const made = await build({ photonz: s.photonz, document, name: "Shelf", frame: { x: 360, y: 240, width: 1200, height: 700 }, pieces, seconds: LENGTH, log });
  writeFileSync(path.join(s.out, "parts.json"), JSON.stringify(made, null, 1));
  await s.save(document, "robot.photonz");
}
if (s.mode === "film") await (await import("./robot-film.mjs")).film({ s, pieces, look, L, LENGTH, GA, BD, DOOR, KY, HB, CK, parts: JSON.parse(readFileSync(path.join(s.out, "parts.json"))).parts });
s.photonz.close();
