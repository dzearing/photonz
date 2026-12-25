// Nests groups in the probe, then draws, exports and undoes. Needs dist/Photonz Probe.app running.
//   node queue/audits/2026-12-25-deep-groups-check.mjs 40          a still picture
//   node queue/audits/2026-12-25-deep-groups-check.mjs 40 video    a box moving inside the groups
import { execFile } from "node:child_process";
import { existsSync, mkdtempSync, statSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { fileURLToPath } from "node:url";
const cli = fileURLToPath(new URL("../../Scripts/mcp-call.mjs", import.meta.url));
const call = (tool, args) => new Promise((done, fail) =>
  execFile("node", [cli, tool, JSON.stringify(args)], { maxBuffer: 1e8 }, (error, out, err) => {
    if (error) return fail(new Error(`${tool}: ${(out + err).trim().slice(0, 300)}`));
    try { done(JSON.parse(out)); } catch { done(out.trim()); }
  }));
const levels = Number(process.argv[2] ?? 40), video = process.argv[3] === "video";
const folder = mkdtempSync(join(tmpdir(), "deep-groups-"));
const nesting = (layers) => layers?.length ? Math.max(...layers.map((l) => l.children ? 1 + nesting(l.children) : 0)) : 0;
let depth = 0, step = "start";
try {
  const made = await call(video ? "new_video" : "new_picture", { width: 1280, height: 720, ...(video ? { seconds: 2 } : {}) });
  const document = made.video?.id ?? made.picture?.id ?? made.document?.id ?? made.id;
  let top = (await call("add_shape", { document, shape: "rectangle", frame: { x: 300, y: 200, width: 200, height: 150 }, fill: "#3366FF" })).layer;
  if (video) await call("set_keys", { document, layer: top, property: "position", keys: [{ seconds: 0, value: { x: 300, y: 200 } }, { seconds: 1.8, value: { x: 700, y: 400 } }] });
  for (step = "grouping"; depth < levels; depth += 1) {
    const dot = (await call("add_shape", { document, shape: "ellipse", frame: { x: 40 + (depth % 38) * 30, y: 40 + Math.floor(depth / 38) * 30, width: 20, height: 20 }, fill: "#FF8800" })).layer;
    const grouped = await call("run_command", { document, command: "group", arguments: { layers: [top, dot] } });
    top = grouped.made?.[0] ?? grouped.layer ?? (await call("read_document", { document })).layers.find((l) => l.children).id;
  }
  console.log(`grouped ${depth} deep`);
  step = "draw";
  await call(video ? "video_frame" : "render_picture", { document, maxSize: 640, ...(video ? { seconds: 1 } : {}) });
  if (video) await call("contact_sheet", { document, count: 6 });
  console.log("drawn");
  for (const kind of video ? ["mp4"] : ["png", "svg"]) {
    step = `export ${kind}`;
    const path = join(folder, `deep.${kind}`);
    const answer = await call("export", { document, path, format: kind });
    if (!existsSync(path)) throw new Error("no file: " + JSON.stringify(answer).slice(0, 300));
    console.log(`exported ${path} ${statSync(path).size} bytes`);
  }
  step = "undo";
  await call("undo", { document });
  await call("undo", { document });
  await call("redo", { document });
  await call(video ? "video_frame" : "render_picture", { document, maxSize: 640, ...(video ? { seconds: 1 } : {}) });
  console.log(`undone and redone; ok at ${depth} groups deep${video ? ", video" : ""}`);
} catch (error) {
  console.log(`FAILED in ${step} at ${depth} groups deep: ${error.message}`);
  process.exitCode = 1;
}
