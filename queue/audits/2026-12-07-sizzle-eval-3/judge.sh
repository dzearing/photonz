#!/bin/zsh
# judge.sh <round dir> <session tag>: a blind craft judge over every reel.mp4 in the round,
# on the nine ingredients of the product-shots study plus pacing, type, sound and "not a slideshow".
set -u
R="${1:?round}"; TAG="${2:-a}"; REPO=/Users/dzearing/git/photonz
J="$R/judge-$TAG"; mkdir -p "$J/f"
typeset -A BRIEF
BRIEF[1]="tldraw, a free infinite whiteboard. Top of its homepage, sound on, for people on product teams who have never tried it. 30 s."
BRIEF[2]="regex101, an online regular expression tester. Developers scrolling a social feed; plays muted and repeats. 15 s."
BRIEF[3]="Song Maker (Chrome Music Lab), a grid where anyone makes a song. Opens a workshop for primary school music teachers, big screen, sound on. 30 s."
BRIEF[4]="Photopea, a free photo editor in the browser. YouTube pre-roll for students who cannot afford paid design software, sound on. 60 s."
BRIEF[5]="Mermaid Live Editor, diagrams from a few lines of text. Opens a five minute lightning talk at a developer conference, sound on. 15 s."
BRIEF[6]="Photonz, a Mac photo, screenshot and video editor. Its App Store page, sound on, for Mac people who make screenshots and recordings every day. 60 s."
BRIEF[7]="${BRIEF[1]}"
NS=(); for d in "$R"/<->(N/); do [[ -f "$d/reel.mp4" ]] && NS+=("${d:t}"); done
LETTERS=(A B C D E F G H)
ORDER=($(node -e 'const a=process.argv.slice(1);for(let i=a.length-1;i>0;i--){const j=Math.floor(Math.random()*(i+1));[a[i],a[j]]=[a[j],a[i]]}console.log(a.join(" "))' $NS))
MAP="{"; DESC=""
for ((k = 1; k <= ${#ORDER[@]}; k++)); do
  n=${ORDER[$k]}; L=${LETTERS[$k]}; f="$R/$n/reel.mp4"
  len=$(ffprobe -v error -show_entries format=duration -of csv=p=0 "$f")
  rate=$(node -e "console.log((16/Math.max(1,$len)).toFixed(4))")
  ffmpeg -loglevel error -y -i "$f" -vf "fps=$rate,scale=480:-2,tile=4x4" -frames:v 1 -update 1 "$J/f/$L-sheet.jpg"
  for p in 15 45 74 95; do t=$(node -e "console.log(($len*$p/100).toFixed(2))"); ffmpeg -loglevel error -y -ss $t -i "$f" -frames:v 1 -vf scale=1280:-2 "$J/f/$L-at$p.jpg"; done
  cuts=$(ffmpeg -hide_banner -i "$f" -vf "select='gt(scene,0.3)',showinfo" -f null - 2>&1 | grep -o 'pts_time:[0-9.]*' | cut -d: -f2 | awk '{printf "%.1f ", $1}')
  loud=$(ffmpeg -hide_banner -i "$f" -af ebur128 -f null - 2>&1 | grep -E '^\s+I:' | tail -1 | awk '{print $2}')
  DESC+="Film $L: ${BRIEF[$n]} It runs $(printf %.1f $len) s; hard cuts at ${cuts:-none}; loudness ${loud:-silent} LUFS. Frames: $J/f/$L-sheet.jpg (16 frames, evenly spaced, left to right, top to bottom) and $J/f/$L-at15.jpg, -at45, -at74, -at95 (full size at 15, 45, 74 and 95 per cent of its length).
"
  MAP+="\"$L\":\"$n\","
done
MAP="${MAP%,}}"
cp "$REPO/docs/design/sizzle-reel-guidance.md" "$J/board.md"
sed -n '23,39p' "$REPO/queue/audits/2026-12-01-product-shots-study.md" > "$J/ingredients.md"
cp /tmp/sizzle-eval-2/judge/refs/*.jpg "$J/f/"
REFS=$(ls "$J"/f/*.jpg | grep -v -E '/[A-H]-' | tr '\n' ' ')
PROMPT="You are a blind judge of short product films (sizzle reels). You do not know who made them or how; never guess. Read $J/board.md (what sixteen launch films measured share) and $J/ingredients.md (the nine ingredients of a product shot that looks rendered, from a studio reference). Then Read these reference frames from real launch films: $REFS

Then, for each film, Read its sheet and its four full-size frames, and score it 0 to 5 on each quality, the references being 5: Pointer, Tilt and camera, Depth of field, Light, Materials, Button press, Spring timing, Set, Clean UI, Pacing, Type, Sound (judge from the loudness and what the picture implies; n/a for a film that plays muted), Not a slideshow (does it take the product apart and move it with purpose, or show screenshots with words). Write \"n/a\" only where the film's own brief leaves no place for a quality. Be strict: 5 is the reference, 3 is competent, 1 is missing or broken. Then, as the viewer its brief names, knowing nothing, write in one sentence what the film told you.

$DESC
Answer with ONLY a JSON object, no prose: {\"A\": {\"scores\": {\"Pointer\": n, ...}, \"message\": \"...\", \"best\": [\"moment: why\", ...two], \"worst\": [\"moment: why\", ...three]}, ...} for every film."
cd "$J"
perl -e 'alarm shift; exec @ARGV' 900 claude -p "$PROMPT" --strict-mcp-config --mcp-config '{"mcpServers":{}}' \
  --allowedTools Read --disallowedTools Skill Bash Write Edit Agent WebFetch WebSearch \
  --add-dir "$J" --output-format json > "$J/session.json" 2> "$J/err.txt"
node - "$J" "$MAP" <<'JS'
const fs=require('fs'),path=require('path');const [j,mapText]=process.argv.slice(2);const map=JSON.parse(mapText);
const s=JSON.parse(fs.readFileSync(path.join(j,'session.json'),'utf8'));const t=s.result||'';
const o=JSON.parse(t.slice(t.indexOf('{'),t.lastIndexOf('}')+1));const by={};
for(const [L,n] of Object.entries(map)){const r=o[L];const v=Object.values(r.scores).filter(x=>typeof x==='number');r.average=+(v.reduce((a,b)=>a+b,0)/v.length).toFixed(2);r.min=Math.min(...v);by[n]={label:L,...r};}
fs.writeFileSync(path.join(j,'scores.json'),JSON.stringify({labels:map,scores:by},null,1));
for(const n of Object.keys(by).sort())console.log(n,by[n].label,by[n].average,'min',by[n].min);
JS
