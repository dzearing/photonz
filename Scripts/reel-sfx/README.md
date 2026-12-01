# Sound effects that belong to the music

How a reel gets its clicks, whooshes, risers and hits so they sound like part of
the song, not stuck on top of it. Asked for on 2026-11-30, after the user heard
batch 4's: "repetitive, don't really fit, don't sound like the medium, too
jarring". Measured on the Edge ad in
`queue/audits/2026-11-30-reel-sound-effects-that-belong-to-the-music-vari.json`.

## The rules

1. **Few.** Only the story's real beats: the reveal, a send, a press that
   matters, a change of scene. Never every tap. At most one effect per bar
   outside the reveal (the riser and hit into it).
2. **Never the same sound twice.** Each placed effect is its own sound (a
   different moment of the song, a different pitch or sweep), so no two
   correlate above 0.9.
3. **Made from the song.** Cut from the chosen take itself (its plucks, pads,
   drum hits and its own big hit), so they are in its key and its sound. Second
   choice: the music model asked for the effect in the song's genre and key.
   Never a bare synthesised sine, click or noise burst.
4. **In the song's space and level.** Voiced toward the music's own tone, one
   room for all of them, and summed with the music through one limiter. No
   effect more than 3 dB over the music in its loudest 400 ms (taps about 5
   under, whooshes 4 under, the riser about level, the hit 2 over), none
   quieter than 12 under (batch 3's were not heard), and none more than 6 dB
   brighter above 4 kHz than the music round it.

## The way, with these scripts

`V=~/Library/Caches/photonz-sizzle-refs/venv/bin/python` (numpy; any Python with
numpy works for every script but `generate.py`).

1. **Cut a bank from the take** (a second):
   `$V -I Scripts/reel-sfx/derive.py <take.wav> <dir> --hit <the hit, s> --bpm <bpm> --count 4`
   writes `derive-tap-*`, `derive-whoosh-*`, `derive-riser-*`, `derive-impact-*`
   and `derive.json` saying where in the take each came from.
2. *(Optional)* **Ask the music model** for some (about ten seconds for twelve,
   about 7 GB while it runs, let go at the end):
   `"$HOME/Library/Application Support/Photonz/Models/music-tools/env/bin/python" -I Scripts/reel-sfx/generate.py <dir> --genre "<the song's genre words>" --key "B major" --bpm 128`
3. **See which fit best**:
   `$V -I Scripts/reel-sfx/compare.py <take.wav> derived=<dir>/derive-*.wav generated=<dir>/gen-*.wav`
   (key fit 0 to 1, tone distance in dB, brightness against the music, likeness
   between variants).
4. **Write a plan** (see `score.py`'s header): the music clip exactly as the
   editor plays it (its file, volume, level line, fades), the loudness to land
   at, and one line per effect: kind, the moment it lands (`land`: `0` for a
   tap, `"peak"` for a whoosh onto a cut, `"end"` for a riser into the hit),
   its file and the level against the music (`over`).
5. **Build the score**: `$V -I Scripts/reel-sfx/score.py <plan.json> <out>`
   writes `score.wav` (music and effects through one limiter), the two stems as
   they play inside it, and prints every measure with pass or fail.
6. **Lay it in Photonz**: `add_clip` the `score.wav` at 0 on the sound track in
   place of the music clip (or under the picture, its own sound at
   `volumeDB` -96), export, and measure the export:
   `$V -I Scripts/reel-sfx/measure.py <music stem> <effects stem> <events.json> --bpm <bpm> --reveal <start>:<end>`.

## What won on the Edge ad (2026-11-30)

The take's own material won on every kind: taps (key fit 0.70, tone 10.6 dB off
the song) against the model's (0.45, 16.4, and 43 dB darker than the music),
a CC0 library's (Kenney's UI set, 0.59, 20.9) and batch 4's synthesised clicks
(0.35, 27.6); whooshes 0.79 and 8.0 against the model's 0.76 and 11.4 and a CC0
swish pack's 0.62 and 9.2; the hit 0.86 and 2.5 against the model's 0.89 and
4.5. A library cannot follow the song's key, so it is the last resort, and only
CC0 sound (Freesound with the CC0 filter, Kenney) may ever be committed or
shipped.
