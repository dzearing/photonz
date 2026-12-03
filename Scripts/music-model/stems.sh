#!/bin/bash
# Stems: a take split into its parts, and the study that compares ways of
# doing it. Torch and Demucs (MIT) are not in the app's music tools, so this
# runs in its own pinned environment, built by uv on first use, the way
# Scripts/music-score/score.sh runs the score.
#   Scripts/music-model/stems.sh separate <take.wav> <out folder> [--model htdemucs|htdemucs_6s] [--exact]
#   Scripts/music-model/stems.sh study <set folder> [...]     # stems_study.py
#   Scripts/music-model/stems.sh demo <set folder>             # stems_demo.py: the listening round
#   Scripts/music-model/stems.sh reel <out> --cuts 5,10,... --reveal 45 [--video reel.mp4]   # stems_reel.py
#   Scripts/music-model/stems.sh test                         # test_stems.py
here="$(cd "$(dirname "$0")" && pwd)"
case "$1" in
  separate) script="$here/separate.py"; shift ;;
  study) script="$here/stems_study.py"; shift ;;
  demo) script="$here/stems_demo.py"; shift ;;
  reel) script="$here/stems_reel.py" ;;  # stems_reel.py reads "reel" as its step
  test) script="$here/test_stems.py"; shift ;;
  *) echo "usage: stems.sh separate|study|demo|reel|test ..." >&2; exit 2 ;;
esac
exec uv run --quiet --python 3.12 --no-project \
  --with numpy==2.5.5 --with demucs==4.0.1 --with torch==2.15.0 --with soundfile \
  python "$script" "$@"
