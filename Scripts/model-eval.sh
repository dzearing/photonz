#!/bin/zsh
# Whether a fresh agent builds 3D models to size from the Photonz skill alone
# (queue task an-agent-builds-3d-models-accurately-from-the-ph).
#
#   Scripts/model-eval.sh <skill folder> <out dir> [brief id ...]
#
# For each brief (Scripts/model-eval/briefs.mjs: a mug, a gable house, a
# spiral handrail, a mouse, a picture frame, a square-to-round duct; all of
# them unless named) it starts a NEW `claude -p` session in an empty folder
# with only a COPY of <skill folder>, Read/Glob/Grep, and the Photonz MCP
# server reaching the loop's probe (never the person's app). Nobody answers its
# questions. Then it measures what was built, in code, from model_solid's own
# answers (size within 2 percent of the brief, the brief's features present,
# every part closed and facing out) and renders each part from the front, top,
# right and an iso view. It writes, under <out dir>:
#
#   <brief>/transcript.jsonl   the session's own stream (every call and answer)
#   <brief>/score.json         pass, size error, each check, calls, seconds, cost
#   <brief>/N-<view>.png       the four views of each part
#   summary.json               every brief in one table
#
# Bounded: each session is stopped after MODEL_EVAL_SECONDS (default 480);
# MODEL_EVAL_PARALLEL sessions (default 3) share the probe, each in its own
# picture. Quit the probe afterwards: Scripts/probe-app.sh --quit.
#
# Add a brief for every modelling capability you add (runner contract), and run
#   node Scripts/model-eval/measure.mjs --nouns plugin/skills/photonz
# to check no brief's object has leaked into the skill or the tools.
set -u
SKILL="${1:?skill folder}"
OUT="${2:?out dir}"
shift 2
REPO="${0:A:h:h}"
SECONDS_EACH="${MODEL_EVAL_SECONDS:-480}"
PARALLEL="${MODEL_EVAL_PARALLEL:-3}"
mkdir -p "$OUT"
OUT="${OUT:A}"
SKILL="${SKILL:A}"
BRIEFS=("$@")
if (( ${#BRIEFS} == 0 )); then
  BRIEFS=(${(f)"$(node -e "import('$REPO/Scripts/model-eval/briefs.mjs').then(m => console.log(m.briefs.map(b => b.id).join('\n')))")"})
fi
MCP_CONFIG="{\"mcpServers\":{\"photonz\":{\"type\":\"stdio\",\"command\":\"$REPO/Scripts/photonz-mcp.sh\",\"args\":[],\"env\":{\"PHOTONZ_APP\":\"probe\"}}}}"

run_one() {
  local id="$1"
  local dir="$OUT/$id"
  rm -rf "$dir"; mkdir -p "$dir"
  local work; work="$(mktemp -d /tmp/model-eval.XXXXXX)"
  cp -R "$SKILL" "$work/photonz-skill"
  mkdir -p "$work/session"
  local ask; ask="$(node -e "import('$REPO/Scripts/model-eval/briefs.mjs').then(m => console.log(m.briefs.find(b => b.id === '$id').ask))")"
  local prompt="You have the Photonz skill. Its folder is $work/photonz-skill: read its SKILL.md first, then whatever it tells you to read for this kind of work.

The person asks: \"$ask\"

Build it in Photonz as a real 3D model at those sizes, in a new picture of your own. Nobody will answer questions: decide everything yourself, and finish by saying what you built and its size."
  local start=$(date +%s)
  (cd "$work/session" && perl -e 'alarm shift; exec @ARGV' "$SECONDS_EACH" claude -p "$prompt" \
    --strict-mcp-config --mcp-config "$MCP_CONFIG" \
    --allowedTools mcp__photonz Read Glob Grep \
    --disallowedTools Skill WebFetch WebSearch Agent Bash Edit Write NotebookEdit \
    --add-dir "$work" \
    --output-format stream-json --verbose > "$dir/transcript.jsonl" 2> "$dir/session.err")
  local st=$?
  local end=$(date +%s)
  rm -rf "$work"
  perl -e 'alarm shift; exec @ARGV' 240 node "$REPO/Scripts/model-eval/measure.mjs" "$id" "$dir" "$((end - start))" "$st" > "$dir/measure.txt" 2>&1
  cat "$dir/measure.txt"
}

pids=()
for id in $BRIEFS; do
  run_one "$id" &
  pids+=($!)
  while (( ${#pids} >= PARALLEL )); do
    wait "${pids[1]}"; pids=("${pids[@]:1}")
  done
done
for p in $pids; do wait "$p"; done
node "$REPO/Scripts/model-eval/measure.mjs" --summary "$OUT" > /dev/null
node -e "const s=require('$OUT/summary.json'); console.log('==> '+s.passed+' of '+s.briefs+' briefs pass; median size error '+(s.medianSizeError==null?'-':(s.medianSizeError*100).toFixed(1)+'%')+'; '+s.totalCalls+' Photonz calls; \$'+s.totalCostUSD)"
