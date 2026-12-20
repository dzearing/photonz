#!/usr/bin/env node
// "Two hundred metres": a diver's watch nobody makes, going down. Each cut is
// deeper and darker, until the only light left is the watch's own. Plan:
// queue/audits/2026-12-20-new-3d-reels.json. One unit is a centimetre; the
// face looks down +z, twelve o'clock is up, the strap stands it on the floor.
import { studio, build, slab, slabX, lathe, disc, ring, tube, gear, rad, W, H } from "./kit.mjs";
import path from "node:path";
import { readFileSync, writeFileSync } from "node:fs";

const s = await studio("watch"), { log, call } = s;
export const LENGTH = 30;
const L = {
  steel: null, polish: { material: "chrome" },
  carbon: { material: "carbon-fiber", color: "#272C31", finish: { color: "#272C31", weave: .045, gloss: .8 } },
  dial: { material: "car-paint", finish: { color: "#0B2A3C", flake: .55, flakeSize: .006, gloss: .55 } },
  well: { material: "car-paint", finish: { color: "#0A0D10", flake: 0, gloss: .25 } },
  paint: { material: "ceramic", color: "#E9EEF0" }, orange: { material: "car-paint", finish: { color: "#FF5A1F", flake: 0, gloss: .7 } },
  lume: { material: "light", color: "#DDEBE2", finish: { color: "#DDEBE2", brightness: 1 } },
  glass: { material: "clear-glass" },
  coral: { material: "car-paint", finish: { color: "#FF6E3C", flake: .35, flakeSize: .01, gloss: .7 } }, fin: { material: "car-paint", finish: { color: "#FFB98A", flake: 0, gloss: .6 } },
  white: { material: "ceramic", color: "#F4F1EA" }, ink: { material: "car-paint", finish: { color: "#07090B", flake: 0, gloss: .95 } }, lure: { material: "light", color: "#12302A", finish: { color: "#3DF0C0", brightness: 2.6 } },
  strap: { material: "rubber", color: "#15181B" },
};
const pieces = [], look = {};
const add = (name, group, l, steps) => { pieces.push({ name, group, steps }); look[name] = l; };
const O = [0, 0, 0], TAU = Math.PI * 2;
/** Where clock angle `a` (turns from twelve, clockwise) is at radius r. */
const at = (r, a) => [r * Math.sin(a * TAU), r * Math.cos(a * TAU)];
/** A slab whose outline [across, out] is turned to clock angle `a`. */
const hand = (pts, a, z0, z1) => slab(pts.map(([u, v]) => { const c = a * TAU; return [u * Math.cos(c) + v * Math.sin(c), -u * Math.sin(c) + v * Math.cos(c)]; }), z0, z1);
const bar = (w, r0, r1) => [[-w, r0], [w, r0], [w, r1], [-w, r1]];

// ---- the case
add("Case", "Case", "steel", lathe([[1.70, -.58], [1.86, -.58], [2.00, -.44], [2.08, -.20], [2.08, .18], [1.70, .18]], O, "z"));
add("Case edge", "Case", "polish", lathe([[1.72, .18], [2.08, .18], [2.02, .27], [1.72, .27]], O, "z"));
add("Case back", "Case", "polish", disc(1.72, -.68, -.56, O, "z", .04));
for (const [i, [x, y]] of [[-1, 1], [1, 1], [-1, -1], [1, -1]].entries()) {
  const side = [[.16, 1.45], [.20, 1.90], [.02, 2.36], [-.22, 2.62], [-.46, 2.60], [-.50, 2.36], [-.44, 1.45]].map(([z, v]) => [z, v * y]);
  const a = x > 0 ? 1.10 : -1.46; add(`Lug ${i + 1}`, "Case", "steel", slabX(y > 0 ? side.reverse() : side, a, a + .36));
  add(`Lug edge ${i + 1}`, "Case", "polish", slabX((y > 0 ? [[.155, 1.92], [.185, 1.92], [.02, 2.37], [-.21, 2.63], [-.24, 2.60], [-.01, 2.34]] : [[.155, -1.92], [-.01, -2.34], [-.24, -2.60], [-.21, -2.63], [.02, -2.37], [.185, -1.92]]).slice().reverse(), x > 0 ? 1.44 : -1.49, x > 0 ? 1.49 : -1.44));
}
add("Crown guard", "Case", "steel", [1, -1].flatMap((y) => slab((y > 0 ? [[1.88, .40], [2.30, .40], [2.38, .52], [2.10, .98], [1.70, 1.20]] : [[1.70, -1.20], [2.10, -.98], [2.38, -.52], [2.30, -.40], [1.88, -.40]]), -.36, .06)));
// ---- the crown, screwed in at three
add("Crown", "Crown", "steel", slabX(gear(30, .285, .315, .55).map(([u, v]) => [u - .15, v]).reverse(), 2.24, 2.62));
add("Crown cap", "Crown", "polish", lathe([[0, 2.60], [.27, 2.60], [.27, 2.65], [.22, 2.69], [0, 2.69]], [0, 0, -.15], "x"));
add("Crown stem", "Crown", "polish", disc(.17, 1.9, 2.25, [0, 0, -.15], "x"));
add("Crown mark", "Crown", "orange", ring(.135, .165, 2.685, 2.70, [0, 0, -.15], "x"));
// ---- the bezel: a coin edge, and a carbon ring let into it
add("Bezel", "Bezel", "steel", lathe([[1.66, .28], [2.08, .28], [2.10, .31], [2.10, .50], [2.04, .56], [1.985, .565], [1.975, .525], [1.665, .60], [1.66, .64], [1.62, .64], [1.62, .28]], O, "z"));
add("Bezel grip", "Bezel", "polish", Array.from({ length: 60 }, (_, i) => hand([[-.052, 2.06], [.052, 2.06], [.040, 2.165], [-.040, 2.165]], (i + .5) / 60, .315, .50)).flat());
add("Bezel ring", "Bezel", "carbon", lathe([[1.667, .58], [1.973, .505], [1.973, .538], [1.667, .613]], O, "z"));
const slope = (r) => .613 - (r - 1.667) * (.075 / .306), tick = (w, r0, r1, a, up = .012) => { // lies on the ring's slope
  const p = bar(w, r0, r1).map(([u, v]) => { const c = a * TAU; return [u * Math.cos(c) + v * Math.sin(c), -u * Math.sin(c) + v * Math.cos(c), slope(v) + up]; });
  return [{ draw: "polygon", on: "air", points: p }, { pushPull: "last", distance: .006 }];
};
add("Bezel minutes", "Bezel", "paint", Array.from({ length: 60 }, (_, i) => i).filter((i) => i && (i < 15 || i % 5 === 0)).flatMap((i) => i % 5 ? tick(.011, 1.83, 1.94, i / 60) : tick(i % 15 ? .030 : .046, 1.72, 1.94, i / 60)));
add("Bezel pip", "Bezel", "lume", [{ draw: "polygon", on: "air", points: [[-.13, 1.95], [0, 1.71], [.13, 1.95]].map(([x, y]) => [x, y, slope(y) + .012]) }, { pushPull: "last", distance: .008 }]);
// ---- under the glass
add("Dial", "Dial", "dial", disc(1.62, .06, .14, O, "z"));
add("Chapter ring", "Dial", "well", lathe([[1.42, .14], [1.615, .14], [1.615, .36], [1.58, .36]], O, "z"));
add("Minutes", "Dial", "paint", Array.from({ length: 60 }, (_, i) => hand(bar(i % 5 ? .007 : .014, 1.30, 1.40), i / 60, .141, .148)).flat());
const HOURS = [1, 2, 4, 5, 7, 8, 10, 11];
add("Hour rims", "Dial", "polish", [...HOURS.flatMap((h) => { const [x, y] = at(1.10, h / 12); return ring(.118, .142, .138, .185, [x, y, 0], "z"); }),
  ...[3, 6, 9].flatMap((h) => [hand([[-.105, .80], [.105, .80], [.105, .822], [-.105, .822]], h / 12, .138, .185), hand([[-.105, 1.223], [.105, 1.223], [.105, 1.245], [-.105, 1.245]], h / 12, .138, .185), hand([[-.105, .824], [-.083, .824], [-.083, 1.221], [-.105, 1.221]], h / 12, .138, .185), hand([[.083, .824], [.105, .824], [.105, 1.221], [.083, 1.221]], h / 12, .138, .185)]).flat()]);
add("Hour lume", "Dial", "lume", [...HOURS.flatMap((h) => { const [x, y] = at(1.10, h / 12); return disc(.116, .138, .176, [x, y, 0], "z", .012); }), ...[3, 6, 9].flatMap((h) => hand(bar(.080, .826, 1.219), h / 12, .138, .176))]);
add("Twelve", "Dial", "lume", slab([[-.185, 1.235], [0, .84], [.185, 1.235]], .138, .176));
add("Twelve rim", "Dial", "polish", [[[-.215, 1.255], [0, .795], [0, .838], [-.187, 1.237]], [[.215, 1.255], [.187, 1.237], [0, .838], [0, .795]], [[-.215, 1.257], [-.187, 1.239], [.187, 1.239], [.215, 1.257]]].flatMap((p) => slab(p, .138, .185)));
// the hands, all at twelve: the keys set the time
const H1 = .205, M1 = .245, S1 = .285;
add("Hour hand", "Hour", "polish", slab([[-.045, -.20], [.045, -.20], [.045, .18], [.145, .48], [0, .84], [-.145, .48], [-.045, .18]], H1, H1 + .020));
add("Hour hand lume", "Hour", "lume", slab([[-.018, .22], [.018, .22], [.105, .48], [0, .745], [-.105, .48]], H1 + .021, H1 + .028));
add("Minute hand", "Minute", "orange", slab([[-.045, -.26], [.045, -.26], [.045, .20], [.098, .42], [.098, 1.10], [0, 1.31], [-.098, 1.10], [-.098, .42], [-.045, .20]], M1, M1 + .020));
add("Minute hand lume", "Minute", "lume", slab([[-.058, .44], [.058, .44], [.058, 1.085], [0, 1.21], [-.058, 1.085]], M1 + .021, M1 + .028));
add("Second hand", "Second", "polish", [...slab([[-.014, -.50], [.014, -.50], [.007, 1.36], [-.007, 1.36]], S1, S1 + .012), ...disc(.055, S1 - .004, S1 + .022, O, "z", .01)]);
add("Second hand dot", "Second", "lume", disc(.062, S1 + .014, S1 + .022, [0, .92, 0], "z"));
add("Second hand weight", "Second", "polish", disc(.075, S1 + .013, S1 + .020, [0, -.42, 0], "z"));
add("Post", "Dial", "polish", disc(.09, .13, S1 + .030, O, "z", .01));
add("Crystal", "Crystal", "glass", lathe([[0, .47], [1.605, .45], [1.605, .63], { curve: [[1.58, .70], [1.2, .755], [.001, .78]] }], O, "z"));
// ---- the strap: one loop of rubber, ribbed, that stands the watch up
const oval = (a) => [-2.55 + 2.22 * Math.cos(a), 2.62 * Math.sin(a)]; // [z, y]
const belt = (a0, a1, n) => Array.from({ length: n + 1 }, (_, i) => { const [z, y] = oval(rad(a0 + (a1 - a0) * i / n)); return [0, y, z]; });
const flat = (w, t) => [[-w, -t], [w, -t], [w, t], [-w, t]];
add("Strap", "Strap", "strap", [{ followPath: { profile: [[-1.06, -.10], [-.98, -.13], [.98, -.13], [1.06, -.10], [1.06, .09], [.98, .13], [-.98, .13], [-1.06, .09]], path: belt(62, 298, 44) } }]);
add("Strap ribs", "Strap", "strap", Array.from({ length: 22 }, (_, i) => { const a = 70 + i * 10.4, [z, y] = oval(rad(a)), n = [2.62 * Math.cos(rad(a)), 2.22 * Math.sin(rad(a))], q = Math.hypot(...n), nz = n[0] / q, ny = n[1] / q; const p = (u, d) => [z + nz * d - ny * u, y + ny * d + nz * u]; return slabX([p(-.085, .10), p(.085, .10), p(.06, .185), p(-.06, .185)].reverse(), -.80, .80); }).flat());
const END = [[-.12, 2.10], [-.10, 2.36], [-.30, 2.50], [-1.00, 2.53], [-1.62, 2.42], [-1.60, 2.19], [-.85, 2.08]]; // [z, y], clockwise from +x
add("Strap ends", "Strap", "strap", [...slabX(END, -1.05, 1.05), ...slabX(END.map(([z, y]) => [z, -y]).reverse(), -1.05, 1.05)]);
add("Pins", "Strap", "polish", [1, -1].flatMap((y) => disc(.06, -1.5, 1.5, [0, 2.36 * y, -.34], "x")));

// ---- the lantern fish, who comes to see what is glowing. Modelled inside the
// loop of the strap, so the model is no bigger for it; its keys swim it out.
export const FISH = [0, 0, -2.5];
const friend = [], own = (name, group, l, steps) => { friend.push({ name, group, steps }); look[name] = l; };
{
  const [, , Z] = FISH, G = "Fish";
  const ball = (r, c) => lathe([[0, -r], { curve: [[.552 * r, -r], [r, -.552 * r], [r, 0]] }, { curve: [[r, .552 * r], [.552 * r, r], [0, r]] }], c);
  /** A closed outline rounded through its points, or an open line through them. */
  const flow = (pts, closed = true, n = 5) => { const N = pts.length, g = (i) => closed ? pts[(i + N) % N] : pts[Math.max(0, Math.min(N - 1, i))], out = []; for (let i = 0; i < (closed ? N : N - 1); i++) for (let j = 0; j < n; j++) { const t = j / n, [a, b, c, d] = [g(i - 1), g(i), g(i + 1), g(i + 2)]; out.push(b.map((_, k) => .5 * (2 * b[k] + (c[k] - a[k]) * t + (2 * a[k] - 5 * b[k] + 4 * c[k] - d[k]) * t * t + (3 * b[k] - a[k] - 3 * c[k] + d[k]) * t ** 3))); } if (!closed) out.push(pts[N - 1]); return out; };
  // the body's front half as [along, radius], so the smile lies on the skin
  const front = (t) => [[.06, .52, .86, .88], [.80, .80, .50, 0]].map(([a, b, c, d]) => a * (1 - t) ** 3 + 3 * b * t * (1 - t) ** 2 + 3 * c * t * t * (1 - t) + d * t ** 3);
  const grin = [.40, .48, .56, .64, .71, .76].map((t, i) => { const [x, r] = front(t), y = [-.13, -.205, -.25, -.27, -.275, -.278][i]; return [x, y, Math.sqrt(Math.max(0, r * r - y * y))]; });
  own("Body", G, "coral", lathe([[0, -1.02], [.15, -1.0], { curve: [[.34, -.80], [.80, -.50], [.80, .06]] }, { curve: [[.80, .52], [.50, .86], [.0, .88]] }], [0, 0, Z], "x"));
  own("Eyes", G, "white", [1, -1].flatMap((k) => ball(.23, [.36, .24, Z + k * .60])));
  own("Pupils", G, "ink", [1, -1].flatMap((k) => ball(.145, [.42, .25, Z + k * .715])));
  own("Glints", G, "white", [1, -1].flatMap((k) => ball(.038, [.45, .315, Z + k * .842])));
  own("Smile", G, "ink", tube([...grin.map(([x, y, z]) => [x, y, Z + z]), ...grin.map(([x, y, z]) => [x, y, Z - z]).reverse()], .024));
  own("Back fin", G, "fin", slab(flow([[.10, .70], [-.06, .98], [-.34, 1.12], [-.66, 1.04], [-.60, .84], [-.56, .52]]), Z - .035, Z + .035));
  own("Lure stalk", G, "coral", tube(flow([[.30, .70, Z], [.36, 1.02, Z], [.62, 1.30, Z], [.96, 1.30, Z], [1.16, 1.08, Z]], false), .030));
  own("Lure", G, "lure", ball(.125, [1.18, .98, Z]));
  own("Tail", "Fish tail", "fin", slab(flow([[-.90, .11], [-1.18, .34], [-1.56, .60], [-1.66, .50], [-1.50, .22], [-1.44, 0], [-1.50, -.22], [-1.66, -.50], [-1.56, -.60], [-1.18, -.34], [-.90, -.11]]), Z - .035, Z + .035));
  for (const [n, k] of [["Near fin", 1], ["Far fin", -1]]) own(n, "Fish " + n.toLowerCase(), "fin", slab(flow([[-.16, .03], [-.40, .05], [-.70, -.03], [-.80, -.16], [-.66, -.26], [-.38, -.24], [-.17, -.14]]), Z + k * .80 - .02, Z + k * .80 + .02));
}

if (s.mode === "build") {
  // a video started short is as long as its clips, so a shot cut to 5 s exports 5 s
  const document = (await call("new_video", { width: W, height: H, seconds: 1 })).json.video.id;
  const made = await build({ photonz: s.photonz, document, name: "Watch", frame: { x: 560, y: 190, width: 800, height: 700 }, pieces, seconds: LENGTH, log });
  writeFileSync(path.join(s.out, "parts.json"), JSON.stringify(made, null, 1));
  await s.save(document, "watch.photonz");
  const more = await build({ photonz: s.photonz, document, layer: made.layer, pieces: friend, seconds: LENGTH, log });
  writeFileSync(path.join(s.out, "friend.json"), JSON.stringify(more, null, 1));
  await s.save(document, "watch-friend.photonz");
}
if (s.mode !== "look") { if (s.mode === "film") await (await import("./watch-film.mjs")).film({ s, pieces, friend, FISH, look, L, LENGTH, parts: JSON.parse(readFileSync(path.join(s.out, "parts.json"))).parts }); }
else {
  const { document, info } = await s.open("watch.photonz"), layer = info.layers.find((l) => l.name === "Watch").id, key = s.key(document, layer), dress = s.dress(key);
  await call("set_model", { document, layer, material: "brushed-aluminum" });
  for (const p of pieces) if (L[look[p.name]]) await dress(p.name, L[look[p.name]]);
  const turn = (part, a) => key(part, "turn", [[0, -a * 360]], { hinge: { from: O, to: [0, 0, 1] } });
  await turn("Hour", 10 / 12 + 9 / 720); await turn("Minute", 9 / 60); await turn("Second", 34 / 60);
  await call("set_light", { document, setup: "studio" });
  await call("set_layer", { document, layer, x: 360, y: 60, width: 1200, height: 900, tip: 12, swing: -28 });
  await s.shoot(document, 0, "look-0");
  await call("set_layer", { document, layer, x: 360, y: 60, width: 1200, height: 900, tip: 12, swing: Number(s.valueOf("--swing") ?? 70) });
  await s.shoot(document, 0, "look-1");
}
s.photonz.close();
