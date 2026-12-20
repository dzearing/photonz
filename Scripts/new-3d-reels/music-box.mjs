#!/usr/bin/env node
// "The last note": a walnut music box is wound, opens, plays a waltz, runs
// down one note short of the end, shuts, and then finishes it. The plan is in
// queue/audits/2026-12-20-new-3d-reels.json; the tune and when things happen
// are in music-box-tune.mjs. Sizes are ten times life, in metres.
import path from "node:path";
import { studio, build, box, lidBox, crescent, slab, slabX, slabY, lathe, disc, ring, tube, gear, rad, W, H } from "./kit.mjs";
import { COMB, NOTES, LAST, START, STOPPED, LID, WIND, LAST_AT, LENGTH, beatAt, timeOf } from "./music-box-tune.mjs";

const s = await studio("music-box"), { log, call } = s;
const X = 1.2, Z = .8, WALL = .075, RIM = .80, TOP = 1.10;
// the cylinder: its axis runs across, a little behind the middle
const AY = .62, AZ = -.14, R = .20, PIN = .23, TIP = AZ + .226, PITCH = .058, PER_BEAT = 15.7, LETS_GO = 10.7;
const toothX = (i) => (i - (COMB.length - 1) / 2) * PITCH;
const rootZ = (x) => .42 - .10 * x / .5; // low teeth are longer
const TOOTH = .009; // half a tooth's thickness
const pinAt = (beat) => LETS_GO - PER_BEAT * beat; // where its pin stands before the cylinder turns
const onCyl = (r, a) => [AY + r * Math.sin(rad(a)), AZ + r * Math.cos(rad(a))];
const hex = (r) => Array.from({ length: 8 }, (_, i) => [r * Math.cos(i * Math.PI / 4), r * Math.sin(i * Math.PI / 4)]);
const circle = (cx, cy, r, n, a0 = 0) => Array.from({ length: n }, (_, i) => [cx + r * Math.cos(a0 + i * 2 * Math.PI / n), cy + r * Math.sin(a0 + i * 2 * Math.PI / n)]);

const L = {
  wood: null, // the whole model's
  brass: { material: "gold", color: "#D9B36A" }, steel: { material: "polished-steel" }, brushed: { material: "brushed-aluminum" },
  drum: { material: "anodized-aluminum", color: "#E0B878" }, bed: { material: "anodized-aluminum", color: "#8C9098" }, velvet: { material: "velvet", color: "#16264F" }, dark: { material: "anodized-aluminum", color: "#3A3C42" },
};
const pieces = [], look = {};
const add = (name, group, l, steps, extra = {}) => { pieces.push({ name, group, steps, ...extra }); look[name] = l; };

// ---- the case
const base = () => { const b = box([-X, .07, -Z], [X, RIM, Z]); return [...b, { shell: ["last"], thickness: WALL }]; };
add("Case wood", "Case", "wood", base());
add("Foot moulding", "Case", "wood", [{ followPath: { profile: [[0, 0], [.05, 0], [.05, .05], { curve: [[.05, .075], [.02, .085], [0, .10]] }], path: [[-X, .045, Z], [X, .045, Z], [X, .045, -Z], [-X, .045, -Z]], closed: true } }]);
for (const [i, [x, z]] of [[-1, 1], [1, 1], [1, -1], [-1, -1]].entries()) add(`Foot ${i + 1}`, "Case", "brass", lathe([[0, 0], [.055, 0], { curve: [[.095, .01], [.095, .05], [.05, .055]] }, [0, .055]], [x * (X - .09), 0, z * (Z - .09)]));
add("Floor velvet", "Case", "velvet", box([-X + WALL, .145, -Z + WALL], [X - WALL, .165, Z - WALL]));
add("Lock plate", "Case", "brass", [...slab(circle(0, .60, .085, 40), Z, Z + .014)]);
add("Keyhole", "Case", "dark", [...slab([...circle(0, .615, .019, 16, -Math.PI / 3).slice(0, 12), [-.012, .555], [.012, .555]], Z + .014, Z + .0155)]);
// ---- the lid, turned about its back edge as one
const lid = (n, l, st) => add(n, "Lid", l, st);
lid("Lid wood", "wood", [...lidBox([-X, RIM + .004, -Z], [X, TOP, Z]), { shell: ["last"], thickness: WALL }]);
lid("Lid velvet", "velvet", box([-X + WALL, TOP - WALL - .02, -Z + WALL], [X - WALL, TOP - WALL, Z - WALL]));
const stars = [[-.9, .42, .030], [-.72, -.3, .020], [-.45, .15, .016], [-.28, -.45, .026], [-.05, .48, .018], [.12, -.12, .014], [.62, -.42, .022], [.95, -.2, .016], [.98, .44, .026], [-1.0, -.05, .013], [.35, .5, .013], [-.55, .52, .013], [.28, -.5, .015]];
const star = (x, z, r) => slabY(Array.from({ length: 10 }, (_, i) => { const a = -Math.PI / 2 + i * Math.PI / 5, q = i % 2 ? r * .42 : r; return [x + q * Math.cos(a), z - q * Math.sin(a)]; }), TOP - WALL - .034, TOP - WALL - .018);
lid("Stars", "brass", stars.flatMap(([x, z, r]) => star(x, z, r * 1.5)));
const moon = (r, cx, cz, off, y0, y1) => slabY(crescent(r, cx, cz, off).map(([u, v]) => [u, 2 * cz - v]), y0, y1);
lid("Moon", "brass", moon(.24, .55, .02, .10, TOP - WALL - .036, TOP - WALL - .018));
lid("Top line", "brass", slabY([[-X + .13, Z - .13], [X - .13, Z - .13], [X - .13, -Z + .13], [-X + .13, -Z + .13]], TOP - .004, TOP + .003));
lid("Top panel", "wood", slabY([[-X + .145, Z - .145], [X - .145, Z - .145], [X - .145, -Z + .145], [-X + .145, -Z + .145]], TOP - .002, TOP + .004));
lid("Top moon", "brass", moon(.21, -.02, 0, .085, TOP + .002, TOP + .0065));
lid("Lid lip", "brass", [...slab([[-.07, RIM - .01], [.07, RIM - .01], [.07, RIM + .05], [-.07, RIM + .05]], Z, Z + .02)]);
for (const k of [-1, 1]) add(`Hinge ${k}`, "Case", "brass", tube([[k * .75 - .12, RIM, -Z - .012], [k * .75 + .12, RIM, -Z - .012]], .022));
// ---- the works
const works = "Works";
add("Bed", works, "bed", box([-.98, .25, -.52], [.98, .29, .60]));
add("Bed posts", works, "brass", [[-.9, -.45], [.9, -.45], [.9, .53], [-.9, .53]].flatMap(([x, z]) => disc(.035, .16, .25, [x, 0, z])));
add("Bed screws", works, "steel", [[-.9, -.45], [.9, -.45], [.9, .53], [-.9, .53]].flatMap(([x, z]) => lathe([[0, .29], [.036, .29], { curve: [[.036, .305], [.02, .312], [.002, .313]] }], [x, 0, z])));
const TURNS = "Cylinder";
add("Drum", TURNS, "drum", lathe([[.16, -.555], [R, -.555], [R, .555], [.16, .555]].map((p) => p), [0, AY, AZ], "x"));
add("Drum ends", TURNS, "bed", [-.548, .536].flatMap((x) => disc(.17, x, x + .012, [0, AY, AZ], "x")));
add("Shaft", TURNS, "steel", tube([[-1.0, AY, AZ], [.86, AY, AZ]], .03));
const pin = (x, a, out = PIN) => { const [y0, z0] = onCyl(R - .02, a), [y1, z1] = onCyl(out, a); return { followPath: { profile: hex(.0085), path: [[x, y0, z0], [x, y1, z1]] } }; };
add("Pins", TURNS, "steel", [...NOTES, LAST].map(([b, n]) => pin(toothX(COMB.indexOf(n)), pinAt(b))));
// a second tune between the teeth, as real cylinders carry: it never touches
const other = []; { let q = 7; const rnd = () => (q = (q * 16807) % 2147483647) / 2147483647; for (let i = 0; i < 84; i++) other.push([toothX(Math.floor(rnd() * 17)) + PITCH / 2, i * 4.25 + rnd() * 3]); }
add("Other pins", TURNS, "steel", other.map(([x, a]) => pin(x, a)));
add("Great wheel", TURNS, "drum", [...slabX(gear(44, .225, .252).map(([a, b]) => [AZ - a, AY + b]), .70, .745)]);
add("Wheel hub", TURNS, "bed", disc(.07, .745, .775, [0, AY, AZ], "x", .008));
add("Spring barrel", TURNS, "brass", lathe([[0, -.99], [.245, -.99], [.255, -.98], [.255, -.95], [.235, -.945], [.235, -.79], [.255, -.785], [.255, -.755], [.245, -.745], [0, -.745]], [0, AY, AZ], "x"));
for (const [k, x] of [["left", -.64], ["right", .63]]) add(`Bearing ${k}`, works, "bed", [...slabX([[AZ + .10, .29], [AZ + .05, AY + .07], [AZ - .05, AY + .07], [AZ - .10, .29]], x - .02, x + .02)]);
// the comb: a steel plate on a block, screwed down, and its teeth
add("Comb block", works, "bed", slabY([[-.56, .60], [.56, .60], [.56, .345], [-.56, .565]].map(([x, z]) => [x, Math.min(z, .6)]), .29, AY - .012));
add("Comb plate", works, "steel", slabY([[-.56, .60], [.56, .60], [.56, rootZ(.56)], [-.56, rootZ(-.56)]], AY - .012, AY + .016));
add("Comb screws", works, "brass", [-.42, -.14, .14, .42].flatMap((x) => lathe([[0, AY + .016], [.033, AY + .016], [.033, AY + .026], { curve: [[.028, AY + .036], [.015, AY + .038], [.002, AY + .038]] }], [x, 0, .52])));
add("Screw slots", works, "dark", [-.42, -.14, .14, .42].flatMap((x, i) => { const a = [.4, 1.1, 2.0, .9][i], u = [Math.cos(a), Math.sin(a)], p = (l, w) => [x + u[0] * l - u[1] * w, .52 + u[1] * l + u[0] * w]; return slabY([p(-.026, .0035), p(.026, .0035), p(.026, -.0035), p(-.026, -.0035)], AY + .03, AY + .0392); }));
COMB.forEach((n, i) => { const x = toothX(i), z = rootZ(x) + .004; add(`Tooth ${i + 1}`, "Comb", "steel", slabY([[x - .0205, z], [x + .0205, z], [x + .0165, TIP], [x - .0165, TIP]], AY - TOOTH, AY + TOOTH)); });
// the governor: a pinion off the great wheel, and the little fan that holds the speed
const GY = AY - .02, GZ = AZ + .252 + .058;
add("Pinion", "Pinion", "steel", slabX(gear(10, .046, .070).map(([a, b]) => [GZ - a, GY + b]), .69, .755));
add("Pinion shaft", "Pinion", "steel", tube([[.66, GY, GZ], [.90, GY, GZ]], .014));
add("Pinion wheel", "Pinion", "brass", slabX(gear(26, .085, .10).map(([a, b]) => [GZ - a, GY + b]), .80, .83));
add("Pinion post", works, "bed", slabX([[GZ + .05, .29], [GZ + .025, GY + .035], [GZ - .025, GY + .035], [GZ - .05, .29]], .86, .89));
const FX = .815, FZ = GZ + .125;
add("Fan shaft", "Fan", "steel", tube([[FX, .29, FZ], [FX, .74, FZ]], .011));
add("Fan worm", "Fan", "brass", disc(.024, GY - .05, GY + .05, [FX, 0, FZ], "y", .006));
add("Fan blades", "Fan", "brass", box([FX - .085, GY + .07, FZ - .004], [FX + .085, GY + .13, FZ + .004]));
// ---- the key, outside on the right
const KY = .46, KZ = .05;
add("Key stem", "Key", "brass", tube([[X - .02, KY, KZ], [X + .17, KY, KZ]], .028));
add("Key collar", "Key", "brass", disc(.05, X + .002, X + .03, [0, KY, KZ], "x", .008));
const wing = (k) => [...Array.from({ length: 15 }, (_, i) => { const a = -2.5 + 5.0 * i / 14; return [k * (.135 + .085 * Math.cos(a)), .078 * Math.sin(a) * k]; })];
for (const k of [1, -1]) add(`Key wing ${k}`, "Key", "brass", [{ followPath: { profile: wing(1).map(([a, b]) => [a * k, b]).sort(() => 0).concat().slice(k === 1 ? 0 : 0), path: [[X + .20, KY, KZ], [X + .235, KY, KZ]] } }]);
add("Key hub", "Key", "brass", disc(.045, X + .15, X + .25, [0, KY, KZ], "x", .01));

if (s.mode === "build") {
  const document = (await call("new_video", { width: W, height: H, seconds: LENGTH })).json.video.id;
  const made = await build({ photonz: s.photonz, document, name: "Music box", frame: { x: 600, y: 480, width: 700, height: 400 }, pieces, seconds: LENGTH, log });
  const softenTop = async (part, pts, size) => call("model_solid", { document, layer: made.layer, part, steps: [{ soften: pts, size }] }).catch((e) => log(part, e.message.slice(-300)));
  await softenTop("Lid wood", [[0, TOP, Z], [0, TOP, -Z], [X, TOP, 0], [-X, TOP, 0], [X, .95, Z], [-X, .95, Z], [X, .95, -Z], [-X, .95, -Z]], .03);
  await softenTop("Case wood", [[X, .5, Z], [-X, .5, Z], [X, .5, -Z], [-X, .5, -Z]], .03);
  await s.save(document, "box.photonz");
  await call("set_light", { document, setup: "studio" });
  for (const [n, swing, tip] of [["a", 35, 0]]) { await call("set_layer", { document, layer: made.layer, swing, tip }); await s.shoot(document, 1, `built-${n}`); }
}
if (s.mode === "film") await (await import("./music-box-film.mjs")).film({ s, pieces, look, L, AY, AZ, PER_BEAT, LETS_GO, TIP, PIN, TOOTH, toothX, rootZ, X, Z, RIM, TOP, KY, KZ, GY, GZ, FX, FZ });
s.photonz.close();
