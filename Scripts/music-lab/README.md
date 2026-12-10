# Music lab

Listening experiments, not product: MIDI riffs re-performed by AI models
(queue task `a-study-music-photonz-composes-itself-played-by`). Nothing in the
app imports this folder. Results and verdict: `queue/audits/2026-12-10-music-lab.md`,
page: `queue/audits/2026-12-10-music-lab/index.html`.

Each model gets its own environment under `~/Library/Caches/photonz-music-lab/`
(`L` below), made with `uv venv --python 3.12`:

| venv | install | runner |
|---|---|---|
| `venv` | `numpy scipy soundfile mido librosa matplotlib mlx sentencepiece huggingface_hub pillow` | riffs, plain render, measures, page, Stable Audio 3 |
| `venv-livesynth` | `livesynth soundfile` | `run_livesynth.py` |
| `venv-mrt` | `"magenta-rt[mlx]" soundfile mido`, then `MAGENTA_HOME=$L/magenta mrt models init && mrt models download mrt2_base` | `run_mrt.py` |
| `venv-spansynth` | `torch librosa soundfile` and `github.com/mimbres/spansynth-edit` (sparse checkout `spansynth`) | `run_spansynth.py` |

Stable Audio 3: `git clone https://github.com/Stability-AI/stable-audio-3 $L/sa3-src`
(its `optimized/mlx` pipeline downloads the encoder, DiT and decoder from the
ungated `stabilityai/stable-audio-3-optimized`).

```
W=$L/work
$L/venv/bin/python riffs.py $W/riffs
$L/venv/bin/python render_plain.py $W/plain
$L/venv/bin/python run_sa3.py $L/sa3-src $W/plain $W/sa3 0.4 0.6 0.8
$L/venv-livesynth/bin/python run_livesynth.py $W/riffs $W/real $W/livesynth
MAGENTA_HOME=$L/magenta $L/venv-mrt/bin/python run_mrt.py $W/mrt
$L/venv-spansynth/bin/python run_spansynth.py $W/riffs $W/real $W/plain $W/spansynth
$L/venv/bin/python make_manifest.py $W $W/manifest.json
$L/venv/bin/python build_page.py $W/manifest.json queue/audits/2026-12-10-music-lab $W/riffs
```

`$W/real` holds the reference recordings (University of Iowa MIS samples, free
for any use; `Rock_beat.ogg` from Wikimedia Commons, CC BY-SA 3.0, converted to WAV).
`measure.py <riff> <wav>...` prints the numbers for any take.
