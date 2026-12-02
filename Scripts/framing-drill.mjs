#!/usr/bin/env node
// Recordings framed on a backdrop (task
// screen-recordings-sit-on-a-designed-backdrop-no), made in the probe through
// the MCP bridge exactly as an agent makes them, then photographed.
//
//   node Scripts/framing-drill.mjs [out-dir]
//
// A 1920x1080 video of two reference recordings, four seconds each, with a
// zoom at 1.5 s on the first and a blur-through on the cut. For "none" and each
// look in turn: set_framing, then frames at 0.5, 2.5 (inside the zoom), 3.9 (in
// the transition) and 6 s, written as <look>-<seconds>.png, plus a 1080p export
// of each look when EXPORT=1 (<look>.mp4). A look written "picture" is Deep
// Dark with the file PICTURE names as its backdrop (set_framing backdrop); put
// it last, since the picture stays through later looks.
//
// Needs the reference footage (Scripts/perf/reference-edit.sh 6 fetches it) and
// the probe (Scripts/probe-app.sh); quit the probe after with
// Scripts/probe-app.sh --quit.
import { spawn } from "node:child_process";
import { mkdirSync, writeFileSync, existsSync } from "node:fs";
import path from "node:path";
import { fileURLToPath } from "node:url";
import os from "node:os";

const repo = path.resolve(path.dirname(fileURLToPath(import.meta.url)), "..");
const out = process.argv[2] ?? "/tmp/photonz-framing-drill";
mkdirSync(out, { recursive: true });
const footage = path.join(os.homedir(), "Library/Caches/Photonz Reference Edit/footage v1");
const recordings = [1, 2].map((n) => path.join(footage, `Reference Recording ${n}.mov`));
for (const file of recordings) {
  if (!existsSync(file)) { console.error(`missing ${file}`); process.exit(2); }
}

const bridge = spawn(path.join(repo, "Scripts/photonz-mcp.sh"), [], {
  env: { ...process.env, PHOTONZ_APP: "probe" },
  stdio: ["pipe", "pipe", "inherit"],
});
let buffered = "";
const waiting = new Map();
let nextID = 1;
bridge.stdout.on("data", (chunk) => {
  buffered += chunk;
  let newline;
  while ((newline = buffered.indexOf("\n")) >= 0) {
    const line = buffered.slice(0, newline);
    buffered = buffered.slice(newline + 1);
    if (!line.trim()) continue;
    const message = JSON.parse(line);
    waiting.get(message.id)?.(message);
    waiting.delete(message.id);
  }
});
function rpc(method, params, patience = 300_000) {
  const id = nextID++;
  bridge.stdin.write(JSON.stringify({ jsonrpc: "2.0", id, method, params }) + "\n");
  return new Promise((resolve, reject) => {
    const timer = setTimeout(() => reject(new Error(`${method} ${params?.name ?? ""} timed out`)), patience);
    waiting.set(id, (message) => { clearTimeout(timer); resolve(message); });
  });
}
async function must(name, args = {}, patience) {
  const answer = await rpc("tools/call", { name, arguments: args }, patience);
  const content = answer.result?.content ?? [];
  const text = content.find((part) => part.type === "text")?.text ?? "";
  if (answer.error || answer.result?.isError) throw new Error(`${name} ${JSON.stringify(args)}: ${answer.error?.message ?? text}`);
  const image = content.find((part) => part.type === "image");
  return { text, image };
}

try {
  await rpc("initialize", { protocolVersion: "2025-06-18", capabilities: {}, clientInfo: { name: "framing-drill", version: "1" } });
  const made = JSON.parse((await must("new_video", { width: 1920, height: 1080, clips: recordings.map((p) => ({ path: p })) })).text);
  const doc = made.video.id;
  const [one, two] = made.clips.map((c) => c.clip);
  // Keep the edit short: four seconds of each, from 5 s into the recording.
  await must("trim", { document: doc, clip: one, fromSeconds: 5, toSeconds: 9, ripple: true });
  await must("trim", { document: doc, clip: two, fromSeconds: 5, toSeconds: 9, ripple: true });
  let read = JSON.parse((await must("read_document", { document: doc })).text);
  writeFileSync(path.join(out, "read-before.json"), JSON.stringify(read, null, 2));
  await must("run_command", { document: doc, command: "add_zoom", arguments: { seconds: 1.5 } });
  const cut = read.cuts?.[0]?.atSeconds;
  if (cut !== undefined) await must("set_transition", { document: doc, seconds: cut, kind: "blurThrough", lengthSeconds: 0.8 });
  const looks = (process.env.LOOKS ?? "none,cleanLight,deepDark,aurora,blurred,floating").split(",");
  const moments = [0.5, 2.5, cut !== undefined ? cut - 0.1 : 3.9, cut !== undefined ? cut + 2 : 6];
  const summary = { document: doc, cut, looks: {} };
  for (const look of looks) {
    const asked = look === "picture"
      ? { document: doc, look: "deepDark", backdrop: process.env.PICTURE }
      : { document: doc, look };
    const framed = JSON.parse((await must("set_framing", asked)).text);
    summary.looks[look] = framed;
    for (const s of moments) {
      const { image } = await must("video_frame", { document: doc, seconds: s, maxSize: 1280 });
      writeFileSync(path.join(out, `${look}-${s.toFixed(1)}.png`), Buffer.from(image.data, "base64"));
    }
    if (process.env.EXPORT === "1") {
      const file = path.join(out, `${look}.mp4`);
      await must("export", { document: doc, path: file, format: "mp4" }, 600_000);
    }
    console.log(`${look}: ${JSON.stringify(framed).slice(0, 200)}`);
  }
  read = JSON.parse((await must("read_document", { document: doc })).text);
  writeFileSync(path.join(out, "read-after.json"), JSON.stringify(read, null, 2));
  writeFileSync(path.join(out, "summary.json"), JSON.stringify(summary, null, 2));
} catch (error) {
  console.error(String(error));
  process.exitCode = 1;
} finally {
  bridge.kill();
}
