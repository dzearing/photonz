#!/usr/bin/env node
// Several agents making a new document at the same moment are each told the
// id of the document THEY made (queue task
// two-agents-making-a-video-at-the-same-moment-eac).
//
// Each agent is its own MCP bridge process, the way two agents on one Mac
// are. Per round, every agent sends new_video with a length nobody else asked
// for (or new_picture with a width nobody else asked for) at the same moment.
// Every answer must name a different document, and the document each answer
// names must be the size and length THAT agent asked for, both in the answer
// and in list_documents afterwards. Until 2026-12-07 four at once could all be
// told the same id: the tool took the first new window to appear, whoever's
// it was.
//
//   node Scripts/agent-new-race-drill.mjs [--agents 4] [--rounds 3]
//
// Needs the probe (Scripts/build-app.sh --probe); the bridge starts it in the
// background. Closes nothing: the videos it made stay open in the probe.
// Exits 1 if any round handed an agent a document that was not its own.
import { spawn } from "node:child_process";
import path from "node:path";
import { fileURLToPath } from "node:url";

const repo = path.resolve(path.dirname(fileURLToPath(import.meta.url)), "..");
const argv = process.argv.slice(2);
function option(name, fallback) {
  const at = argv.indexOf(name);
  return at >= 0 ? Number(argv[at + 1]) : fallback;
}
const agents = option("--agents", 4);
const rounds = option("--rounds", 3);

// One tool call through its own bridge, as a separate agent makes it.
function call(name, args) {
  return new Promise((resolve) => {
    const child = spawn(process.execPath, [path.join(repo, "Scripts/mcp-call.mjs"), name, JSON.stringify(args)],
                        { env: { ...process.env, PHOTONZ_APP: process.env.PHOTONZ_APP ?? "probe" },
                          stdio: ["ignore", "pipe", "ignore"] });
    let out = "";
    child.stdout.on("data", (chunk) => { out += chunk; });
    const timer = setTimeout(() => child.kill("SIGKILL"), 120_000);
    child.on("close", (code) => {
      clearTimeout(timer);
      let json;
      try { json = JSON.parse(out); } catch { json = undefined; }
      resolve({ code, text: out.trim(), json });
    });
  });
}

let failures = 0;
const lines = [];
function check(ok, line) {
  lines.push(`${ok ? "ok  " : "FAIL"} ${line}`);
  console.log(`${ok ? "ok  " : "FAIL"} ${line}`);
  if (!ok) failures += 1;
}

// Warm the bridge and the app first, so round one is not one agent waiting
// for the app to start while the others queue behind it.
const warm = await call("list_documents", {});
if (warm.code !== 0) { console.log(`The probe did not answer: ${warm.text}`); process.exit(1); }

async function round(kind, index) {
  // Distinct asks per agent, different every round, so no two documents the
  // drill makes are alike and an answer that names somebody else's shows it.
  const asks = Array.from({ length: agents }, (_, a) => kind === "video"
    ? { tool: "new_video", args: { seconds: 5 + index * agents + a, width: 1280, height: 720 },
        expect: { width: 1280, height: 720, durationSeconds: 5 + index * agents + a } }
    : { tool: "new_picture", args: { width: 400 + 10 * (index * agents + a), height: 300 },
        expect: { width: 400 + 10 * (index * agents + a), height: 300 } });
  const answers = await Promise.all(asks.map((ask) => call(ask.tool, ask.args)));
  const ids = answers.map((answer) => (kind === "video" ? answer.json?.video : answer.json)?.id);
  const listed = (await call("list_documents", {})).json ?? [];
  const docs = Array.isArray(listed) ? listed : (listed.documents ?? []);
  const byID = new Map(docs.map((doc) => [doc.id, doc]));
  check(new Set(ids).size === ids.length && ids.every(Boolean),
        `${kind} round ${index + 1}: ${agents} at once answered ${ids.join(", ")}`);
  answers.forEach((answer, a) => {
    const ask = asks[a];
    const said = kind === "video" ? answer.json?.video : answer.json;
    const doc = byID.get(ids[a]);
    const matches = (it) => it && Object.entries(ask.expect).every(([key, value]) => Math.abs((it[key] ?? NaN) - value) < 0.01);
    const shape = (it) => it ? `${it.width}x${it.height}${it.durationSeconds ? ` ${it.durationSeconds}s` : ""}` : "nothing";
    check(answer.code === 0 && matches(said) && matches(doc),
          `${kind} round ${index + 1}, agent ${a + 1} asked ${JSON.stringify(ask.args)}: answered ${ids[a]} ` +
          `${shape(said)}, which list_documents has as ${shape(doc)}${answer.code === 0 ? "" : ` (refused: ${answer.text})`}`);
  });
}

for (let index = 0; index < rounds; index += 1) await round("video", index);
for (let index = 0; index < rounds; index += 1) await round("picture", index);

console.log(failures === 0
  ? `==> Every agent was told its own document (${rounds} rounds of ${agents} videos and ${agents} pictures at once).`
  : `==> ${failures} answer(s) named a document that agent did not make.`);
process.exit(failures === 0 ? 0 : 1);
