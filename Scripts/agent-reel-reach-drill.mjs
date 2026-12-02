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
// and each added on 2026-11-30 (reel labs 2 to 5):
//
//   add_clip a still picture               over the footage, for lengthSeconds;
//                                          a second one after it shares its row
//   add_clip a Library background          the whole frame, read back by name;
//                                          behind: under every picture track
//   add_clip a recording, lengthSeconds    keeps that much, covers nothing after
//   run_command add_track_above            answers with the new track's id
//   run_command save_as with a path        writes the project there
//
// and on 2026-12-01:
//
//   restyle_title                          theme, fonts, energy, a moving
//                                          background and its speed, read back
//                                          as the title's title settings
//   add_color_grade                        its five values read back
//   set_captions                           a style and rows, answered in
//                                          set_captions' words
//
// and on 2026-12-02:
//
//   set_sound eq, compressor, noise,       each read back on the clip's sound
//     a curve on a level stretch
//   set_clip                               click look, a fade's curve and a
//                                          ramp's blend, read back on the clip
//   set_camera                             a push in keyed at two moments on a
//                                          curve, read back under camera
//   restyle_title part                     one part's in and hold, read back
//                                          in the title's parts
//   set_layer gradient on a box            its fill's ramp, read back on the shape
//   set_mask                               a key and a shape mask on the footage,
//                                          read back on its layer
//
// Usage: node Scripts/agent-reel-reach-drill.mjs [recording.mp4] [loop.caf]
// The probe must be built (Scripts/probe-app.sh); the bridge starts it if needed.

import { execFileSync, spawn } from "node:child_process";
import { existsSync, mkdtempSync, readdirSync, rmSync } from "node:fs";
import { tmpdir } from "node:os";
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
const scratch = mkdtempSync(path.join(tmpdir(), "reel-reach-"));
const still = path.join(scratch, "card.png");
execFileSync("sips", ["-s", "format", "png", path.join(repo, "Resources/AppIcon.icns"), "--out", still], { stdio: "ignore" });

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
  for (const want of ["set_sound", "add_lens", "set_effect", "restyle_title", "set_captions", "set_clip", "set_camera", "set_mask"]) check(`tools/list has ${want}`, names.includes(want), "listed");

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

  // A still picture over the footage, and a second sharing its row.
  const card = await oneStep(document, "add_clip a still picture at 5 s for 2 s", "add_clip", { path: still, seconds: 5, lengthSeconds: 2 }, (doc, answer) => {
    const landed = clipsOf(doc).find((c) => c.layer === answer.clip);
    if (!landed) return "read_document does not list it";
    if (landed.track === shot.trackID) return "it went onto the recording's own track";
    return (landed.inSeconds === 5 && landed.outSeconds === 7) || `landed ${landed.inSeconds} to ${landed.outSeconds}`;
  });
  await oneStep(document, "add_clip a second still right after shares its row", "add_clip", { path: still, seconds: 7, lengthSeconds: 1 },
    (doc, answer) => (answer.trackID === card?.trackID) || `went on ${answer.track}, not ${card?.track}`);

  // A Library background.
  await oneStep(document, "add_clip a background for 3 s", "add_clip", { background: "Aurora", seconds: 10, lengthSeconds: 3 }, (doc, answer) => {
    const layer = doc.layers.find((l) => l.id === answer.clip);
    return (layer?.name === "Aurora" && answer.inSeconds === 10 && answer.outSeconds === 13) || `read back ${JSON.stringify(layer)}`;
  });
  await oneStep(document, "add_clip a background behind the footage", "add_clip", { background: "Light Leaks", seconds: 0, lengthSeconds: 4, behind: true }, (doc, answer) => {
    const pictureRows = (doc.tracks ?? []).filter((t) => t.kind === "video");
    const at = pictureRows.findIndex((t) => t.id === answer.trackID);
    const footage = pictureRows.findIndex((t) => t.id === shot.trackID);
    return (at > footage && at === pictureRows.length - 1) || `went on row ${at} of ${pictureRows.length}, the footage on ${footage}`;
  });
  const afterBackdrop = await must("add_clip", { document, path: recording, seconds: 16, lengthSeconds: 1 });
  check("a recording with no track still goes on V1, not the backdrop row", afterBackdrop.trackID === shot.trackID, `went on ${afterBackdrop.track}`);
  const unknown = await tool("add_clip", { document, background: "Plasma" });
  check("an unknown background is answered with the names", unknown.refused && unknown.text.includes("Aurora"), unknown.text);

  // A recording kept to a length covers nothing after it.
  const shortTake = await oneStep(document, "add_clip a recording for 1.5 s", "add_clip", { path: recording, seconds: 14, lengthSeconds: 1.5, track: shot.trackID },
    (doc, answer) => (Math.abs(answer.outSeconds - answer.inSeconds - 1.5) < 0.001) || `landed ${answer.inSeconds} to ${answer.outSeconds}`);
  check("a recording kept to a length replaced nothing past it", shortTake && !(shortTake.replaced ?? []).some((r) => r.includes("removed")), JSON.stringify(shortTake?.replaced));

  // A new track's id comes back.
  const above = await must("run_command", { document, command: "add_track_above", arguments: { track: shot.trackID } });
  check("add_track_above answers with the track", (above.addedTracks ?? []).length === 1 && typeof above.addedTracks[0].track === "string", JSON.stringify(above));

  // Save As to a path.
  const project = path.join(scratch, "reel.photonz");
  const saved = await tool("run_command", { document, command: "save_as", arguments: { path: project } });
  check("save_as writes the project where it is told", !saved.refused && saved.json?.savedTo === project && existsSync(project), saved.text);

  // A title restyled: the Title section's knobs, read back.
  const titled = await must("add_title", { document, text: "Ship it", seconds: 17 });
  await oneStep(document, "restyle_title theme, fonts, energy, moving background", "restyle_title",
    { layer: titled.title, theme: "Aurora", fonts: "Editorial", energy: "punchy", background: "lightRays", backgroundSpeed: 50 },
    (doc) => {
      const t = doc.layers.find((l) => l.id === titled.title)?.title;
      return (t?.theme === "Aurora" && t?.fonts === "Editorial" && t?.energy === "punchy"
        && t?.background === "lightRays" && t?.backgroundSpeed === 50) || `read back ${JSON.stringify(t)}`;
    });
  const lava = await tool("restyle_title", { document, layer: titled.title, theme: "Lava" });
  check("an unknown theme is answered with the names", lava.refused && lava.text.includes("Daylight"), lava.text);
  const notTitle = await tool("restyle_title", { document, layer: shot.clip, energy: "calm" });
  check("restyle_title on a recording is refused", notTitle.refused && notTitle.text.includes("not a title"), notTitle.text);

  // A grade's values read back.
  await must("run_command", { document, command: "add_color_grade", arguments: { track: shot.trackID } });
  const graded = (await read(document)).layers.flatMap((l) => (l.effectSettings ?? []).filter((e) => e.kind === "colorGrade"));
  check("a colour grade reads back its values", graded.length > 0 && typeof graded[0].gradeTemperature === "number"
    && typeof graded[0].gradeSaturation === "number", JSON.stringify(graded));

  // Captions' look, before any are written: the look they will come out in.
  const dressed = await tool("set_captions", { document, style: "boldPop", show: "oneWord", color: "#FFD60A", size: 72 });
  check("set_captions sets the look", !dressed.refused && dressed.json?.captions?.style === "boldPop"
    && dressed.json?.captions?.show === "oneWord" && dressed.json?.captions?.color === "#FFD60A" && dressed.json?.captions?.size === 72, dressed.text);
  const inkless = await tool("set_captions", { document, color: "none" });
  check("set_captions refuses words with no ink", inkless.refused && inkless.text.includes("ink"), inkless.text);

  // A sound's effects, and a curve on one stretch of its level line.
  if (bed) {
    await oneStep(document, "set_sound eq, compressor, noise and a curved dip", "set_sound", {
      layer: bed.clip, eq: { lowCutHz: 100, highDB: 2 }, compressor: { ratio: 4 }, noiseReduction: "light",
      level: [{ seconds: 1, dB: 0, curve: "Ease in out" }, { seconds: 2, dB: -12 }],
    }, (doc) => {
      const sound = clipsOf(doc).find((c) => c.layer === bed.clip)?.sound;
      return (sound?.eq?.lowCutHz === 100 && sound?.eq?.highDB === 2 && sound?.compressor?.ratio === 4
        && sound?.noiseReduction === "light" && sound?.level?.some((p) => p.curve === "Ease in out"))
        || `read back ${JSON.stringify(sound)}`;
    });
  }

  // A clip's clicks, a fade's curve and a ramp's blend.
  await oneStep(document, "set_clip click style and size", "set_clip", { layer: shot.clip, clickStyle: "pulse", clickColor: "#FF3B30", clickSize: "large" },
    (doc) => {
      const clicks = clipsOf(doc).find((c) => c.layer === shot.clip)?.clicks;
      return (clicks?.style === "pulse" && clicks?.color === "#FF3B30" && clicks?.size === "large") || `read back ${JSON.stringify(clicks)}`;
    });
  const clicking = await tool("set_clip", { document, layer: shot.clip, clicks: true });
  check("set_clip clicks on, or refused by name when the recording kept none",
    (!clicking.refused && clicking.json?.clicks?.on === true) || clicking.text.includes("kept no clicks"), clicking.text);
  await must("run_command", { document, command: "set_fade", arguments: { layers: [shot.clip], end: "in", milliseconds: 500 } });
  await oneStep(document, "set_clip fade curve", "set_clip", { layer: shot.clip, fadeCurve: "Ease out" },
    (doc) => (clipsOf(doc).find((c) => c.layer === shot.clip)?.fade?.curve === "Ease out")
      || `read back ${JSON.stringify(clipsOf(doc).find((c) => c.layer === shot.clip)?.fade)}`);
  const stopped = await tool("run_command", { document, command: "add_speed_stop", arguments: { layers: [shot.clip], seconds: 1 } });
  if (stopped.refused || stopped.error) check("add_speed_stop for a ramp", stopped.text);
  await oneStep(document, "set_clip ramp blend", "set_clip", { layer: shot.clip, rampBlend: "hold" },
    (doc) => (clipsOf(doc).find((c) => c.layer === shot.clip)?.speeds ?? []).some((p) => p.blend === "hold")
      || `read back ${JSON.stringify(clipsOf(doc).find((c) => c.layer === shot.clip)?.speeds)}`);
  const wordsClick = await tool("set_clip", { document, layer: one?.layer ?? titled.title, clicks: true });
  check("set_clip clicks on words are refused", wordsClick.refused && wordsClick.text.includes("not a recording"), wordsClick.text);

  // The camera pushes in over time.
  await must("set_camera", { document, seconds: 1, depth: 0 });
  await oneStep(document, "set_camera push in on a curve", "set_camera", { seconds: 4, depth: 300, curve: "Ease out" }, (doc) => {
    const depth = (doc.camera?.keyed ?? []).find((k) => k.value === "depth");
    return (depth?.keys?.length === 2 && depth.keys[1].value === 300 && depth.keys[0].curve === "Ease out") || `read back ${JSON.stringify(doc.camera)}`;
  });

  // One part of a title: its own in and hold.
  await oneStep(document, "restyle_title one part's in and hold", "restyle_title",
    { layer: titled.title, part: 0, partIn: { kind: "springPop", lengthSeconds: 0.7 }, partHold: { kind: "push", amount: 3 } },
    (doc) => {
      const part = (doc.layers.find((l) => l.id === titled.title)?.title?.parts ?? []).find((p) => p.part === 0);
      return (part?.in?.kind === "springPop" && part.in.lengthSeconds === 0.7 && part.hold?.kind === "push") || `read back ${JSON.stringify(part)}`;
    });

  // A gradient fill on a box.
  const box = await must("add_shape", { document, shape: "rectangle", frame: { x: 0, y: 0, width: 400, height: 200 }, seconds: 18, lengthSeconds: 1 });
  await oneStep(document, "set_layer gradient fill on a box", "set_layer", { layer: box.layer, gradient: ["#FF3B30", "#5856D6"], gradientAngle: 180 },
    (doc) => {
      const shape = doc.layers.find((l) => l.id === box.layer)?.shape;
      return (shape?.gradient?.join() === "#FF3B30,#5856D6" && shape.gradientAngle === 180) || `read back ${JSON.stringify(shape)}`;
    });

  // A colour keyed out of the footage, and the footage cut to what is under it.
  await oneStep(document, "set_mask key and shape mask", "set_mask", { layer: shot.clip, maskedBy: "shape", key: { color: "#00B140", tolerance: 25 } },
    (doc) => {
      const layer = doc.layers.find((l) => l.id === shot.clip);
      return (layer?.maskedBy === "shape" && layer?.key?.color === "#00B140" && layer.key.tolerance === 25) || `read back ${JSON.stringify({ maskedBy: layer?.maskedBy, key: layer?.key })}`;
    });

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
rmSync(scratch, { recursive: true, force: true });
process.exit(failed ? 1 : 0);
