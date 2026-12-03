#!/usr/bin/env node
// The handover between two framed recordings (task
// a-transition-between-framed-recordings-never-fla), made in the probe through
// the MCP bridge as an agent makes it, then photographed every frame.
//
//   node Scripts/framed-handover-drill.mjs [out-dir]
//
// framing-drill.mjs's edit (two reference recordings, 5 to 9 s of each, a
// zoom at 1.5 s), the cut carrying KIND (blurThrough by default; cut, dissolve,
// push, wipe ...) for 0.8 s, every recording framed as LOOK (floating by
// default). Writes f<frame>.png for every 1/30 s from FROM to TO (0.6 s either
// side of the cut by default) at SIZE px, and with MEASURE=1 the same frames
// with the clips hidden under bg/ (the backdrop alone). EXPORT=<file.mp4>
// exports the edit too. Needs the reference footage
// (Scripts/perf/reference-edit.sh 6 fetches it) and the probe
// (Scripts/probe-app.sh); quit it after with Scripts/probe-app.sh --quit.
import { spawn } from "node:child_process";
import { mkdirSync, writeFileSync } from "node:fs";
import path from "node:path";
import os from "node:os";
const repo = "/Users/dzearing/git/photonz";
const out = process.argv[2] ?? "/tmp/fr-repro/frames";
const kind = process.env.KIND ?? "blurThrough";
const look = process.env.LOOK ?? "floating";
mkdirSync(out, { recursive: true });
const footage = path.join(os.homedir(), "Library/Caches/Photonz Reference Edit/footage v1");
const recordings = [1, 2].map((n) => path.join(footage, `Reference Recording ${n}.mov`));
const bridge = spawn(path.join(repo, "Scripts/photonz-mcp.sh"), [], { env: { ...process.env, PHOTONZ_APP: "probe" }, stdio: ["pipe", "pipe", "inherit"] });
let buffered = ""; const waiting = new Map(); let nextID = 1;
bridge.stdout.on("data", (chunk) => { buffered += chunk; let i; while ((i = buffered.indexOf("\n")) >= 0) { const line = buffered.slice(0, i); buffered = buffered.slice(i + 1); if (!line.trim()) continue; const m = JSON.parse(line); waiting.get(m.id)?.(m); waiting.delete(m.id); } });
function rpc(method, params, patience = 300000) { const id = nextID++; bridge.stdin.write(JSON.stringify({ jsonrpc: "2.0", id, method, params }) + "\n"); return new Promise((res, rej) => { const t = setTimeout(() => rej(new Error(`${method} timed out`)), patience); waiting.set(id, (m) => { clearTimeout(t); res(m); }); }); }
async function must(name, args = {}, patience) { const a = await rpc("tools/call", { name, arguments: args }, patience); const c = a.result?.content ?? []; const text = c.find((p) => p.type === "text")?.text ?? ""; if (a.error || a.result?.isError) throw new Error(`${name}: ${a.error?.message ?? text}`); return { text, image: c.find((p) => p.type === "image") }; }
try {
  await rpc("initialize", { protocolVersion: "2025-06-18", capabilities: {}, clientInfo: { name: "fr-repro", version: "1" } });
  const made = JSON.parse((await must("new_video", { width: 1920, height: 1080, clips: recordings.map((p) => ({ path: p })) })).text);
  const doc = made.video.id; const [one, two] = made.clips.map((c) => c.clip);
  await must("trim", { document: doc, clip: one, fromSeconds: 5, toSeconds: 9, ripple: true });
  await must("trim", { document: doc, clip: two, fromSeconds: 5, toSeconds: 9, ripple: true });
  let read = JSON.parse((await must("read_document", { document: doc })).text);
  await must("run_command", { document: doc, command: "add_zoom", arguments: { seconds: 1.5 } });
  const cut = read.cuts?.[0]?.atSeconds;
  if (kind !== "cut") await must("set_transition", { document: doc, seconds: cut, kind, lengthSeconds: 0.8 });
  await must("set_framing", { document: doc, look });
  read = JSON.parse((await must("read_document", { document: doc })).text);
  writeFileSync(path.join(out, "read.json"), JSON.stringify(read, null, 2));
  const from = Number(process.env.FROM ?? cut - 0.6), to = Number(process.env.TO ?? cut + 0.6);
  for (let f = Math.round(from * 30); f <= Math.round(to * 30); f++) {
    const s = f / 30;
    const { image } = await must("video_frame", { document: doc, seconds: s, maxSize: Number(process.env.SIZE ?? 960) });
    writeFileSync(path.join(out, `f${String(f).padStart(4, "0")}.png`), Buffer.from(image.data, "base64"));
  }
  if (process.env.MEASURE) {
    mkdirSync(path.join(out, "bg"), { recursive: true });
    for (const clip of made.clips.map((c) => c.clip)) await must("set_layer", { document: doc, layer: clip, visible: false });
    for (let f = Math.round(from * 30); f <= Math.round(to * 30); f++) {
      const { image } = await must("video_frame", { document: doc, seconds: f / 30, maxSize: Number(process.env.SIZE ?? 960) });
      writeFileSync(path.join(out, "bg", `f${String(f).padStart(4, "0")}.png`), Buffer.from(image.data, "base64"));
    }
    for (const clip of made.clips.map((c) => c.clip)) await must("set_layer", { document: doc, layer: clip, visible: true });
  }
  if (process.env.EXPORT) await must("export", { document: doc, path: process.env.EXPORT, format: "mp4" }, 600000);
  console.log(JSON.stringify({ doc, cut }));
} catch (e) { console.error(String(e)); process.exitCode = 1; } finally { bridge.kill(); }
