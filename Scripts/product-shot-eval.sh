#!/bin/zsh
# Whether a fresh agent can build a still product shot from the skill alone
# (queue task things-to-light-beyond-a-laptop-pedestals-sphere).
#
#   Scripts/product-shot-eval.sh <skill folder> <out dir> <app picture.png>
#
# Starts a NEW `claude -p` session in an empty folder, with the Photonz MCP
# server reaching the loop's probe (never the person's app), a COPY of the
# skill folder and the app's picture, and sends one prompt (SHOT_BRIEF,
# default: the app's window on a glass pedestal, a studio all round, velvet
# behind). Nobody answers its questions. It writes, under <out dir>:
#
#   transcript.jsonl   the session's own stream (every call and answer)
#   calls.json         tool calls by name, refusals, seconds, whether shot.png exists
#   shot.png           the picture the agent exported (if it did)
#
# Bounded: the session is stopped after SHOT_MINUTES (default 9).
set -u
SKILL="${1:?skill folder}"
OUT="${2:?out dir}"
PICTURE="${3:?the app picture}"
REPO="${0:A:h:h}"
BRIEF="${SHOT_BRIEF:-make a still product shot of this app: its window standing on a glass pedestal in a studio, with velvet cloth behind it}"
MINUTES="${SHOT_MINUTES:-9}"
mkdir -p "$OUT"
OUT="${OUT:A}"
rm -f "$OUT/shot.png"
WORK="$(mktemp -d /tmp/product-shot-eval.XXXXXX)"
trap 'rm -rf "$WORK"' EXIT
cp -R "$SKILL" "$WORK/photonz-skill"
mkdir -p "$WORK/session" "$WORK/pictures"
cp "$PICTURE" "$WORK/pictures/app.png"

PROMPT="You have the Photonz skill. Its folder is $WORK/photonz-skill: read its SKILL.md first, then whatever it tells you to read for this kind of work.

The person asks: \"$BRIEF\"

The app's picture is $WORK/pictures/app.png (read it to see it). Finish by exporting the picture as a PNG to $OUT/shot.png. Nobody will answer questions: decide everything yourself and finish."

MCP_CONFIG="{\"mcpServers\":{\"photonz\":{\"type\":\"stdio\",\"command\":\"$REPO/Scripts/photonz-mcp.sh\",\"args\":[],\"env\":{\"PHOTONZ_APP\":\"probe\"}}}}"

cd "$WORK/session" || exit 1
START=$(date +%s)
perl -e 'alarm shift; exec @ARGV' $((MINUTES * 60)) claude -p "$PROMPT" \
  --strict-mcp-config --mcp-config "$MCP_CONFIG" \
  --allowedTools mcp__photonz Read Glob Grep \
  --disallowedTools Skill WebFetch WebSearch Agent Bash Edit Write \
  --add-dir "$WORK" --add-dir "$OUT" \
  --output-format stream-json --verbose > "$OUT/transcript.jsonl" 2> "$OUT/session.err"
STATUS=$?
END=$(date +%s)
cd "$REPO"
node - "$OUT" "$((END - START))" "$STATUS" <<'EOF'
const fs = require('fs'), path = require('path');
const [out, seconds, status] = process.argv.slice(2);
const lines = fs.readFileSync(path.join(out, 'transcript.jsonl'), 'utf8').split('\n').filter(Boolean);
const calls = {}, refusals = [];
let result = null;
for (const l of lines) {
  let m; try { m = JSON.parse(l); } catch { continue; }
  if (m.type === 'assistant') for (const part of m.message?.content || []) if (part.type === 'tool_use') {
    let name = part.name.replace(/^mcp__photonz__/, '');
    if (name === 'run_command' && part.input?.command) name += ' ' + part.input.command;
    calls[name] = (calls[name] || 0) + 1;
  }
  if (m.type === 'user') for (const part of m.message?.content || []) if (part.type === 'tool_result' && part.is_error) {
    const text = Array.isArray(part.content) ? part.content.map(c => c.text || '').join(' ') : String(part.content);
    refusals.push(text.slice(0, 300));
  }
  if (m.type === 'result') result = m;
}
const summary = {
  seconds: Number(seconds), exit: Number(status), timedOut: Number(status) === 142,
  calls: Object.fromEntries(Object.entries(calls).sort((a, b) => b[1] - a[1])), refusals,
  costUSD: result?.total_cost_usd ?? null, turns: result?.num_turns ?? null,
  shot: fs.existsSync(path.join(out, 'shot.png')),
  finalWords: (result?.result || '').slice(-1500),
};
fs.writeFileSync(path.join(out, 'calls.json'), JSON.stringify(summary, null, 2) + '\n');
console.log(JSON.stringify(summary, null, 2));
EOF
