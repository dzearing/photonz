#!/bin/bash
# The music quality score (see score.py): runs in its own pinned environment,
# built by uv on first use, so any task can run it on any audio file.
#   Scripts/music-score/score.sh report <file.wav|folder> [--peak 20] [--json out.json]
here="$(cd "$(dirname "$0")" && pwd)"
exec uv run --quiet --python 3.12 --no-project \
  --with numpy==2.5.5 --with scipy==1.18.1 --with librosa==0.11.0 --with pyloudnorm==0.1.1 --with soundfile \
  python "$here/score.py" "$@"
