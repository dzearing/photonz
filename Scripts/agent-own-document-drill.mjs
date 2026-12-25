#!/usr/bin/env node
// An agent call that names no document lands in the document that agent made
// or opened last, not in whatever window is in front (queue task
// an-agent-call-with-no-document-named-lands-in-th).
//
// Two agents, each its own MCP bridge the way two agents on one Mac are, each
// make a video and then call add_shot and add_text with no document, taking
// turns so the other's window is always the newer one. Then a person's own
// picture is opened in the app (`open -g`, as from Finder) and comes in front,
// and both agents call again. A third agent that has made nothing gets the
// window in front, as before.
//
//   node Scripts/agent-own-document-drill.mjs
//
// Needs the probe (Scripts/build-app.sh --probe); the bridge starts it in the
// background. Closes nothing. Exits 1 if a layer landed in the wrong document.
import { execFileSync } from "node:child_process";
import { mkdtempSync } from "node:fs";
import { tmpdir } from "node:os";
import path from "node:path";
import { fileURLToPath } from "node:url";
import { connect } from "./reel-mcp.mjs";

const repo = path.resolve(path.dirname(fileURLToPath(import.meta.url)), "..");
const folder = mkdtempSync(path.join(tmpdir(), "photonz-own-document-"));
let failures = 0;
function check(ok, line) {
  console.log(`${ok ? "ok  " : "FAIL"} ${line}`);
  if (!ok) failures += 1;
}
const pause = (ms) => new Promise((resolve) => setTimeout(resolve, ms));

const watcher = await connect("watcher");
const documents = async () => {
  const listed = await watcher.must("list_documents");
  return Array.isArray(listed) ? listed : listed.documents;
};
const front = async () => (await documents())[0]?.id;
const read = async (id) => JSON.stringify(await watcher.must("read_document", { document: id }));

// A picture for the shots, and the person's own file.
const drawn = (await watcher.must("new_picture", { width: 640, height: 400 })).id;
await watcher.must("add_shape", { document: drawn, shape: "rectangle", frame: { x: 60, y: 60, width: 520, height: 280 }, fill: "#3478F6" });
const shot = path.join(folder, "shot.png");
const persons = path.join(folder, "persons-own-picture.png");
for (const file of [shot, persons]) await watcher.must("export", { document: drawn, format: "png", path: file });

const agents = [];
for (const name of ["ONE", "TWO"]) {
  const agent = { name, link: await connect(`agent-${name}`) };
  agent.id = (await agent.link.must("new_video", { width: 1280, height: 720, seconds: 12 })).video.id;
  agents.push(agent);
}
const [one, two] = agents;
check(one.id !== two.id, `agent ONE made ${one.id}, agent TWO made ${two.id}; in front: ${await front()}`);

async function says(agent, tool, args, words) {
  try { await agent.link.call(tool, args); } catch (refused) { check(false, `agent ${agent.name} ${tool} "${words}" was refused: ${refused.message}`); return; }
  const held = [];
  for (const { id } of await documents()) if ((await read(id)).includes(words)) held.push(id);
  check(held.length === 1 && held[0] === agent.id,
        `agent ${agent.name} (${agent.id}) ${tool} "${words}" with no document landed in ${held.join(", ") || "nothing"}`);
}
async function turn(label, seconds) {
  for (const agent of agents) {
    await says(agent, "add_text", { text: `${agent.name} ${label} words`, x: 100, y: 100 }, `${agent.name} ${label} words`);
    await says(agent, "add_shot", { path: shot, seconds, lengthSeconds: 3, headline: `${agent.name} ${label} shot` },
               `${agent.name} ${label} shot`);
  }
}
await turn("first", 0);

// The person brings their own window to the front.
execFileSync("open", ["-g", "-a", path.join(repo, "dist/Photonz Probe.app"), persons]);
let mine;
for (let tries = 0; tries < 100 && !mine; tries += 1) {
  mine = (await documents()).find((doc) => JSON.stringify(doc).includes("persons-own-picture"));
  if (!mine) await pause(100);
}
check(mine && (await front()) === mine.id, `the person's picture is ${mine?.id}; in front: ${await front()}`);
const before = await read(mine.id);
await turn("second", 4);
check((await front()) === mine.id, `the person's picture is still in front: ${await front()}`);
check((await read(mine.id)) === before, "the person's picture is exactly as they left it");

const newcomer = await connect("newcomer");
const seen = await newcomer.must("read_document");
check(JSON.stringify(seen) === before, `an agent that has made nothing reads the window in front (${mine.id})`);
await newcomer.must("open_document", { path: shot });
const opened = await newcomer.must("read_document");
const shotID = (await documents()).find((doc) => doc.file?.endsWith("/shot.png"))?.id;
check(shotID && JSON.stringify(opened) === (await read(shotID)), `having opened ${shotID}, it reads that one`);

for (const link of [watcher, newcomer, one.link, two.link]) link.close();
console.log(failures === 0 ? "==> Every call with no document landed in its own agent's document."
                           : `==> ${failures} check(s) failed.`);
process.exit(failures === 0 ? 0 : 1);
