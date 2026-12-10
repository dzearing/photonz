# Music takes that really differ (2026-12-10)

Task: `the-takes-one-request-returns-are-really-differe`. The user, 2026-12-10:
"There are numerous redundant tracks".

## The measure

`Scripts/music-score/variety.sh <group> ...` (LAION CLAP music embedding,
`music_audioset_epoch_15_esc_90.14.pt`, each take the mean of its 10 s
windows; plus mean chroma and beat tempo). One group is one request's takes.
Raw numbers for every pair are in `2026-12-10-music-take-variety/`.

What a CLAP likeness means, measured the same day:

| what | CLAP |
|---|---|
| the same preset cut twice by the app (two lengths, two hit points) | 0.955 to 0.99, median 0.977 |
| two neighbouring genres' presets (dance and electronic 0.935, fun and energetic 0.929, electronic and energetic 0.90) | 0.90 to 0.935 |
| presets of genres further apart (dance and drum and bass 0.67, ambient and anything 0.34 to 0.55) | 0.34 to 0.86 |

**The bar: a pair above 0.94 is a near copy**, as alike as one track cut
twice (no same-track pair scored under 0.955; no two genres' presets over
0.935). Provisional until the Listen round below is voted: its pairs run
from 0.87 to 0.98, so the user's Same votes say where the bar really sits.

## Today, before the change

* The app's own ten latest requests (2026-12-09, 5 takes each, 100 pairs):
  mean 0.886, max 0.939; 41 pairs over 0.90. Those were made with one reel
  prompt, so the cross-request check could not separate them.
* The same ten Genre menu requests, 30 s, three takes asked (extras come when
  none is in the asked mode or clear), seeds fixed, through the app's own
  compose and master (no stems): **mean 0.950, median 0.958, max 0.984;
  86 of 111 pairs over 0.94, in 9 of 10 requests.** Every take was the same
  words at the same tempo, only the seed differed.

## What changed

`Scripts/music-model/apart.py`, called by `compose.compose` (`steer`, on):

* The first take is the request as asked.
* Each later take swaps three of the request's sound phrases for phrases of
  another genre of the same family in the Genre menu's data (`styles.json`):
  same kind (music or bed), within 20 per cent of the tempo, the same mode
  when the words ask one. Nothing is a word list of its own. The request's
  own words still choose the master and what takes are ranked on.
* A tempo that is the genre's own (what the menu fills in) is spread up to 6
  per cent faster or slower per take; a tempo the person typed is kept.
* Soundscapes vary by seed only (a beach is not rain).
* A take whose fingerprint (tonal balance, swing, groove; numpy) is within
  `NEAR_COPY` 0.75 of one kept before it is dropped and made again, twice a
  request at most. Against CLAP on 297 pairs it caught 40 of the 153 pairs
  over 0.93 with 4 false of 144: it catches the plainest copies only. The
  words do the real work.

How the words were chosen (raw model, 4 genres, 4 takes, same seeds):

| words | mean CLAP | pairs over 0.90 |
|---|---|---|
| seed only (today) | 0.935 | 23 of 24 |
| two phrases added at the end | 0.922 | 20 of 24 |
| two swapped in after the head | 0.873 | 11 of 24 |
| **three swapped in after the head (shipped)** | **0.856** | **8 of 24** |

## After

Same ten requests and seeds, the shipped code:

| request | takes | mean CLAP today | mean CLAP now | near copies today | now |
|---|---|---|---|---|---|
| acoustic | 6 / 4 | 0.946 | 0.788 | 11/15 | 0/6 |
| ambient | 3 / 3 | 0.798 | 0.766 | 0/3 | 0/3 |
| chillhop | 5 / 3 | 0.944 | 0.903 | 6/10 | 0/3 |
| corporate | 6 / 6 | 0.967 | 0.844 | 14/15 | 0/15 |
| dance | 3 / 3 | 0.966 | 0.935 | 3/3 | 1/3 (0.946) |
| documentary | 5 / 3 | 0.965 | 0.662 | 10/10 | 0/3 |
| electronic | 6 / 3 | 0.962 | 0.855 | 13/15 | 0/3 |
| epic | 6 / 3 | 0.950 | 0.919 | 12/15 | 1/3 (0.944) |
| lofi | 5 / 6 | 0.939 | 0.902 | 6/10 | 1/15 (0.941) |
| minimal piano | 6 / 3 | 0.954 | 0.868 | 11/15 | 0/3 |
| **all** | 51 / 37 | **0.950** | **0.853** | **86/111** | **3/57** |

Takes also land faster: 37 takes made instead of 51, since more of the first
three already pass the mode and clarity checks.

**Not reached:** three pairs sit just over the 0.94 bar (dance 0.946, epic
0.944, lofi 0.941). Dance's neighbours (electronic, energetic, fun) are all
four on the floor, so borrowing from them moves it least.

## Quality

Audiobox Aesthetics, every take (`aesthetics-today.json`, `aesthetics-steered.json`):

| | best PQ per request, mean | best CE, mean | all takes PQ | all takes CE |
|---|---|---|---|---|
| today | 8.04 | 7.52 | 7.86 | 7.41 |
| steered | 8.01 | 7.58 | 7.90 | 7.38 |

Today's best-of draws from 51 takes against 37, which flatters it. Per
request, best PQ fell for ambient (7.74 to 7.44) and minimal piano (7.50 to
7.00) and rose for lofi (7.07 to 7.51) and corporate (8.37 to 8.50).

Intake metrics on each request's first take (`2026-12-10-music-fidelity-metrics.py`):
mean share above 8 kHz -35.6 dB today, -35.3 dB steered; loudness range,
crest and RMS within a dB per request. Nothing duller or more squashed.

## End to end

The files `Scripts/build-app.sh` copies into the bundle (now including
`apart.py`) were copied to a scratch bundle and its `server.py` run with the
app's environment and the stems model: a 20 s Electronic request with a hit
at 13 s answered four takes at 115, 118, 122 and 129 BPM, each with its own
beats and stems, in 34.7 s.

## Listen round

Round `take-variety-2026-12-10` on the Listen page: eight pairs, each two
takes of one request (three from today, five steered, CLAP 0.874 to 0.984,
mixed in order, kind "apart" so Same means "the same track"). The user's
Same votes set the bar; the votes go here.

Votes: none yet.
