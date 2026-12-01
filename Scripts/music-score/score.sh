#!/bin/bash
# The music quality score (see score.py): runs in its own pinned environment,
# built by uv on first use, so any task can run it on any audio file.
#   Scripts/music-score/score.sh report <file.wav|folder> [--peak 20] [--json out.json]
#   Scripts/music-score/score.sh prep apart|anchor ...   # a listening round's checks (prep.py)
#   Scripts/music-score/score.sh coherence <file.wav|folder> [--prompts prompts.json]   # one song? (coherence.py)
#   Scripts/music-score/score.sh evolution <file.wav|folder> [--made made.json] [--cuts]   # a change every 8 bars? (evolution.py)
#   Scripts/music-score/score.sh test   # the measuring rules' own checks (test_measure.py)
here="$(cd "$(dirname "$0")" && pwd)"
script="$here/score.py"
if [ "$1" = "prep" ]; then script="$here/prep.py"; shift; fi
if [ "$1" = "coherence" ]; then script="$here/coherence.py"; shift; fi
if [ "$1" = "evolution" ]; then script="$here/evolution.py"; shift; fi
if [ "$1" = "test" ]; then script="$here/test_measure.py"; shift; fi
exec uv run --quiet --python 3.12 --no-project \
  --with numpy==2.5.5 --with scipy==1.18.1 --with librosa==0.11.0 --with pyloudnorm==0.1.1 --with soundfile \
  python "$script" "$@"
