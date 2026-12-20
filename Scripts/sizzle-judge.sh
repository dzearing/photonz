#!/bin/zsh
# A blind judge for sizzle reels: the score half of the reel-cost eval
# (queue task a-sizzle-reel-made-in-photonz-itself-not-as-an-h).
#
#   Scripts/sizzle-judge.sh <out dir> <name>=<reel.mp4> [<name>=<reel.mp4> ...]
#
# For each reel it makes a 20-frame contact sheet (one frame every length/20)
# and a strip of the hard cuts ffmpeg finds, deals them out under shuffled
# labels F1, F2, ... so the judge never sees a name or a path, and asks a NEW
# `claude -p` session, with nothing but Read, to score each film out of 10 on
# lighting, materials, camera, pacing, type and polish, plus overall. Writes
# judge.json: the scores mapped back to the names, the judge's one fix per
# film, and the label each name had.
set -u
OUT="${1:?out dir}"; shift
mkdir -p "$OUT"; OUT="${OUT:A}"
WORK="$(mktemp -d /tmp/sizzle-judge.XXXXXX)"
trap 'rm -rf "$WORK"' EXIT
NAMES=(); FILES=()
for pair in "$@"; do NAMES+=("${pair%%=*}"); FILES+=("${pair#*=}"); done
ORDER=($(node -e 'const n=+process.argv[1];const a=[...Array(n).keys()];for(let i=n-1;i>0;i--){const j=Math.floor(Math.random()*(i+1));[a[i],a[j]]=[a[j],a[i]]}console.log(a.map(x=>x+1).join(" "))' ${#NAMES[@]}))
MAP="{"
DESC=""
for ((k = 1; k <= ${#ORDER[@]}; k++)); do
  idx=${ORDER[$k]}
  f="${FILES[$idx]}"
  label="F$k"
  len=$(ffprobe -v error -show_entries format=duration -of csv=p=0 "$f")
  rate=$(node -e "console.log((20/Math.max(1,$len)).toFixed(4))")
  ffmpeg -loglevel error -y -i "$f" -vf "fps=$rate,scale=480:-2,tile=5x4" -frames:v 1 -update 1 "$WORK/$label-sheet.png"
  # Scene change over 0.15, one cut per 0.3 s. At 0.3 (until 2026-12-12) it
  # found 4 of the 13 hard cuts in Lamplighter pass 4 (alike dark framings of
  # glass panes), so both judges read its first 14 s as one shot; at 0.15 it
  # finds 10 of them, while Pixel 11's 30 s film goes from 10 cuts to 12.
  cuts=$(ffmpeg -hide_banner -i "$f" -vf "select='gt(scene,0.15)',showinfo" -f null - 2>&1 | grep -o 'pts_time:[0-9.]*' | cut -d: -f2 | awk '$1 - last >= 0.3 || NR == 1 {printf "%.1f ", $1; last = $1}')
  loud=$(ffmpeg -hide_banner -i "$f" -af ebur128 -f null - 2>&1 | grep -E '^\s+I:' | tail -1 | awk '{print $2}')
  # A finished film's sound is AAC at 250 kbps or more, encoded once: a second
  # pass at 160 put noise over the loud parts (queue/reel-lessons.md). Said,
  # not scored: a reference film off the web is under it too.
  abr=$(ffprobe -v error -select_streams a:0 -show_entries stream=bit_rate -of csv=p=0 "$f" | tr -dc 0-9)
  if [[ -n "$abr" && "$abr" -lt 250000 ]]; then
    print -u2 "SOUND: ${NAMES[$idx]} carries its sound at $((abr / 1000)) kbps; a finished film has 250 or more, encoded once."
  fi
  DESC+="$label: $(printf %.1f $len) s long; hard cuts at: ${cuts:-none}; integrated loudness ${loud:-silent} LUFS. Sheet: $WORK/$label-sheet.png (20 frames left to right, top to bottom, evenly spaced through the film).
"
  MAP+="\"$label\":\"${NAMES[$idx]}\","
done
MAP="${MAP%,}}"

PROMPT="You are judging short product sizzle reels for a Mac app, blind. You do not know who made them or how. For each film below, Read its contact sheet image, then score it out of 10 on: lighting (does light shape the shots, or is it flat), materials (do surfaces read as real glass, metal, paper, or as flat screenshots), camera (purposeful moves, depth, framing), pacing (does it build and land, cuts on a rhythm), type (headline type: size, legibility, hierarchy, motion), polish (nothing broken, cropped wrong, blank or glitchy), and overall (would this pass as a real launch film). Be strict: 8 means it could ship from a good studio, 5 is competent but plain, 2 is broken.

$DESC
Answer with ONLY a JSON object, no prose around it: {\"F1\": {\"lighting\": n, \"materials\": n, \"camera\": n, \"pacing\": n, \"type\": n, \"polish\": n, \"overall\": n, \"fix\": \"the one change that would help this film most\"}, ...} for every film."

cd "$WORK"
perl -e 'alarm shift; exec @ARGV' 600 claude -p "$PROMPT" --strict-mcp-config --mcp-config '{"mcpServers":{}}' \
  --allowedTools Read --disallowedTools Skill Bash Write Edit Agent WebFetch WebSearch \
  --add-dir "$WORK" --output-format json > "$OUT/judge-session.json" 2> "$OUT/judge.err"
cp "$WORK"/*-sheet.png "$OUT/" 2>/dev/null
cd "$OLDPWD" 2>/dev/null || cd /
node - "$OUT" "$MAP" <<'EOF'
const fs = require('fs'), path = require('path');
const [out, mapText] = process.argv.slice(2);
const map = JSON.parse(mapText);
const s = JSON.parse(fs.readFileSync(path.join(out, 'judge-session.json'), 'utf8'));
const text = s.result || '';
const json = JSON.parse(text.slice(text.indexOf('{'), text.lastIndexOf('}') + 1));
const byName = {};
for (const [label, name] of Object.entries(map)) byName[name] = { label, ...json[label] };
const result = { labels: map, scores: byName };
fs.writeFileSync(path.join(out, 'judge.json'), JSON.stringify(result, null, 2) + '\n');
console.log(JSON.stringify(result, null, 2));
EOF
