# Which music model Photonz writes music with

Measured on this Mac (M4 Max, 64 GB) on 2026-11-28 for
`photonz-writes-the-music-an-ai-music-model-built`. The scripts, prompts and
raw scores are in `2026-11-28-music-model-comparison/`; the takes themselves
are outside the repo in `~/Library/Caches/photonz-music-eval/out/`.

**Chosen: Stable Audio 3 medium**, with Stable Audio 3 small-music for Macs that
cannot hold it. It fit its own mood in 11 of 12 takes against ACE-Step's 7,
its builds were bigger, it made a minute of music in about 3 s, and it needs a
quarter of ACE-Step's memory. Its cost is the licence (below). Listen before
you agree: the two reels on the Reels page are the same six prompts from each.

## What was run

Six moods, the task's own list, each at 30 s and 60 s, the same words for both
models, instrumental, 120 BPM, one seed:

epic build with a drop, calm premium, tense reveal, playful, emotional,
corporate uplifting (`prompts.json`).

* **ACE-Step 1.5** (MIT): turbo model, 8 steps, MLX for the diffusion and the
  decoder, once plain and once with its 1.7B planning model ("thinking").
  Commit `ca1e85fe` of its repo, weights `ACE-Step/Ace-Step1.5@19671f4`.
* **Stable Audio 3 medium** (Stability AI Community License): mlx-audio 0.6.8,
  8 steps, `mlx-community/stable-audio-3-medium@834efd1`, an ungated, bit-identical
  MLX copy of Stability's own export (the Stability repos need a signed-in account).
* **Stable Audio 3 small-music**: the same, `mlx-community/stable-audio-3-small-music@48bf34c`.
* **Stable Audio Open 1.0 and small** were not run: Stable Audio 3 replaces them
  under the same licence, Open small makes at most 11 s and Open 1.0 at most 47 s,
  so neither can make a 60 s track in one go.
* **MusicGen** is out: CC-BY-NC weights.

## Speed, memory, size

| | Load (warm) | 30 s track | 60 s track | Peak memory (footprint) | Weights | Tools |
| --- | --- | --- | --- | --- | --- | --- |
| Stable Audio 3 medium | 0.2 s (1.0 s cold) | 1.8 to 1.9 s | 2.8 to 3.1 s | 10.2 GB; 7.5 GB with MLX's spare buffers capped (the server does) | 5.8 GB | 63 MB of wheels, no torch |
| Stable Audio 3 small | 0.1 s | 0.5 to 0.6 s | 0.9 s | 5.3 GB | 3.5 GB | the same |
| ACE-Step 1.5 turbo | 3.2 s (about 60 s cold) | 2.0 to 2.3 s | 3.9 s | 35.4 GB (48 to 66 GB uncapped) | 6.3 GB | 1.2 GB with torch |
| ACE-Step 1.5 with its planner | 13.8 s | 5.6 to 6.0 s | 9.7 to 10.2 s | 38.4 GB (51 GB uncapped) | 10.1 GB | the same |

ACE-Step's memory is mostly a second copy of its weights that torch keeps on
the GPU (19.6 GB) beside the MLX copy that does the work; that could be cut,
but it starts three times heavier. A 30 s WAV is 5.3 MB (44.1 kHz stereo) from
Stable Audio 3 and 5.8 MB (48 kHz) from ACE-Step.

## How it sounds, measured

I cannot hear. Each take was scored two ways, and the reels are for the ear:

* **CLAP** (`laion/larger_clap_general`, a model that puts sound and words in one
  space): how close each take is to its own prompt, whether its own prompt is
  the closest of the six (the mood it was asked for is the mood it sounds like),
  and how close it is to two reference launch-film soundtracks from the sizzle
  board, Raycast for Windows (`QTcUR5BjN2M`) and Arc 1.0 (`n5Vwrj1gEWs`).
  (`laion/larger_clap_music` was tried first and loads broken under
  transformers 4.57: every take scored 0.99 alike.)
* **Shape**, the board's way: level every 0.25 s, how far the loudest 4 s sits
  over the first 4 s (build), the biggest jump into a second against the 4 s
  before it, whether the end was cut off.

| | Prompt fit (mean) | Its own mood closest | Like Raycast | Like Arc | Build (median) | Biggest jump (median) | Cut off |
| --- | --- | --- | --- | --- | --- | --- | --- |
| Stable Audio 3 medium | **0.434** | **11 of 12** | 0.451 | **0.398** | **11.1 dB** | **10.8 dB** | 0 of 12 |
| Stable Audio 3 small | 0.415 | 10 of 12 | **0.470** | 0.389 | 2.5 dB | 5.2 dB | 0 of 12 |
| ACE-Step 1.5 turbo | 0.296 | 7 of 12 | 0.389 | 0.347 | 6.8 dB | 8.0 dB | 0 of 12 |
| ACE-Step 1.5 with its planner | 0.259 | 5 of 12 | 0.402 | 0.361 | 6.1 dB | 9.5 dB | 0 of 12 |

ACE-Step's epic build missed at both lengths and with and without its planner
(its own prompt came 5th or 6th of six), the mood the sizzle reels need most.
No take of either clipped. Both models ring out early: their sound falls away
1 to 9 s before the length asked, which is why fitting is its own step.

## Fitting the edit

On 10 generations (six moods at 30 s with the drop at 20 s, four at 60 s with
the drop at 40 s; three takes each, best kept), with `Scripts/music-model/compose.py`:

| Version | Ending within a beat of the end | Jump of 3 dB or more at the asked moment |
| --- | --- | --- |
| Told the edit's length, one take | 8 of 10, but most still sounding at the cut | 6 of 10 |
| Real ending required, best of 4 | 4 of 10 | 7 of 10 |
| Plus the build mixed under the drop | 6 of 10 | 10 of 10 |
| Plus up to two told-again corrections, ending first | **9 of 10** | **10 of 10** |

The miss: a 60 s playful track rang out 1.0 s early (a beat is 0.5 s at 120
BPM). Of the 10 peaks, 4 jumped by the music alone and 6 had the build mixed
1.5 to 3.9 dB under the drop. Three takes of 30 s took 10 to 29 s; of 60 s, 28
to 50 s.

## The licence

Stable Audio 3 is under the Stability AI Community License
(`Scripts/music-model/LICENSE-Stability-AI-Community.md`):

* "this Agreement preserves free access to the Models for people or
  organizations generating annual revenue of less than US $1,000,000".
* "If You are using or distributing the Stability AI Materials for a Commercial
  Purpose, You must register with Stability AI ... If at any time You or Your
  Affiliate(s) ... generate more than USD $1,000,000 in annual revenue ... any
  licenses granted to You under this Agreement shall terminate ... You must
  request a license from Stability AI at (https://stability.ai/enterprise)".
* "If you receive Stability AI Materials, or any Derivative Works thereof, from
  a Licensee as part of an integrated end user product, then Section III of this
  Agreement will not apply to you."
* "As between You and Stability AI, You own any outputs generated from the
  Models or Derivative Works to the extent permitted by applicable law."
* A product that uses it shows "Powered by Stability AI", ships the licence and
  keeps the notice.

So a person using Photonz owns the music and may publish it in commercial
videos. A person or company over US$1M a year who runs the model themselves
needs Stability's enterprise licence; received inside Photonz, the commercial
section does not apply to them, and it applies to Photonz's maker instead, who
registers with Stability for commercial use. I am not a lawyer; that last
point is the one to confirm. ACE-Step (MIT) has none of these strings, and is
the fallback if the licence is not acceptable: the server is written so the
model behind it can change.

The text encoder is under the Gemma Terms of Use: "Google claims no rights in
Outputs you generate using Gemma."
