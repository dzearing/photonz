# Do AI re-performed riffs sound played?

## What this is

You asked whether Photonz could write a riff as MIDI and have an AI model play it back as a real instrument, with the per note variation, harmonics and slurs of a player, instead of hoping a music model gets the key and rhythm right. This is the experiment, outside the app. Nothing has been built.

## Where to listen

* **The full page:** `queue/audits/2026-12-10-music-lab/index.html` in the repo. Open it from Finder (double click) or `open queue/audits/2026-12-10-music-lab/index.html`. For each of six riffs (piano, synth lead, bass, cello, guitar, drums) it has:
  * the plain render: the MIDI played by a basic synth, every repeat identical;
  * six AI re-performances: Stable Audio 3 at two noise levels, LiveSynth, Magenta RealTime 2, SpanSynth-Edit with and without a real recording for its timbre;
  * a real recording of a similar instrument.
  Each has a player, a spectrogram and its numbers. Press **Blind** to hide the names and numbers and shuffle the order; **Reveal** brings them back.
* **Quick blind pairs:** the dashboard's Listen page, round "Music lab: played or sequenced": five pairs, plain against the most faithful re-performance of each riff.

## What the numbers say (the ear decides)

* SpanSynth-Edit kept every note of the piano, guitar and drums on time (10 ms) and in tune (10 cents), in 6 to 9 seconds a riff on this Mac. Stable Audio 3, re-performing the plain render at a low noise level, did the same for piano, guitar, bass, lead and drums in about 3 seconds, with full band sound.
* Push Stable Audio 3 harder (noise 0.6) and it starts playing its own notes. LiveSynth and Magenta RealTime 2 treat the notes loosely.
* Nothing plays the bowed cello line well, and no model here does pitch slides.
* By measure, repeats of a note from the faithful models differ only a little more than the plain synth's, so they may still sound mechanical. That is exactly what only listening can tell.

Full verdict and numbers: `queue/audits/2026-12-10-music-lab.md`.

## What each answer does

* **Sounds played:** a build task is filed: Photonz writes each part as MIDI, a model plays it, Photonz mixes. It starts by settling SpanSynth's training data licence (part of it is non-commercial) and how to stitch parts longer than 20 seconds.
* **Close, one more round:** another lab round before anything is built, aimed at what you heard as off. Notes you leave on the Listen pairs steer it.
* **Sounds sequenced:** the idea stops here. The lab code stays in `Scripts/music-lab/` in case a better model appears.
