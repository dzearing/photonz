// Shows Make Sharp taking a corner nobody picked. Runs one short walk on the probe (about 20 s).
//   node queue/audits/2026-12-26-make-sharp-takes-the-corner-repro.mjs          a rounded top
//   node queue/audits/2026-12-26-make-sharp-takes-the-corner-repro.mjs bevel    a bevelled top
// Look at 1-front-picked-sc.png and 2-front-sharp-sc.png in the folder it prints: the band over the
// rounded corner is there in the first and gone in the second, with no message.
// The top's size (0.4) is bigger than the upright's (0.25). With the top smaller (0.184 against
// 0.483) the same pick is refused with "Pick the corner piece too", which is right.
import { spawnSync } from "node:child_process";
import { mkdtempSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import path from "node:path";
import { fileURLToPath } from "node:url";
const repo = fileURLToPath(new URL("../..", import.meta.url));
const bevel = process.argv[2] === "bevel", top = 0.4, corner = 0.25;
const in1 = bevel ? top / 2 : top * (1 - Math.SQRT1_2);
const out = mkdtempSync(path.join(tmpdir(), "make-sharp-"));
const wait = (seconds) => ({ do: "wait", seconds });
const steps = [
  { do: "blank", canvasWidth: 1600, canvasHeight: 1000, width: 1440, height: 900 }, wait(1),
  { do: "agentTool", tool: "model_solid", arguments: JSON.stringify({ steps: [
    { draw: "rectangle", on: "ground", center: [2, 0, 3], width: 4, height: 6 }, { pushPull: "last", distance: 1.25 },
    { soften: [[4, 0.6, 6]], size: corner }, { soften: [[4, 0.6, 0]], shape: "bevel", size: corner },
    { soften: [[2, 1.25, 6], [4, 1.25, 3], [2, 1.25, 0], [0, 1.25, 3]], size: top, ...(bevel ? { shape: "bevel" } : {}) }] }) }, wait(1.2),
  { do: "agentTool", tool: "run_command", arguments: JSON.stringify({ command: "model_a_solid" }) }, wait(1.2),
  { do: "key", key: "space" }, { do: "key", key: "3" }, wait(0.5),
  { do: "click", at: [1.8, 1.25 - in1, 6 - in1], space: "model" }, wait(1), { do: "snapshot", name: "1-front-picked" },
  { do: "press", control: "Make Sharp" }, wait(1), { do: "snapshot", name: "2-front-sharp" }];
const walk = path.join(out, "walk.json");
writeFileSync(walk, JSON.stringify({ out: path.join(out, "shots"), seed: "make-sharp", setup: { forget: ["all"] }, steps }));
const run = spawnSync(path.join(repo, "Scripts/playtest.sh"), [walk], { encoding: "utf8" });
console.log(`walk exit ${run.status}; pictures in ${path.join(out, "shots")}`);
process.exitCode = run.status;
