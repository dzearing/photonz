// Shows the deep groups crash on the probe. Needs dist/Photonz Probe.app running.
//   node queue/audits/2026-12-25-deep-groups-crash-repro.mjs            a still picture, only grouping
//   node queue/audits/2026-12-25-deep-groups-crash-repro.mjs video 6    a moving box 6 groups deep, one frame drawn
// Prints how deep it got. "Photonz quit" is the crash; the report is in ~/Library/Logs/DiagnosticReports.
import { execFile } from "node:child_process";
import { fileURLToPath } from "node:url";
const cli = fileURLToPath(new URL("../../Scripts/mcp-call.mjs", import.meta.url));
const call = (tool, args) => new Promise((done, fail) =>
  execFile("node", [cli, tool, JSON.stringify(args)], { maxBuffer: 5e7 }, (error, out, err) => {
    if (error) return fail(new Error(`${tool}: ${(out + err).trim()}`));
    try { done(JSON.parse(out)); } catch { done(out.trim()); }
  }));
const video = process.argv[2] === "video";
const levels = Number(process.argv[3] ?? (video ? 6 : 12));
const made = await call(video ? "new_video" : "new_picture", { width: 1280, height: 720, ...(video ? { seconds: 2 } : {}) });
const document = made.video?.id ?? made.picture?.id ?? made.document?.id ?? made.id;
if (!document) throw new Error("no document id in " + JSON.stringify(made));
let top = (await call("add_shape", { document, shape: "rectangle", frame: { x: 300, y: 200, width: 200, height: 150 }, fill: "#3366FF" })).layer;
if (video) await call("set_keys", { document, layer: top, property: "position", keys: [{ seconds: 0, value: { x: 300, y: 200 } }, { seconds: 1.8, value: { x: 700, y: 400 } }] });
let depth = 0;
try {
  while (depth < levels) {
    const dot = (await call("add_shape", { document, shape: "ellipse", frame: { x: 40 + depth * 30, y: 40, width: 20, height: 20 }, fill: "#FF8800" })).layer;
    await call("run_command", { document, command: "group", arguments: { layers: [top, dot] } });
    top = (await call("read_document", { document })).layers.find((layer) => layer.children).id;
    depth += 1;
  }
  if (video) await call("video_frame", { document, seconds: 1, maxSize: 320 });
  console.log(`no crash at ${depth} groups deep`);
} catch (error) {
  console.log(`stopped at ${depth} groups deep: ${error.message}`);
  process.exitCode = 1;
}
