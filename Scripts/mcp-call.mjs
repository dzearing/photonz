#!/usr/bin/env node
// One Photonz agent tool call from the command line, through the MCP bridge,
// on the loop's probe app (PHOTONZ_APP=probe unless set otherwise). For an
// agent whose own MCP tool list predates a rebuild of the app, or a script.
//
//   node Scripts/mcp-call.mjs <tool> ['<json arguments>'] [--save <file.png>]
//   node Scripts/mcp-call.mjs --list            every tool's name and description
//
// Every run is a session of its own, so it has made nothing: pass "document",
// or the call goes to whichever window is in front.
//
// Prints the tool's answer text. A picture in the answer (video_frame,
// contact_sheet, render_picture) is written to --save, or to a file under
// /tmp named for the tool, and its path printed. Exits 1 when the call is refused.

import { spawn } from "node:child_process";
import { writeFileSync } from "node:fs";
import path from "node:path";
import { fileURLToPath } from "node:url";

const repo = path.resolve(path.dirname(fileURLToPath(import.meta.url)), "..");
const argv = process.argv.slice(2);
const saveAt = argv.indexOf("--save");
const save = saveAt >= 0 ? argv.splice(saveAt, 2)[1] : undefined;
const [name, json] = argv;
if (!name) { console.error("usage: mcp-call.mjs <tool> ['<json>'] [--save file.png] | --list"); process.exit(2); }

const bridge = spawn(path.join(repo, "Scripts/photonz-mcp.sh"), [], {
  env: { ...process.env, PHOTONZ_APP: process.env.PHOTONZ_APP ?? "probe" },
  stdio: ["pipe", "pipe", "ignore"],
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
function rpc(method, params, patience = 590_000) {
  const id = nextID++;
  bridge.stdin.write(JSON.stringify({ jsonrpc: "2.0", id, method, params }) + "\n");
  return new Promise((resolve, reject) => {
    const timer = setTimeout(() => reject(new Error(`${method} timed out`)), patience);
    waiting.set(id, (message) => { clearTimeout(timer); resolve(message); });
  });
}

let code = 0;
try {
  await rpc("initialize", { protocolVersion: "2025-06-18", capabilities: {}, clientInfo: { name: "mcp-call", version: "1" } });
  if (name === "--list") {
    const listed = await rpc("tools/list", {});
    for (const tool of listed.result?.tools ?? []) {
      console.log(`${tool.name}: ${tool.description}\n  args: ${JSON.stringify(tool.inputSchema.properties)}\n`);
    }
  } else {
    const answer = await rpc("tools/call", { name, arguments: json ? JSON.parse(json) : {} });
    if (answer.error) { console.log(answer.error.message); code = 1; }
    let pictures = 0;
    for (const part of answer.result?.content ?? []) {
      if (part.type === "text") console.log(part.text);
      if (part.type === "image") {
        const file = pictures === 0 && save ? save : `/tmp/mcp-${name}-${Date.now()}-${pictures}.png`;
        writeFileSync(file, Buffer.from(part.data, "base64"));
        console.log(`picture: ${file}`);
        pictures += 1;
      }
    }
    if (answer.result?.isError) code = 1;
  }
} catch (error) {
  console.log(String(error.message ?? error));
  code = 1;
}
bridge.kill();
// Exit only once stdout has drained: process.exit straight away cut a piped
// answer off at 65,536 bytes (list_music_takes on a video with 108 takes, 2026-11-29).
process.stdout.write('', () => process.exit(code));
