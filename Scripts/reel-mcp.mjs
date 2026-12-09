// A small client for the Photonz MCP bridge, for reel scripts that drive the
// probe the way an agent does (Scripts/lit-on-screen-reel.mjs).
//
//   import { connect } from "./reel-mcp.mjs";
//   const photonz = await connect("my-reel");
//   const made = await photonz.must("new_video", { width: 1920, height: 1080, seconds: 30 });
//   const { image } = await photonz.call("video_frame", { document, seconds: 2 });
//   photonz.close();
import { spawn } from "node:child_process";
import path from "node:path";
import { fileURLToPath } from "node:url";

const repo = path.resolve(path.dirname(fileURLToPath(import.meta.url)), "..");

export async function connect(clientName = "reel", app = "probe") {
  const bridge = spawn(path.join(repo, "Scripts/photonz-mcp.sh"), [], {
    env: { ...process.env, PHOTONZ_APP: app },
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
  async function call(name, args = {}, patience) {
    const answer = await rpc("tools/call", { name, arguments: args }, patience);
    const parts = answer.result?.content ?? [];
    const text = parts.find((part) => part.type === "text")?.text ?? "";
    if (answer.error || answer.result?.isError) throw new Error(`${name} ${JSON.stringify(args).slice(0, 300)}: ${answer.error?.message ?? text}`);
    const image = parts.find((part) => part.type === "image");
    let json; try { json = JSON.parse(text); } catch { json = text; }
    return { json, image };
  }
  await rpc("initialize", { protocolVersion: "2025-06-18", capabilities: {}, clientInfo: { name: clientName, version: "1" } });
  return {
    call,
    must: async (name, args, patience) => (await call(name, args, patience)).json,
    close: () => bridge.kill(),
  };
}

/** The id a make-something tool answered with. */
export const idOf = (made) => made?.layer ?? made?.id ?? made?.clip ?? made?.layers?.[0];
