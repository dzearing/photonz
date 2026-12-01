# Reel lab, batch 4 (2026-11-30): Edge, Loop, Clipchamp, Designer and Windows

## In one minute

Five new spec ads for Microsoft products, built one at a time through the Photonz agent tools alone on today's
build (0.26.0, main at 83a154a0f, the loop's probe), each scored with music Photonz generated for that edit, and
graded by one judge against two of that product's own Microsoft films. The judge's three fixes per ad were then
applied once and the same judge graded again. **They are spec ads, not made by or for Microsoft, and they stay on
this Mac**: the Reels page (this Mac only), `~/Movies/Photonz Reels`, and the masters, sheets, scripts and measures
in `~/Movies/Photonz Sizzle Masters/reel-lab-4/<n>/` (the judged first versions in `first-version/`). Nothing in
this folder is a frame of an ad or of Microsoft's films; the charts are loudness lines only.

| Ad | Product, length, music | Judged | After fixes | Its two Microsoft films | Lines still at 3 (the widest gaps) |
| --- | --- | --- | --- | --- | --- |
| 4.1 Tab overload | Microsoft Edge, 30 s, energetic, B major 128 | 5 | **5.5** | 8, 7 | transitions, sound, colour |
| 4.2 Type it once | Microsoft Loop, 25 s, fun jingle, C major 118 | 5.5 | **6** | 7, 8 | motion, transitions |
| 4.3 Made in minutes | Clipchamp, 30 s, dance, D major 124 | 5 | **5.5** | 8, 7 | hook, transitions, sound, colour |
| 4.4 Describe it. Design it. | Microsoft Designer, 30 s, heroic epic, D major 120 | 5 | **5.5** | 7, 9 | hook, type, transitions, music, sound |
| 4.5 From the chip up | Windows, 45 s, epic, D major 110 | 5.5 | **5.5** | 9, 8 | transitions, sound, colour |

Batch average **5.6 of 10** after fixes (5.2 as first judged; batch 3 4.5, batch 2 3.8, batch 1 3.4). Microsoft's
films sit at 7 to 9, so each ad is now 1.5 to 3.5 points from its references. Loop is the best ad the lab has made
(6).

**Distance from the references, by line** (the rubric's 5 means indistinguishable from the references, so the
distance is 5 minus the score; batch 4 after fixes, then batch 3):

| Line | Batch 3 | Batch 4 judged | Batch 4 after fixes | Still short of the references by |
| --- | --- | --- | --- | --- |
| Hook | 2.75 | 3.6 | 3.6 | 1.4 |
| Footage | 3.0 | 3.4 | 4.0 | 1.0 |
| Motion | 2.9 | 3.4 | 3.8 | 1.2 |
| Type | 3.25 | 3.8 | 3.8 | 1.2 |
| Transitions | 3.0 | 3.0 | **3.0** | **2.0** |
| Music | 3.5 | 3.4 | 3.8 | 1.2 |
| Sound | 2.1 | 3.0 | **3.2** | **1.8** |
| Pacing | 3.75 | 4.0 | 4.0 | 1.0 |
| Colour | 3.5 | 3.2 | **3.4** | **1.6** |
| Ending | 3.25 | 4.0 | 4.2 | 0.8 |
| Overall /10 | 4.5 | 5.2 | 5.6 | |

**What moved since batch 3**
- **Type face.** Every line is set in Selawik, Microsoft's own open source stand-in for Segoe UI (installed on this
  Mac today), answering your note that SF Pro "feels foreign". Each product's name is still its own lockup cut from
  its Microsoft film, shown once, then the Microsoft logo on a matching ground.
- **Hook** (+0.85): something moves on frame 0 in all five and the first word is up by 0.25 s.
- **Sound** (+1.1): the impact is audible at every reveal and every tap, send and landing has a click or pop, made
  by hand (Photonz has no sound effects).
- **Ending** (+0.95) and **footage** (+1.0): end cards of 4 to 5 s that push and fall with the music; the product
  fills the frame on a third to all of the beats.
- **Music**: every score is one generation in one major key with its hit on the reveal; all five mixes now read
  -15.3 to -16.1 LUFS (three were -21 to -26 before the fixes).

**What did not move, and why**
1. **Transitions, 3.0 again.** Every cut is a hard cut on the beat grid, because a push between enlarged or cropped
   clips still blinks (`a-push-between-enlarged-or-cropped-clips-slides`), and the ground flips light and dark.
2. **Sound, 3.2.** Raising the mix by ducking the music under the effects (the export pulls the whole mix down when
   loud sounds overlap) shrank the reveal hit in Clipchamp, Designer and Windows (Clipchamp +7.8 to +3.8 dB).
3. **Colour, 3.4.** Only Loop keeps one look throughout.
4. The judge also counts that much of the gain is borrowed: four of five openings and the best frames of Clipchamp
   and Windows are Microsoft's own shots cut again.

**What the fixes made worse** (from the judge's second pass): a one-frame lavender flash at 16.93 s in Clipchamp;
"Design it." over a sliding image edge at 23.45 s in Designer; Loop's new close-up cuts its title to "aces" at
17.3 s and its centred shot now shows a Word window; Edge's new tab strip smears at 22.1 s and its send tap lost its
click; Windows' hit rises 4 dB instead of 6.5.

## Music: one song per ad

| Ad | Takes made (single / arranged) | Passing the gate | Chosen take | Keys and tempo | Hit against the reveal |
| --- | --- | --- | --- | --- | --- |
| 4.1 Edge | 36 (15 / 21) | 6 | 7, arranged to 22.5 s | B major 6 of 6 windows, keyfit 1.0, steady | on 22.5 |
| 4.2 Loop | 54 (24 / 30) | 7 | 48, arranged to 18.3 s | C major 5 of 5, keyfit 1.0, 118 steady, hook back in 9 of 10 bars | 18.29 on 18.31 |
| 4.3 Clipchamp | 27 + a fix batch | 3 | 30, arranged to 21.29 s | D major (one G minor window raw, 20 to 25 s, the iv chord), 124 steady | 21.34 on 21.29 |
| 4.4 Designer | 334 (78 / 256) | 3 | 273, arranged to 22 s | D major 6 of 6, keyfit 1.0, 120 steady | 22.0 on 21.95 |
| 4.5 Windows | 234 (90 / 144) | 0 raw | 128, arranged to 32.73 s | D major, keyfit 1.0, share 0.89, 110 steady; fails its last window raw, passes 9 of 9 in the mix | 32.70 on 32.68 |

Every take was asked for one major key from the first prompt (Loop's first prompt gave mostly minor takes until it
said "sunny C major jingle, no minor chords"). Heroic epic and epic would not hold a key: 334 and 234 takes. Each
ad's Listen round puts its arranged take against its best single pass take, because the arranged takes of one ad
measure too close to hear apart. The loudness charts are beside this folder
(`../2026-11-30-reel-lab-4-ad-<n>-energy.png`).

## Found on the way

- **Exported sound is 44 ms late outside Apple's players.** A click at 1.000 s decodes at 1.044 s with ffmpeg and
  at 1.000 s with AVFoundation: the export's edit list does not skip the AAC encoder's priming. QuickTime and Safari
  are right; VLC, YouTube's ingest and the lab's own ffmpeg tools are not. The Designer builder had shifted every
  sound 48 ms early to match ffmpeg; that was undone. Filed `an-exported-video-s-sound-lines-up-with-the-pict` (p2,
  reproduced; `tools/av.swift` decodes the Apple way).
- **Changing a line's words drops its key word's colour and weight**, even when the key word stays. Filed
  `changing-a-line-s-words-keeps-its-key-word-s-col` (p2, reproduced); the narrowed box that breaks the new line is
  on `making-text-bigger-widens-its-box-instead-of-bre`.
- **A document vanished mid-build again** (Loop's first, with 30 takes): on
  `find-out-why-open-videos-vanished-from-the-probe`.
- Gaps already owned went onto their tasks: sound effects (`reel-sound-effects-that-belong-to-the-music-vari`), the
  music yield per genre, the 35 minute make_music hang and the quiet mixes
  (`music-for-a-product-reel-builds-a-quiet-open-a-r`), all hard cuts (`a-push-between-enlarged-or-cropped-clips-slides`).
- Batch 5 (Google, YouTube, Nike) is filed as `reel-lab-batch-5-google-youtube-and-nike-ads-eac`.

## Where everything is

- Briefs: `ADS.md` (the five briefs and genres), `BRIEF.md` (the builder brief, on top of batch 3's), `REFS-<product>.md`
  (two Microsoft films each, facts and claims to avoid, footage, three conceits).
- Grades: `grades.json` (one judge, first pass and a `revised` object per film after the fixes).
- Measures: `energy.json`, `ref-measures/`, `tools/` (energy4.py for the charts, av.swift for Apple-timed audio).
- Masters, sheets, build scripts and the first versions: `~/Movies/Photonz Sizzle Masters/reel-lab-4/<n>/`.
  Microsoft's films: `~/Movies/Photonz Sizzle Masters/brand-refs/<product>/`.

## For batch 5 (lessons)

- Research every brand first, in parallel (two films, facts, 6 to 14 clean clips, the lockup), then build one at a
  time; it took 13 minutes for five products.
- An open type face that matches the brand, never the brand's wordmark set as type.
- Never shift sound to match ffmpeg; subtract 0.044 s from ffmpeg readings of an export.
- Tune the riser, impact and pops to the take's key: the shared impact on C# turned key windows minor twice.
- Word the music prompt for one major key from the first batch; heroic epic and epic need the most takes.
- Measure loudness before the judge, and keep the impact's lead over the music when raising the mix (duck under the
  hit, not under every effect).
- Check every cut for a one-frame gap after re-trimming (Clipchamp 1.93 and 16.93 s), and every line's last frame
  for a word pushed out or sliding over an edge.
