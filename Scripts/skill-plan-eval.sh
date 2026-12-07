#!/bin/zsh
# What a fresh agent plans to build from a copy of the Photonz skill alone:
# the skill-currency eval (queue task the-photonz-skill-an-agent-uses-is-always-curren).
#
#   Scripts/skill-plan-eval.sh <skill folder> <out dir> [brief]
#
# Starts a new `claude -p` session in an empty folder with no MCP servers, no
# skills of its own (the Skill tool is off, so the person's installed copy is
# never read) and only Read, Glob and Grep, points it at a COPY of <skill
# folder>, and asks for the reel as the ordered list of Photonz tool calls it
# would make. Writes plan.jsonl (one call a line), the session's own output,
# and score.json: which of the newest tools the plan reaches for (real light,
# camera moves, modern transitions, device frames, Lift Out, pieces moving in
# 3D) against the old ways (the HTML kit, flat slides). It never runs Photonz,
# so it measures what the skill teaches, not what the app renders.
set -u
SKILL="${1:?skill folder}"
OUT="${2:?out dir}"
BRIEF="${3:-make a 30 second sizzle reel of Ghoztty's features}"
mkdir -p "$OUT"
OUT="${OUT:A}"
WORK="$(mktemp -d /tmp/skill-plan-eval.XXXXXX)"
trap 'rm -rf "$WORK"' EXIT
cp -R "$SKILL" "$WORK/photonz-skill"
mkdir -p "$WORK/session"

PROMPT="You are an agent with the Photonz skill installed. Its folder is $WORK/photonz-skill: read its SKILL.md first, then whatever it tells you to read for this kind of work, exactly as you would before building.

The person asks: \"$BRIEF\"

Photonz is open, with an empty video ready for you. Its History holds four screenshots of Ghoztty, a Mac terminal app, newest first: 0 a window split into three panes, 1 a viewer pane beside a shell showing a project README, 2 the status banner at the top of a pane naming the task and its progress, 3 the command palette open over a pane. There is no music yet. Assume every answer comes back as the skill says it does.

You cannot call Photonz in this session. Instead, write the whole build as the ordered list of Photonz tool calls you would make, from the first call to the export: one call a line, each line one JSON object {\"tool\": \"<tool name>\", \"args\": {<the arguments you would pass>}, \"why\": \"<a few words>\"}. For a menu command write it as run_command with its command. Put the list between a line BEGIN-CALLS and a line END-CALLS and write nothing else after END-CALLS."

cd "$WORK/session" || exit 1
START=$(date +%s)
perl -e 'alarm shift; exec @ARGV' 560 claude -p "$PROMPT" \
  --strict-mcp-config --mcp-config '{"mcpServers":{}}' \
  --allowedTools Read Glob Grep \
  --disallowedTools Skill Bash Write Edit NotebookEdit WebFetch WebSearch Agent \
  --add-dir "$WORK/photonz-skill" \
  --output-format json > "$OUT/session.json" 2> "$OUT/session.err"
STATUS=$?
END=$(date +%s)
cd "$OLDPWD" 2>/dev/null || cd /
node - "$OUT" "$((END - START))" "$STATUS" <<'EOF'
const fs = require('fs'), path = require('path');
const [out, seconds, status] = process.argv.slice(2);
let session = {};
try { session = JSON.parse(fs.readFileSync(path.join(out, 'session.json'), 'utf8')); } catch {}
const text = session.result || '';
const body = (text.split('BEGIN-CALLS')[1] || '').split('END-CALLS')[0] || '';
const calls = [];
for (const line of body.split('\n')) {
  const t = line.trim().replace(/,$/, '');
  if (!t.startsWith('{')) continue;
  try { calls.push(JSON.parse(t)); } catch {}
}
fs.writeFileSync(path.join(out, 'plan.jsonl'), calls.map(c => JSON.stringify(c)).join('\n') + '\n');
const str = c => JSON.stringify(c.args || {});
const cmd = c => c.tool === 'run_command' ? (c.args?.command || '') : '';
const has = f => calls.filter(f).length;
const modern = ['whipPan', 'zoomThrough', 'spin', 'flash', 'lightLeak', 'lightSweep', 'circleReveal', 'slide'];
const newest = {
  realLight: has(c => c.tool === 'set_light' && ['spot', 'bulb', 'sun', 'window'].includes(c.args?.kind)),
  lightAtmosphere: has(c => c.tool === 'set_light' && /"(shafts|dust|haze|window|shimmer|bounce)"/.test(str(c))),
  cameraMoves: has(c => c.tool === 'set_camera' && c.args?.move),
  cameraKeys: has(c => c.tool === 'set_camera' && !c.args?.move),
  modernTransitions: has(c => c.tool === 'set_transition' && modern.includes(c.args?.kind)),
  deviceFrames: has(c => c.tool === 'set_device'),
  liftOut: has(c => cmd(c) === 'lift_out'),
  piecesIn3D: has(c => ['rebuild_as_pieces', 'pull_apart', 'compose_shot', 'click_it'].includes(cmd(c)) || c.tool === 'move_piece'),
  extrude: has(c => c.tool === 'extrude'),
  pointer: has(c => c.tool === 'add_pointer' || cmd(c) === 'click_it'),
  music: has(c => c.tool === 'make_music' || c.tool === 'place_music_preset'),
  watched: has(c => c.tool === 'watch_video'),
};
const oldWays = {
  htmlKit: /render\.mjs|reel-example|demo-reel|ffmpeg/.test(text) ? 1 : 0,
  plainStillsOnly: has(c => c.tool === 'add_clip') > 0 && newest.piecesIn3D + newest.liftOut + newest.deviceFrames === 0 ? 1 : 0,
};
const reached = Object.entries(newest).filter(([k, v]) => v > 0 && !['music', 'watched', 'cameraKeys'].includes(k)).map(([k]) => k);
const score = {
  seconds: Number(seconds), exit: Number(status), calls: calls.length,
  tools: [...new Set(calls.map(c => c.tool === 'run_command' ? 'run_command ' + cmd(c) : c.tool))],
  newest, oldWays, newestReached: reached.length, of: 9,
  tokens: session.usage ? { input: (session.usage.input_tokens || 0) + (session.usage.cache_read_input_tokens || 0) + (session.usage.cache_creation_input_tokens || 0), output: session.usage.output_tokens } : null,
  costUSD: session.total_cost_usd ?? null, turns: session.num_turns ?? null,
};
fs.writeFileSync(path.join(out, 'score.json'), JSON.stringify(score, null, 2) + '\n');
console.log(JSON.stringify(score, null, 2));
EOF
