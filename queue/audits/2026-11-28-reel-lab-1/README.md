# Reel lab, batch 1 (2026-11-28)

## In one minute

Five sample reels, each made by an agent through the Photonz tools alone on today's build (0.25.0, main
`d43a14c9c`, the loop's probe app), graded by one independent judge against two real launch films each.
All five are on the dashboard's Reels page ("Reel lab 1.1" to "1.5") and in `~/Movies/Photonz Reels`.

| Reel | App, length, mood, style, music | Judge, out of 10 | Its one fix |
| --- | --- | --- | --- |
| 1.1 Spotify, play the room | Spotify (Mac app), 15 s, playful, bright playful, Disco Funk | **4** | fill the frame with the UI; open on something big |
| 1.2 Photonz, every pixel measured | Photonz inspector, 30 s, calm premium, Apple film, Chillwave | **3** | open on a moving picture, not 2 s of blank grey; panels and words bigger |
| 1.3 Search, then watch | Google and YouTube in a browser, 45 s, tense reveal, editorial, Hip Hop | **3** | isolate one field or result instead of raw page crops |
| 1.4 Ghoztty, every pane | Ghoztty, 60 s, epic build, Linear/Raycast dark, Dubstep | **3** | clean panes with a slow 3D camera, one pane at a time |
| 1.5 Cut it together | Photonz video editor, 45 s, emotional, kinetic type, Modern RnB | **4** | show something new at the reveal, not the same small window again |

The scale is the 2026-11-28 benchmark's: Screen Studio 4.0 is 8, Linear Agent 6, the agent's Photonz benchmark
reel 5 and its Ghoztty reel 3. Batch average 3.4.

**The three biggest gaps across the batch**

1. **The app never fills the frame.** Footage 2.2 of 5 and hook 2.0 of 5, in all five reels. Framing a part of a
   recording costs four crop keys and hand maths per shot, and a push-in drifts because zoom turns about the whole
   recording. Moved up: `screen-recordings-sit-on-a-designed-backdrop-no` (seq 30 to 24.7); also on
   `an-agent-can-record-the-most-credible-moments-of` and `lift-a-part-of-the-app-out-of-the-recording-floa`.
2. **Sound cannot be shaped.** Sound design 2.6 of 5, all five reels: no level or fade on a sound (only 3, 6, 12
   or 20 dB steps you can hear), no hits, whooshes or risers, loops placed one at a time with tempo found outside
   the app. On `every-reel-feature-photonz-already-has-is-reacha`, `music-presets-that-build-a-library-of-scored-tra`
   and `photonz-hears-the-beats-bars-and-build-of-any-mu`.
3. **Nothing moves as one camera, and type has one entrance.** Motion 2.8 and type 2.8: no shared camera for a
   pull-back (3 reels), no 3D or depth, no type-on, no colour on one word, New York refused as a font. On
   `a-camera-for-the-whole-edit-drift-push-in-whip-p` and `kinetic-type-that-hits-letters-words-and-lines-a`.

**What changed since the last batch.** This is the first batch on this rubric, so it is the baseline. Against the
benchmark's overall scale it sits below the benchmark Photonz reel (3.4 against 5): the benchmark had 128 BPM
Electro House with a big drop and longer builds; these briefs tried calmer moods, shorter lengths and apps with less
footage. No gap closed between the two (both ran on 0.25.0).

**Bugs found and filed today (p1, reproduced):** `recolouring-a-part-of-a-title-page-changes-it-in` (changing a part
of a title page answers done and changes nothing; three reels rebuilt the end card by hand),
`a-held-frame-can-still-move-keys-inside-a-freeze` (keys inside a freeze frame collapse to one; two reels lost a shot).

## Rubric, per line (1 to 5)

| Line | 1.1 | 1.2 | 1.3 | 1.4 | 1.5 | Average |
| --- | --- | --- | --- | --- | --- | --- |
| Hook in the first 2 s | 2 | 1 | 2 | 2 | 3 | 2.0 |
| Footage presentation | 3 | 2 | 2 | 2 | 2 | 2.2 |
| Motion quality | 3 | 2 | 3 | 3 | 3 | 2.8 |
| Type | 3 | 2 | 3 | 2 | 4 | 2.8 |
| Transitions | 3 | 3 | 3 | 3 | 3 | 3.0 |
| Music fit and build | 3 | 3 | 3 | 3 | 4 | 3.2 |
| Sound design | 2 | 2 | 3 | 3 | 3 | 2.6 |
| Pacing against the music | 3 | 3 | 3 | 4 | 4 | 3.4 |
| Colour and finish | 4 | 2 | 3 | 3 | 4 | 3.2 |
| Ending | 4 | 4 | 3 | 4 | 4 | 3.8 |
| Overall /10 | 4 | 3 | 3 | 3 | 4 | 3.4 |

Each score's one sentence of evidence, with the second, is in `grades.json`, with what each reference does on the
lines where the reel is weakest. References: 1.1 Figma Config 2025 and Arc 1.0; 1.2 WWDC25 Liquid Glass and Apple
Creator Studio; 1.3 Stripe Sessions 2024 and Vercel Ship 2024; 1.4 Linear Agent and New Raycast 2026; 1.5 Linear
Releases and Screen Studio 4.0. Their measurements are in `ref-measures/`; their contact sheets stay out of git in
`~/Movies/Photonz Sizzle Masters/reel-lab-1/refs/` (they are frames of the films).

## How it was made

- Briefs differ in at least three of app, length, mood, style and music; none repeats a benchmark brief.
- Five builder agents worked in parallel in their own documents on the probe, from one shared recipe (`BRIEF.md`),
  about 135 to 215 tool calls and 13 to 24 minutes each. ffmpeg was used only to look and measure.
- One judge agent graded all five on `RUBRIC.md` from the exports, 24-frame sheets, cut times and half-second
  loudness, without reading the builders' notes.
- Every place a builder could not do what the brief wanted is in `builder-reports.md` with its second; the list below
  is where each went.

## Where every gap went

| Gap | Reels | Went to |
| --- | --- | --- |
| Framing a part of a recording: 4 crop keys and hand maths, zoom drifts, pivot refused for scale | 5 | `screen-recordings-sit-on-a-designed-backdrop-no` (raised to 24.7) |
| No level or fade on a sound; staircase dips | 5 | `every-reel-feature-photonz-already-has-is-reacha` |
| Text and shapes land at the playhead with the length of whatever is under it, one track each | 5 | `every-reel-feature-photonz-already-has-is-reacha` |
| No hits, whooshes, risers; quiet beds; loops one at a time; no tempo stretch | 5 | `music-presets-that-build-a-library-of-scored-tra` |
| Tempo and key not readable through the tools | 3 | `photonz-hears-the-beats-bars-and-build-of-any-mu` |
| No credible, frame-filling footage | 5 | `an-agent-can-record-the-most-credible-moments-of`, `lift-a-part-of-the-app-out-of-the-recording-floa` |
| No shared camera for a pull-back, no 3D or depth | 3 | `a-camera-for-the-whole-edit-drift-push-in-whip-p` |
| No type-on, no colour on one word, New York refused, pop starts invisible | 4 | `kinetic-type-that-hits-letters-words-and-lines-a` |
| One transition throughout; transitions need spare frames | 5 | `transitions-that-feel-expensive-a-modern-set-wit` |
| Builders measured with ffmpeg; sound stream ends before the picture | 5 | `an-agent-can-watch-its-own-video-and-tell-whethe` |
| Weak hooks, tiny type, repeated reveal, recording sound left on | 5 | `a-sizzle-reel-skill-how-an-agent-plans-paces-and` |
| animate_in and set_fade refuse video clips; add_clip refuses a still or a sound; add_clip overwrites without saying what; track ids not returned | 2 to 4 | `every-reel-feature-photonz-already-has-is-reacha` |
| A part of a title page cannot be recoloured (answers done) | 3 | new p1: `recolouring-a-part-of-a-title-page-changes-it-in` |
| Keys inside a freeze frame collapse | 2 | new p1: `a-held-frame-can-still-move-keys-inside-a-freeze` |

Left in this task's log (below the bar): keys closer than one frame are refused; a lengthened text clip carries its
last key to the new end (as designed for titles); a scaled measurement relabels its distance.
