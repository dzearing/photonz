// A film with thousands of keys, and how long one more key takes on it.
//
//   Scripts/probe-app.sh                       (the probe must be running)
//   node Scripts/perf/many-keys-film.mjs       build it, then time each call
//   node Scripts/perf/many-keys-film.mjs --save <file.photonz>   ...and keep it
//   node Scripts/perf/many-keys-film.mjs --open <file.photonz>   use one already made
//
// Builds a 30 s video in the probe with one model of 35 parts and 16,000 keys
// on them, plus 900 on the model's own turn, then times one set_camera, one
// key_part and one set_keys call five times each, with the timeline open.
// Prints each time and the median; exits 1 when a median is over the budget.
import path from "node:path";
import { connect } from "../reel-mcp.mjs";

const PARTS = 35, KEYS = 16_000, LAYER_KEYS = 900, BUDGET = 100, SECONDS = 30;
const after = (flag) => { const at = process.argv.indexOf(flag); return at > 0 ? path.resolve(process.argv[at + 1]) : null; };
const file = after("--open"), save = after("--save");
const p = await connect("many-keys"), { must } = p;
const limit = setTimeout(() => { console.log("gave up after 5 minutes"); process.exit(2); }, 300_000);
const since = (t) => performance.now() - t;
let document, layer;
if (file) {
  const o = await must("open_document", { path: file });
  document = o.document ?? o.id;
  layer = (await must("read_document", { document })).layers.find((l) => /Blocks/.test(l.name)).id;
} else {
  const t = performance.now();
  document = (await must("new_video", { width: 1280, height: 720, seconds: SECONDS })).video.id;
  for (let i = 0; i < PARTS; i++) {
    const x = (i % 7) * 1.4 - 4.2, y = Math.floor(i / 7) * 1.4;
    const made = await must("model_solid", { document, ...(layer ? { layer } : { name: "Blocks", frame: { x: 240, y: 60, width: 800, height: 600 } }), part: `Block ${i + 1}`,
      steps: [{ draw: "polygon", on: "air", points: [[x, y, 1], [x + 1, y, 1], [x + 1, y, 0], [x, y, 0]] }, { pushPull: "last", distance: 1 }] });
    layer ??= made.layer;
  }
  await must("trim", { document, clip: layer, toSeconds: SECONDS }).catch(() => {});
  // move writes three values a key, turn one: four keyed values a part.
  const each = Math.round(KEYS / PARTS / 4);
  const times = Array.from({ length: each }, (_, i) => +(i * (SECONDS - 0.5) / each).toFixed(3));
  for (let i = 0; i < PARTS; i++) {
    await must("key_part", { document, layer, part: `Block ${i + 1}`, property: "move", replace: true, keys: times.map((seconds, k) => ({ seconds, value: [Math.sin(k + i) / 5, Math.cos(k * 1.3 + i) / 5, Math.sin(k / 3) / 2], curve: "Linear" })) });
    await must("key_part", { document, layer, part: `Block ${i + 1}`, property: "turn", replace: true, keys: times.map((seconds, k) => ({ seconds, value: (k * 7 + i) % 90, curve: "Linear" })) });
  }
  await must("set_keys", { document, layer, property: "rotationY", replace: true, keys: Array.from({ length: LAYER_KEYS }, (_, i) => ({ seconds: +(i * 0.033).toFixed(3), value: Math.sin(i / 30) * 20, curve: "Linear" })) });
  if (save) await must("run_command", { document, command: "save_as", arguments: { path: save } });
  console.log(`built in ${(since(t) / 1000).toFixed(1)} s: ${PARTS} parts, ${each * 4 * PARTS} part keys, ${LAYER_KEYS} on the model's turn`);
}
const calls = {
  set_camera: (i) => ["set_camera", { document, seconds: 3.1 + i, swing: 5 + i }],
  key_part: (i) => ["key_part", { document, layer, part: "Block 3", property: "turn", keys: [{ seconds: 4.013 + i, value: 12 + i }] }],
  set_keys: (i) => ["set_keys", { document, layer, property: "rotationY", keys: [{ seconds: 5.013 + i, value: 3 + i }] }],
};
let over = 0;
for (const [name, make] of Object.entries(calls)) {
  const ms = [];
  for (let i = 0; i < 5; i++) { const t = performance.now(); await must(...make(i)); ms.push(since(t)); }
  const median = [...ms].sort((a, b) => a - b)[2];
  if (median >= BUDGET) over++;
  console.log(`${name.padEnd(11)} median ${median.toFixed(0)} ms  (${ms.map((v) => v.toFixed(0)).join(", ")})`);
}
console.log("document", document);
clearTimeout(limit);
p.close();
process.exit(over ? 1 : 0);
