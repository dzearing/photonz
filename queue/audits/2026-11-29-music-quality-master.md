# Generated music: the quality score, the master, before and after (2026-11-29)

Task: generated-music-sounds-commercial-mixed-and-mast. Commands (any task can rerun them):

    Scripts/music-score/score.sh calibrate ~/Library/Caches/photonz-music-quality/refs   # reference.json
    <music tools python> Scripts/music-score/make-set.py <out> [--raw]                      # the 12 requests
    Scripts/music-score/score.sh report <set> --prompts Scripts/music-score/prompts.json --json <set>.score.json
    python3 Scripts/music-score/summary.py <set>.score.json
    uv run ... python Scripts/music-score/separation.py <set>.score.json ...              # see score.sh for the --with list
    Scripts/music-score/aesthetics.sh <set>                                              # Audiobox Aesthetics

## The references (calibration)

16 cues from production music libraries, measured whole and as 30 s and 60 s cuts (48 measurements),
kept in ~/Library/Caches/photonz-music-quality/refs, never in git:

* corporate: Can't Get Better, Matthew Bento (Audio Network) (YouTube wrSbpHtc5Fo)
* corporate: Get Myself Together, Matt Goodman (Audio Network) (YouTube TVqP9m2zr2U)
* corporate: Hard Action, Tristan Ivemy (Audio Network) (YouTube nOKx14S88aM)
* emotional: Fearless Emotion, Johnson and Bussey (Made My Day Music) (YouTube rgZzn1BD8zg)
* emotional: Lifted, Andrew Swarbrick (Audio Network) (YouTube L1l_rre6ZWs)
* emotional: Cold Mountains, Sunna Wehrmeijer (Audio Network) (YouTube 2Qw1arTI6KM)
* playful: In A Rush, Bradley, Clarvis and Harland (Audio Network) (YouTube LOs3uL4M0GA)
* playful: Curiosity Shop, David O'Brien (Audio Network) (YouTube 5FUq09gH0Jw)
* playful: Mischievous Pixies, Egan (Made My Day Music) (YouTube gsJxZuDhVK4)
* tense: Undetermined Risk, Adao and Lee (Audio Network) (YouTube M6cLCF-YITU)
* tense: Jobs On, Philip Guyler (Audio Network) (YouTube nIpBrqzSaZs)
* tense: An Unsettling Pattern, Christopher Baron (Audio Network) (YouTube shI7svDO0gc)
* calm: Lake Constance, Henson and Smith (Audio Network) (YouTube qylUlcDVVTo)
* calm: Ice Rain, Allaway and Lardner (Audio Network) (YouTube 4kxXMhqZjBE)
* epic: Manifest (Audiomachine) (YouTube 07OAywIfqFU)
* epic: Hard and Fast (Audiomachine) (YouTube sQpgOzb35PU)

Reference range per line: the 10th to 90th percentile of the 48, one-sided where more (or less) is only
better; true peak and clipping held to the delivery standard (-1 dBTP, none), since YouTube encodes of
loud masters clip.

| Line | Side | Range |
|---|---|---|
| Integrated loudness | both | -16.92 to -10.24 LUFS |
| Loudness range | both | 1.61 to 9.71 LU |
| True peak | low | -99.0 to -1.0 dBTP |
| Crest factor | both | 12.77 to 18.83 dB |
| Biggest rise | high | 1.78 to 7.6 dB |
| Loudest moment over the rise | low | 0.0 to 5.66 dB |
| Tonal balance off the reference curve | low | 3.17 to 13.12 dB |
| Side against mid | both | -13.29 to -2.84 dB |
| Mono sum loses | high | -1.83 to -0.3 dB |
| Side under 150 Hz | low | -22.92 to -4.42 dB |
| Key strength | high | 0.475 to 0.883  |
| Key holds (share of 4 bar spans) | high | 0.328 to 1.0  |
| Chord changes on the bar line | high | 0.33 to 0.658  |
| Progression repeats (over chance) | high | -0.019 to 0.112  |
| Section changes on the bar line | high | 0.0 to 0.67  |
| Level wander inside a section | low | 0.4 to 2.23 LU |
| Beat spread | low | 0.018 to 0.053  |
| Clipped samples | low | 0 to 0  |
| Noise floor under the loudness | low | -24.26 to -7.29 dB |
| Transient sharpness | high | 7.5 to 16.75 dB |
| Warble on held notes | low | 0.2 to 0.73 cents |

## Separation (separation.py; references judged leave one track out)

| Set | Inside on every line | Mean lines inside (no delivery lines) |
|---|---|---|
| References | 9 of 48 | 16.2 of 19.0 |
| Before (the model as it was) | 0 of 12 | 16.2 of 18.8 |
| After the master | 8 of 12 | 18.2 of 18.9 |
| Key and progression in the prompt (with an earlier master) | 5 of 12 | 17.7 of 18.8 |

Lines that separate the references from the baseline: integrated loudness, loudness range, true peak and
clipping, crest, the loudest moment over the drop, level wander, key steadiness. Lines that do not: chord
changes on the bar line, progression repeats, transient sharpness, beat spread (the baseline passes them
as often as or more than the references). Audiobox Aesthetics medians, references against before: content
enjoyment 7.29 against 7.11, production quality 7.85 against 7.92; after the master 7.75 production quality.

## The twelve requests, before and after the master (the same takes)

| Request | Lines inside before | after | LUFS before | after | True peak before | after | Range LU before | after | Out after the master |
|---|---|---|---|---|---|---|---|---|---|
| calm-1 | 15/20 | 20/20 | -17.8 | -14.0 | 0.0 | -1.2 | 11.2 | 6.7 | none |
| calm-2 | 18/21 | 19/21 | -18.7 | -14.1 | -2.8 | -1.1 | 7.2 | 5.6 | sideToMid, keySteady |
| corporate-1 | 18/21 | 21/21 | -15.2 | -14.0 | -0.1 | -1.3 | 10.1 | 6.3 | none |
| corporate-2 | 19/21 | 21/21 | -16.6 | -14.0 | -0.6 | -1.2 | 5.3 | 5.4 | none |
| emotional-1 | 18/21 | 21/21 | -11.5 | -14.0 | 0.4 | -1.3 | 8.2 | 8.5 | none |
| emotional-2 | 18/21 | 21/21 | -12.9 | -14.0 | 0.9 | -1.3 | 9.8 | 6.8 | none |
| epic-1 | 16/21 | 20/21 | -11.7 | -14.0 | 0.7 | -1.3 | 12.2 | 8.6 | wander |
| epic-2 | 14/21 | 21/21 | -16.3 | -14.0 | 0.4 | -1.1 | 15.3 | 9.2 | none |
| playful-1 | 18/21 | 21/21 | -18.1 | -14.0 | -0.8 | -1.2 | 5.8 | 3.4 | none |
| playful-2 | 19/21 | 21/21 | -15.7 | -14.1 | 0.4 | -1.1 | 4.6 | 4.5 | none |
| tense-1 | 9/20 | 17/21 | -17.0 | -14.0 | 0.8 | -1.2 | 19.2 | 12.0 | range, repeats, wander, warble |
| tense-2 | 18/21 | 20/21 | -16.0 | -14.0 | 0.9 | -1.1 | 8.7 | 7.0 | keyStrength |

The master: 0.6 to 1.4 s per 30 s track and 1.8 to 3.4 s per 60 s on this Mac (test_master.py: a minute in
1.6 to 1.9 s). Every take: -14.0 or -14.1 LUFS, true peak -1.1 to -1.3 dBTP, the drop rising 3.2 to 6.6 dB
(K-weighted 1 s loudness) and the loudest 2 s within 0.7 dB of the drop's own.

## In the app (probe, 2026-11-29)

make-music-for-an-edit-walk: ok; its 30 s take measured -14.0 LUFS, true peak -1.3 dBTP.
music-peaks-at-the-drop-marker-walk: ok; its 20 s take with the drop at 0:12 measured -14.0 LUFS, -1.1 dBTP,
the drop rising 3.5 dB and the loudest moment (0.0 dB over it). Before this, that walk's take peaked at 0:16.

