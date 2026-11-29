#!/usr/bin/env node
// Drives the probe as an agent making a reel does, through the MCP bridge, and
// proves each reach added on 2026-11-28 (`AgentReelReach.swift`) works in the
// running app as ONE step to undo, and reads back in read_document:
//
//   add_text with seconds, lengthSeconds   two cards in a row share one track
//   add_clip a sound file, untilSeconds    one bed on the empty Audio track
//   set_sound                              volume, fades and a dip, read back
//   add_lens spotlight in time             read back as a lens
//   add_effect grain + set_effect          amount read back
//   add_clip over a clip                   the answer names what it replaced
//
// Usage: node Scripts/agent-reel-reach-drill.mjs [recording.mp4] [loop.caf]
// The probe must be built (Scripts/probe-app.sh); the bridge starts it if needed.

import { spawn } from "node:child_process";
import { existsSync, readdirSync } from "node:fs";
import { homedir } from "node:os";
import path from "node:path";
import { fileURLToPath } from "node:url";

const repo = path.resolve(path.dirname(fileURLToPath(import.meta.url)), "..");

function firstRecording() {
  const folder = path.join(homedir(), "Pictures/Screenshots");
  if (!existsSync(folder)) return undefined;
  const found = readdirSync(folder).filter((name) => /^Recording .*\.(mp4|mov)$/.test(name)).sort().reverse();
  return found[0] && path.join(folder, found[0]);
}

const recording = process.argv[2] ?? firstRecording();
const loop = process.argv[3] ?? "/Library/Audio/Apple Loops/Apple/09 Disco Funk/Disco Delight Slap Bass.caf";
if (!recording || !existsSync(recording)) { console.error("No recording to use: pass one."); process.exit(2); }
if (!existsSync(loop)) { console.error(`No loop at ${loop}: pass one.`); process.exit(2); }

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

function rpc(method, params, patience = 120_000) {
  const id = nextID++;
  bridge.stdin.write(JSON.stringify({ jsonrpc: "2.0", id, method, params }) + "\n");
  return new Promise((resolve, reject) => {
    const timer = setTimeout(() => reject(new Error(`${method} ${params?.name ?? ""} timed out`)), patience);
    waiting.set(id, (message) => { clearTimeout(timer); resolve(message); });
  });
}

async function tool(name, args = {}) {
  const answer = await rpc("tools/call", { name, arguments: args });
  if (answer.error) return { error: answer.error.message };
  const text = answer.result?.content?.find((part) => part.type === "text")?.text ?? "";
  let json;
  try { json = JSON.parse(text); } catch { json = undefined; }
  return { refused: answer.result?.isError === true, text, json };
}

async function must(name, args) {
  const answer = await tool(name, args);
  if (answer.error || answer.refused) throw new Error(`${name} ${JSON.stringify(args)}: ${answer.error ?? answer.text}`);
  return answer.json ?? answer.text;
}

async function read(document) {
  const got = await must("read_document", { document });
  delete got.canUndo; delete got.canRedo; delete got.playheadSeconds; delete got.selected;
  return got;
}

const results = [];
function check(name, ok, why) { results.push({ name, ok: ok === true, why: ok === true ? why : (ok || why) }); }

/** Runs a call, checks what it says, and that one undo takes it back and redo puts it back. */
async function oneStep(document, label, name, args, looks) {
  try {
    const before = JSON.stringify(await read(document));
    const answer = await must(name, { document, ...args });
    const afterRead = await read(document);
    const after = JSON.stringify(afterRead);
    if (after === before) return check(label, "the document did not change"), answer;
    const looked = looks(afterRead, answer);
    if (looked !== true) return check(label, looked), answer;
    await must("undo", { document });
    if (JSON.stringify(await read(document)) !== before) return check(label, "one undo did not put it back"), answer;
    await must("redo", { document });
    if (JSON.stringify(await read(document)) !== after) return check(label, "redo did not put it back"), answer;
    check(label, true, "as asked, read back, one undo step");
    return answer;
  } catch (error) {
    check(label, String(error.message ?? error));
    return undefined;
  }
}

const clipsOf = (doc) => (doc.tracks ?? []).flatMap((track) => track.clips.map((clip) => ({ ...clip, track: track.id, trackKind: track.kind })));

try {
  await rpc("initialize", { protocolVersion: "2025-06-18", capabilities: {}, clientInfo: { name: "reel-reach-drill", version: "1" } });
  const listed = await rpc("tools/list", {});
  const names = (listed.result?.tools ?? []).map((t) => t.name);
  for (const want of ["set_sound", "add_lens", "set_effect"]) check(`tools/list has ${want}`, names.includes(want), "listed");

  const made = await must("new_video", { width: 1920, height: 1080, seconds: 20 });
  const document = made.video.id;
  const shot = await must("add_clip", { document, path: recording, seconds: 0 });

  // Words in time, sharing one track.
  const one = await oneStep(document, "add_text at 1 s for 1.5 s", "add_text", { text: "One", x: 200, y: 200, fontSize: 96, seconds: 1, lengthSeconds: 1.5 },
    (doc, answer) => (answer.inSeconds === 1 && answer.outSeconds === 2.5) || `landed ${answer.inSeconds} to ${answer.outSeconds}`);
  await oneStep(document, "add_text right after shares its track", "add_text", { text: "Two", x: 200, y: 200, fontSize: 96, seconds: 2.5, lengthSeconds: 1.5 },
    (doc, answer) => (answer.track === one?.track) || `went on ${answer.trackName}, not ${one?.trackName}`);
  const past = await tool("add_text", { document, text: "Late", x: 0, y: 0, seconds: 19, lengthSeconds: 3 });
  check("add_text past the end is refused", past.refused && past.text.includes("past the end"), past.text);

  // A loop as a bed, on the empty Audio track.
  const bed = await oneStep(document, "add_clip a loop until 12 s", "add_clip", { path: loop, seconds: 0, untilSeconds: 12 }, (doc, answer) => {
    const audio = (doc.tracks ?? []).filter((t) => t.kind === "audio");
    const used = audio.filter((t) => t.clips.length > 0);
    if (used.length !== 1) return `the loop is on ${used.length} sound tracks`;
    if (used[0].name !== "Audio") return `it went on ${used[0].name}, not the empty Audio track`;
    const last = Math.max(...used[0].clips.map((c) => c.outSeconds));
    return (Math.abs(last - 12) < 0.01 && (answer.copies ?? 1) >= 1) || `the bed ends at ${last}`;
  });

  // How loud.
  if (bed) {
    await oneStep(document, "set_sound volume, fades and a dip", "set_sound", {
      layer: bed.clip, volumeDB: -6, fadeInSeconds: 0.5, fadeOutSeconds: 1,
      level: [{ seconds: 1, dB: 0 }, { seconds: 1.5, dB: -12 }],
    }, (doc) => {
      const sound = clipsOf(doc).find((c) => c.layer === bed.clip)?.sound;
      if (!sound) return "read_document says nothing about its sound";
      return (sound.volumeDB === -6 && sound.fadeInSeconds === 0.5 && sound.level?.some((p) => p.dB === -12))
        || `read back ${JSON.stringify(sound)}`;
    });
  }
  const muted = await tool("set_sound", { document, layer: shot.clip, volumeDB: -96 });
  // A recording with no sound of its own is refused by name; one with sound is silenced.
  check("set_sound on a recording", (!muted.refused && !muted.error) || muted.text.includes("makes no sound"), muted.text);

  // Point the eye.
  await oneStep(document, "add_lens spotlight for 2 s", "add_lens", {
    frame: { x: 600, y: 300, width: 600, height: 400 }, does: "spotlight", shape: "ellipse", dim: 70, feather: 40,
    seconds: 3, lengthSeconds: 2,
  }, (doc, answer) => {
    const lens = doc.layers.find((l) => l.id === answer.layer);
    return (lens?.lens?.does === "spotlight" && lens.lens.dim === 70 && answer.inSeconds === 3) || `read back ${JSON.stringify(lens?.lens)}`;
  });

  // Finish.
  await must("run_command", { document, command: "add_effect", arguments: { kind: "grain", layers: [shot.clip] } });
  const afterGrain = await read(document);
  const index = (afterGrain.layers.find((l) => l.id === shot.clip)?.effects ?? []).indexOf("grain");
  await oneStep(document, "set_effect grain amount", "set_effect", { layer: shot.clip, effect: index, amount: 15 }, (doc) => {
    const settings = doc.layers.find((l) => l.id === shot.clip)?.effectSettings ?? [];
    return settings.some((s) => s.kind === "grain" && s.amount === 15) || `read back ${JSON.stringify(settings)}`;
  });

  // Landing over a clip says what it did.
  const over = await must("add_clip", { document, path: recording, seconds: 2 });
  check("add_clip over a clip names it", Array.isArray(over.replaced) && over.replaced.length > 0, JSON.stringify(over.replaced));

  // One layer, one track.
  const narrow = await must("read_document", { document, layer: shot.clip });
  check("read_document of one layer lists one track", (narrow.tracks ?? []).length <= 1, `${(narrow.tracks ?? []).length} tracks`);
} catch (error) {
  check("drill", String(error.message ?? error));
}

for (const r of results) console.log(`${r.ok ? "ok  " : "FAIL"}  ${r.name}${r.ok ? "" : `: ${r.why}`}`);
const failed = results.filter((r) => !r.ok).length;
console.log(failed ? `${failed} of ${results.length} failed` : `all ${results.length} passed`);
bridge.kill();
process.exit(failed ? 1 : 0);
