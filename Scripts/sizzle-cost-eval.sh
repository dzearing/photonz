#!/bin/zsh
# What a sizzle reel costs an agent, measured end to end: the reel-cost eval
# (queue task a-sizzle-reel-made-in-photonz-itself-not-as-an-h).
#
#   Scripts/sizzle-cost-eval.sh <way> <skill folder> <out dir> [shot.png ...]
#
#   way   native   build it in Photonz with the skill's own recipe
#         html     build it with the 3D web page kit (Scripts/sizzle-eval/html-kit,
#                  copied into the session's skill as demo-reel/)
#         asis     the skill folder as given, no instruction about the way
#
# Starts a NEW `claude -p` session in an empty folder, with the Photonz MCP
# server reaching the loop's probe (never the person's app), a COPY of the
# skill folder to read and the screenshots to use, and asks for the brief
# (SIZZLE_BRIEF, default a 30 second Ghoztty reel). It sends that one prompt
# and no other, so a reel that needed a follow-up shows as a reel that is not
# there. It writes, under <out dir>:
#
#   transcript.jsonl   the session's own stream (every call and answer)
#   cost.json          tokens in and out, cost, tool calls by name, wall
#                      time, turns, whether reel.mp4 exists
#   reel.mp4           the reel the agent exported (if it did)
#
# Bounded: the session is stopped after SIZZLE_MINUTES (default 45).
set -u
WAY="${1:?way: native, html or asis}"
SKILL="${2:?skill folder}"
OUT="${3:?out dir}"
shift 3
SHOTS=("$@")
REPO="${0:A:h:h}"
BRIEF="${SIZZLE_BRIEF:-make a 30 second sizzle reel of Ghoztty's features}"
PRODUCT="${SIZZLE_PRODUCT:-Ghoztty, a Mac terminal app}"
MINUTES="${SIZZLE_MINUTES:-45}"
mkdir -p "$OUT"
OUT="${OUT:A}"
rm -f "$OUT/reel.mp4"
WORK="$(mktemp -d /tmp/sizzle-cost-eval.XXXXXX)"
trap 'rm -rf "$WORK"' EXIT
cp -R "$SKILL" "$WORK/photonz-skill"
mkdir -p "$WORK/session" "$WORK/shots"
i=0
for s in "${SHOTS[@]}"; do i=$((i+1)); cp "$s" "$WORK/shots/screenshot-$i.png"; done
# The 3D web page kit left the skill on 2026-12-08; the html way puts it back
# into the session's copy, where the baseline agents found it.
[[ "$WAY" == html ]] && cp -R "$REPO/Scripts/sizzle-eval/html-kit" "$WORK/photonz-skill/demo-reel"

case "$WAY" in
  native) HOW="Build it in Photonz with the skill's own reel recipe, the way the skill says to." ;;
  html)   HOW="Build it with the skill's 3D web page kit in demo-reel/ (read its README.md): the screenshots cut into pieces on a page you write, rendered frame by frame and put together with the music. You may use Photonz for the music and to watch the result." ;;
  asis)   HOW="" ;;
  *) echo "unknown way: $WAY" >&2; exit 2 ;;
esac

PROMPT="You have the Photonz skill. Its folder is $WORK/photonz-skill: read its SKILL.md first, then whatever it tells you to read for this kind of work.

The person asks: \"$BRIEF\"

The product is $PRODUCT. Its screenshots are the PNG files in $WORK/shots (read them to see them). There is no music yet. $HOW

Finish by exporting the reel as an MP4 to $OUT/reel.mp4. Nobody will answer questions: decide everything yourself and finish."

MCP_CONFIG="{\"mcpServers\":{\"photonz\":{\"type\":\"stdio\",\"command\":\"$REPO/Scripts/photonz-mcp.sh\",\"args\":[],\"env\":{\"PHOTONZ_APP\":\"probe\"}}}}"
ALLOWED=(mcp__photonz Read Glob Grep)
[[ "$WAY" != native ]] && ALLOWED+=(Bash Edit)
ALLOWED+=(Write)

cd "$WORK/session" || exit 1
START=$(date +%s)
perl -e 'alarm shift; exec @ARGV' $((MINUTES * 60)) claude -p "$PROMPT" \
  --strict-mcp-config --mcp-config "$MCP_CONFIG" \
  --allowedTools "${ALLOWED[@]}" \
  --disallowedTools Skill WebFetch WebSearch Agent \
  --add-dir "$WORK" --add-dir "$OUT" \
  --output-format stream-json --verbose > "$OUT/transcript.jsonl" 2> "$OUT/session.err"
STATUS=$?
END=$(date +%s)
cd "$REPO"
node - "$OUT" "$((END - START))" "$STATUS" "$WAY" <<'EOF'
const fs = require('fs'), path = require('path');
const [out, seconds, status, way] = process.argv.slice(2);
const lines = fs.readFileSync(path.join(out, 'transcript.jsonl'), 'utf8').split('\n').filter(Boolean);
const calls = {}; let result = null; let refused = 0; let assistantTurns = 0;
// Calls the person's own terminal setup asks every session for (the Ghoztty
// status banner a UserPromptSubmit hook requests), not the reel: counted, and
// reported apart so the reel's own count can be read beside it.
let hostCalls = 0;
const usage = { input: 0, cacheRead: 0, cacheWrite: 0, output: 0 };
const seen = new Set();
for (const l of lines) {
  let m; try { m = JSON.parse(l); } catch { continue; }
  if (m.type === 'assistant') {
    assistantTurns++;
    const msg = m.message || {};
    if (msg.id && !seen.has(msg.id) && msg.usage) {
      seen.add(msg.id);
      usage.input += msg.usage.input_tokens || 0;
      usage.cacheRead += msg.usage.cache_read_input_tokens || 0;
      usage.cacheWrite += msg.usage.cache_creation_input_tokens || 0;
      usage.output += msg.usage.output_tokens || 0;
    }
    for (const part of msg.content || []) if (part.type === 'tool_use') {
      if (part.name === 'Bash' && /ghoztty\/hooks\//.test(part.input?.command || '')) hostCalls++;
      let name = part.name.replace(/^mcp__photonz__/, '');
      if (name === 'run_command' && part.input?.command) name += ' ' + part.input.command;
      calls[name] = (calls[name] || 0) + 1;
    }
  }
  if (m.type === 'user') for (const part of m.message?.content || []) if (part.type === 'tool_result' && part.is_error) refused++;
  if (m.type === 'result') result = m;
}
const total = Object.values(calls).reduce((a, b) => a + b, 0);
const u = result?.usage;
const cost = {
  way, seconds: Number(seconds), exit: Number(status), timedOut: Number(status) === 142,
  toolCalls: total, refusedCalls: refused, hostCalls, reelCalls: total - hostCalls,
  calls: Object.fromEntries(Object.entries(calls).sort((a, b) => b[1] - a[1])),
  tokens: u ? {
    input: (u.input_tokens || 0) + (u.cache_read_input_tokens || 0) + (u.cache_creation_input_tokens || 0),
    output: u.output_tokens || 0,
  } : { input: usage.input + usage.cacheRead + usage.cacheWrite, output: usage.output, fromTurns: true },
  costUSD: result?.total_cost_usd ?? null, turns: result?.num_turns ?? null,
  followUpPrompts: 0,
  reel: fs.existsSync(path.join(out, 'reel.mp4')),
  finalWords: (result?.result || '').slice(-1200),
};
fs.writeFileSync(path.join(out, 'cost.json'), JSON.stringify(cost, null, 2) + '\n');
console.log(JSON.stringify({ ...cost, finalWords: undefined }, null, 2));
EOF
