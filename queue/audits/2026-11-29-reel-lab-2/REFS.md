# Reel lab batch 2: Microsoft's own ads as references

Ten films, two per product, all from official Microsoft channels: the bar the five spec ads (ADS.md) are graded
against. Measured 2026-11-29 with the board's `analyze.py` and the lab's `music_rank.py`, into `ref-measures/`.

Films, sheets and audio stay outside the (public) repo, in `~/Movies/Photonz Sizzle Masters/brand-refs/<product>/`
(`<id>.mp4`, `<id>_sheet24.png`, 1 fps `<id>_sheetN.png`, `<id>.wav`); first and last 14 s at 1 fps in `_tails/`.

How to read the numbers:
- **cuts/min** is the board's hard cut count (scene score over 0.30). Microsoft's motion films move on ONE canvas
  (push, morph, camera fly) and score near zero, so a second figure, **soft/min** (score over 0.12, 0.4 s apart),
  counts their transitions too.
- **hit** is `music_rank.py`'s second of biggest level rise (it only looks after the first 20%), with its rise in dB.
  Where the real entry is earlier, the loudness curve line says so.
- **reveal** is read off the 1 fps sheets (name or logo, then end lockup). **bpm** is librosa's whole film tempo;
  key share under 0.5 means the key read is not to be trusted.
- Nobody listened to these films: genre, sound design and voiceover notes are read from the loudness and onset
  numbers and the pictures. Voice was not separated out, so films with people talking (both Teams, the Excel spot)
  have the least trustworthy key and hit readings; their bpm still holds on the music bed.
- **on beat** is the share of hard cuts within 60 ms of a beat, against chance for that beat grid.

## 1. Microsoft 365 Copilot (ad 2.1: 45 s, epic build, reveal 33 s)

### Microsoft 365 Copilot | Transform your business (B4mJO6F5kok)

Microsoft Copilot channel, https://www.youtube.com/watch?v=B4mJO6F5kok, uploaded 2024, 60.0 s.
Film `~/Movies/Photonz Sizzle Masters/brand-refs/copilot/B4mJO6F5kok.mp4`, sheet `.../copilot/B4mJO6F5kok_sheet24.png`.
Cuts 20 = 20.0/min hard, 35/min soft; cuts tighten to every 0.5 to 0.7 s from 50 to 56 s. Hit 54 s (rise 1.9 dB,
weak); real entry 9 s (-28 to -16 dB) and a flat compressed bed after. Reveal: no name until the
M365 Copilot lockup at 55 s, Microsoft at 56 to 59 s. 136 bpm steady, on beat 0.25 vs chance 0.27.

- Hook: a typed prompt bubble ("Hey", "Hey Copilot,") on a warm 3D desk set, then a stat card at 4 s ("2x faster
  responses", "3x higher response satisfaction") on a ribbon swirl. Words first, product later.
- UI: glass panels floating in a soft rendered room (pastel peach, lilac), tilted in 3D with shallow depth of
  field; Outlook, Teams and Planner windows dolly past; a large arrow cursor clicks. App icons (W, X, P, O, Teams)
  ride a flowing ribbon in the last third.
- Type: one sentence per card, 3 to 7 words, regular weight Segoe-like sans in a white pill or straight on the
  backdrop; prompts type on letter by letter.
- Colour: the Copilot gradient (violet, pink, peach, teal) over warm off-white; end on pure white.
- Music: bright pop-electronic at 136 bpm, quiet for 8 s, full at 9 s and held flat; the energy shows in the
  cutting rather than in the level, which speeds up into the 55 s lockup. 1 s of silence at the very end.
- End card: M365 Copilot icon and two-line wordmark centred on white (about 1 s), then the Microsoft logo (3 s).

### Microsoft Copilot: Work, transformed (c5dsS21bt04)

Microsoft Copilot channel, https://www.youtube.com/watch?v=c5dsS21bt04, uploaded 2026, 62.9 s.
Film `.../copilot/c5dsS21bt04.mp4`, sheet `.../copilot/c5dsS21bt04_sheet24.png`.
Cuts 0 hard, 3.8/min soft (9.8, 20.9, 22.0, 48.0 s): one continuous canvas. Hit 22 s (rise 3.1 dB); loudest
40 to 44 s; the bed drops at 45 s (-24 to -31 dB) and is silent from 58 s. Reveal: lockup at 55 s, "The best AI for
work" 57 to 59 s, Microsoft 60 s. 117.5 bpm drifting 108 to 117; G major/E minor, key share 0.92.

- Hook: a blank prompt box, "+" and a caret, typing "So..." in the first 2 s. The newest brand language: pale sage
  off-white, black send button, nothing else on screen.
- UI: flat at true scale, no device, no tilt: prompt bars, a step list ticking itself off, a spreadsheet, a
  PowerPoint title slide, a Teams call tile with a violet focus ring. The camera pushes into one element and the
  next grows out of it; no hard cuts at all.
- Type: a phrase builds across 4 s: "Copilot has *transformed* / the way / *you* work". Light grey sans with ONE word
  per line in a serif italic. 2 to 4 words on screen at a time; photos of people pop in around the words.
- Colour: near monochrome, just the product colours inside the UI; the Copilot gradient appears only in the logo.
- Music: soft electronic pulse, never loud (-24 to -29 dB); the music comes down for the closing line ("And
  there's more to come"), and the logo lands over a fading bed, not on a hit.
- End card: Copilot icon over a two-line "Microsoft 365 / Copilot" lockup (2 s), tagline in the serif italic mix
  (3 s), Microsoft logo (2 s): 7 s of end in all.

## 2. Microsoft Teams (ad 2.2: 30 s, playful, reveal 22 s)

### Welcome to the New Era of Microsoft Teams (1BLiwgyLH0A)

Microsoft Teams channel, https://www.youtube.com/watch?v=1BLiwgyLH0A, uploaded 2023, 101.4 s.
Film `.../teams/1BLiwgyLH0A.mp4`, sheet `.../teams/1BLiwgyLH0A_sheet24.png`.
Cuts 38 = 22.5/min hard, 28/min soft, a cut about every 2.5 s and steady from start to end. Hit 40 s (rise 4.5 dB);
level flat at -13 to -16 dB the whole way, with 1 s dips (to -20 or -23) as breaths before section changes. Reveal:
"New Teams" toggle peels off at 10 s; "Microsoft Teams" lockup 98 s. 123 bpm (117 to 126), on beat 0.29 vs chance
0.25.

- Hook: live action, a whip pan through a home and an office in the first 2 s, then people on a call. Picture
  first, then the UI.
- UI: full-bleed Teams windows on the Windows 11 bloom wallpaper; extreme macro push-ins on one control
  ("Chat", the "New Teams" toggle) that tilt and peel like paper; call tiles cut against the real people.
- Type: giant stat cards in Teams purple on lavender ("0.9", "up to 2x faster"), 1 to 4 words, semibold; one word
  tag cards at the end ("Faster", "Smarter") with a gradient fill.
- Colour: Teams purple #5B5FC7 to lavender, Windows blue for the wallpaper, warm natural light in live action.
- Music: upbeat indie pop at about 123 bpm, full from the first second, no build; the playfulness comes from emoji
  bursts and cuts on reactions. Sound design is light: UI pops and reaction pings.
- End card: two word cards (Faster, Smarter), then "Microsoft Teams" with the Microsoft logo on white (3 s).

### Get Started with Microsoft Teams Premium: The smart place to work (jnkXIdNmng0)

Microsoft Teams channel, https://www.youtube.com/watch?v=jnkXIdNmng0, uploaded 2024, 60.8 s.
Film `.../teams/jnkXIdNmng0.mp4`, sheet `.../teams/jnkXIdNmng0_sheet24.png`.
Cuts 28 = 27.6/min hard, 31.6/min soft (one every 2.2 s, faster at 33 to 37 s). Hit 28 s (rise 2.5 dB); level flat at
-15 to -18 dB. Reveal: "Microsoft Teams Premium" title card at 7 s, lockup 57 to 59 s. 117.5 bpm; G major, key share
0.92. Cuts on beat 0.43 vs chance 0.23: cut to the music.

- Hook: dark, moody live action (cafe, kitchen, plant floor), a person on a phone call, 1.4 s shots.
- UI: Teams windows on a flat violet field, rotated in 3D perspective and sliding across frame; real people on calls
  composited next to them; a cursor clicks Start meeting, End meeting and toggles.
- Type: one thin title card, "Microsoft Teams Premium", in Teams purple on white, 3 words, held 2 s. Otherwise the
  UI carries the words.
- Colour: deep violet backdrop against dark, cinematic live action; white title cards.
- Music: steady mid-tempo electronic pulse with no real build; the cutting carries the energy. Its people
  talk to camera, so expect voiceover over the bed (see the caveat above).
- End card: "Microsoft Teams" (Microsoft in grey, Teams in purple), then the Microsoft logo lockup (3 s).

## 3. OneDrive (ad 2.3: 60 s, emotional, reveal 44 s)

### Microsoft OneDrive Mobile App (Ba7zone0Xk0)

Microsoft Copilot channel, https://www.youtube.com/watch?v=Ba7zone0Xk0, uploaded 2025, 30.1 s (70 M views, so run
as a paid spot).
Film `.../onedrive/Ba7zone0Xk0.mp4`, sheet `.../onedrive/Ba7zone0Xk0_sheet24.png`.
Cuts 3 = 6/min hard, 21.9/min soft (morphs at 5.0, 6.9, 9.5, 13.3, 14.8, 17.4, 18.8, 22.9, 25.0 s). Hit 6 s (rise 7.2
dB, from -22 to -13 dB) right after the name at 3 s; a 1 s break to -24 dB at 21 s before the device shots.
Reveal: cloud 2 s, "OneDrive" wordmark 3 to 4 s, Microsoft at 28 s. 117.5 bpm steady; A major, key share 0.83.

- Hook: a playful 3D cluster of clay-like blue objects (folders, a lock, a camera) spinning in mid-air, which
  collapses into the OneDrive cloud by 2 s. The name lands at 3 s, then the music opens up.
- UI: the phone app as a thick glossy slab, tilted hard in 3D, with fluffy blue and teal props (pom-poms, flowers,
  a clock) pushing through; photos fan out of the screen and fly as a ribbon. Later, real devices on styled
  tables (phone, laptop) for the "wherever you are" line.
- Type: short centred lines, 3 to 7 words, regular weight dark grey sans ("Protect what's important", "Share and
  relive the moment", "Access and edit your files wherever you are"), fading in over the scene.
- Colour: OneDrive blue into sky blue, cream, butter yellow and sage accents; soft studio light.
- Music: bright, warm pop with plucks; quiet 3D intro, the band enters on the logo (the hit 2 to 3 s after the
  name), one breath at 21 s, then out. Whooshes on each photo fly-through.
- End card: Microsoft logo on white with "Download Now" (2 s). No OneDrive lockup at the end: the name was the hook.

### Unveiling the next generation of OneDrive (DzXBdc8Dfmg)

Microsoft Design channel, https://www.youtube.com/watch?v=DzXBdc8Dfmg, uploaded 2023, 60.1 s.
Film `.../onedrive/DzXBdc8Dfmg.mp4`, sheet `.../onedrive/DzXBdc8Dfmg_sheet24.png`.
Cuts 1 hard (the end), 10/min soft: continuous camera through one glass world. Hit 12 s (rise 3.2 dB); the level dips
to -21 at 8 s, then jumps to -10 at 10 s and holds loud (-9 to -11 dB) to the end. Reveal: glass cloud icon 8 to 9 s,
Microsoft four squares in glass at 56 s, Microsoft logo 57 to 59 s. 117.5 to 123 bpm; key share 0.58.

- Hook: abstract 3D shapes (violet discs, an orange petal) tumble in a pale void; at 2 s a search field types
  "Help me get organized" like a prompt.
- UI: the OneDrive web app as frosted glass panels floating in mist; a "Browse files by People / Meetings" nav in
  macro; file cards on rails at a steep angle; a liquid drop and ripple as a transition; a paper-plane cursor.
- Type: almost none outside the UI. The product speaks through its own labels.
- Colour: very pale lavender-grey with pastel accents (pink, mint, yellow folders); the cloud is the only saturated
  blue. Liquid glass and caustics everywhere.
- Music: cinematic electronic, a held-breath dip at 8 s under the cloud reveal and a full drop at 10 s, then
  sustained energy with glassy tick and chime sound design on each element. The emotional shape the 2.3 brief
  wants: reveal the mark in a hush, then open up.
- End card: folders scatter to petals, then the four Microsoft squares in frosted glass flatten to the logo (4 s).

## 4. Office: Word, Excel, PowerPoint (ad 2.4: 15 s, tense reveal, reveal 11 s)

No 2023 to 2026 music-led suite film was found on Microsoft's channels, so: the last suite film (2022) and a 2026
Excel TV spot. Rejected `s4oY-MjSe3Y` (2026 suite film, 126 s, talking head; files in `brand-refs/rejected/`).

### Microsoft Office Apps | Windows 11 (R1JEJbQAME8)

Microsoft Design channel, https://www.youtube.com/watch?v=R1JEJbQAME8, uploaded 2022 (outside the 2023 to 2026
window; chosen as the suite's most recent design film), 86.1 s.
Film `.../office/R1JEJbQAME8.mp4`, sheet `.../office/R1JEJbQAME8_sheet24.png`.
Cuts 13 = 9.1/min hard, 16.7/min soft. Hit 80 s (rise 7.1 dB) just before the logo at 81 to 82 s, after a dip to -31
dB at 77 s. Real entry at 12 s (-23 to -10 dB). The bed peaks at -7 dB. Reveal: W/X/P glass shapes 8 to 10 s,
taskbar icons about 14 s, Microsoft logo 82 s. 123 bpm; key share 0.47.

- Hook: a slow dolly through an empty, sunlit white studio; nothing moves but light for 6 s. A quiet open.
- UI: real Word, Excel and PowerPoint windows on a laptop and as huge macro close-ups (ribbon, Undo/Redo, a
  comment card); glass cutouts of the app colours stand on the desk like sculpture.
- Type: oversized UI headlines typed in the documents themselves ("New Windows 11 Aesthetic", "Simplified Int|",
  "New Dark Mode"), 2 to 3 words, light weight, with a live caret.
- Colour: white and soft blue by day, then a hard switch to a dark navy night for dark mode at 63 s; Word blue,
  Excel green and PowerPoint orange only as accents.
- Music: electronic with a clear build to 12 s, sustained mid section, a breath at 40 s, a darker second act, a
  silence at 77 s, then a final hit into the logo. The 15 s spec should compress this: hush, build, a drop of
  near silence, hit on the reveal.
- End card: Microsoft logo on black, built from the Windows mark (4 s).

### Simplify data with Copilot in Excel | Microsoft TV Commercial (Ndj9Jk-tGKo)

Microsoft Copilot channel, https://www.youtube.com/watch?v=Ndj9Jk-tGKo, uploaded 2026, 30.1 s, an NFL TV spot.
Film `.../office/Ndj9Jk-tGKo.mp4`, sheet `.../office/Ndj9Jk-tGKo_sheet24.png`.
Cuts 11 = 21.9/min hard, 41.9/min soft (shots of 0.5 to 1.3 s in the opening at 2 to 7 s). Hit 27 s (rise 7.6 dB)
after a drop to -31 dB at 23 s; it lands on the super "Simplify data with Copilot in Excel" (26 s) and the lockup
(28 s). 92 bpm; C# major family, key share 0.67. Coaches talk on camera, so
expect dialogue.

- Hook: the M365 Copilot logo on cream for 2 s, then a hard cut to night football, a player breathing under
  stadium lights. Tension from the first shot.
- UI: real Excel on a laptop in the scene, then full-frame macro of the Copilot pane: "Hi, how can I help you?", a
  prompt typing "linebacker prospects with 40-yard times under 4.6", a chart building. UI and drama shots
  alternate about every second.
- Type: one white supered line over picture (6 words) at the end; the rest of the words are the typed prompt.
- Colour: dark teal-green grade with warm sodium highlights; the UI is the only bright white. Lockup card in cream.
- Music: tense, low, slow hip-hop tempo with a pulse; it pulls out to near silence at 23 s, then a big hit at 27 s
  under the line and the lockup. The best match for the 2.4 shape (tension, a gap, the hit on the reveal).
- End card: M365 Copilot and NFL lockup with a "Learn more" pill and URL (1 s), then Microsoft with the same pill
  (1 s).

## 5. Outlook (ad 2.5: 30 s, calm premium, electronic, reveal 22 s)

### The new Outlook for Windows is here (Mei3QcQ66Mw)

Windows channel, https://www.youtube.com/watch?v=Mei3QcQ66Mw, uploaded 2023, 45.1 s.
Film `.../outlook/Mei3QcQ66Mw.mp4`, sheet `.../outlook/Mei3QcQ66Mw_sheet24.png`.
Cuts 11 = 14.6/min hard, 30.6/min soft. Cuts on beat 0.55 vs chance 0.29: the most on-beat film here. Hit 21 s
(rise 2.6 dB, weak): the music is full (-10 to -13 dB) from 1 s with no build; loudest 40 to 44 s under the end.
Reveal: "The new Outlook for Windows" lockup at 0 s, "Get more with Outlook" 40 s, Microsoft 365 44 s. 143.6 bpm
steady.

- Hook: the product name and icon on a warm, real desk scene in the first frame; the camera pushes into the
  laptop by 1 s.
- UI: a laptop in a real room on the left half, a flat Outlook-blue panel on the right half with the line; between
  those, macro glass close-ups (Editor suggestions fanning out as a 3D spiral, a "Connect" button pressed, a
  OneDrive attachment, dark mode toggles).
- Type: split screen, 3 to 6 words in two or three short lines, regular weight, dark on Outlook light blue, left
  aligned; the same layout repeats for each feature, like chapters.
- Colour: Outlook blue #0F6CBD and a pale sky panel; warm wood interiors; a dark mode sequence at 33 to 39 s.
- Music: upbeat electronic pop at 144 bpm, full the whole way, cut to the beat; whoosh and click sound design on
  each macro shot.
- End card: "Get more with Outlook" with the icon (2 s), the M365 app icons (1 s), Microsoft 365 with "Try the new
  Outlook today" (2 s).

### Outlook | a Microsoft Design video (dfWTGgi7xAs)

Microsoft Design channel, https://www.youtube.com/watch?v=dfWTGgi7xAs, uploaded 2022 (outside the window; chosen
over the rejected screen recording and the 2026 live action TV spot `bNGBHethTzs` because its calm design-led
build fits the 2.5 brief), 69.9 s.
Film `.../outlook/dfWTGgi7xAs.mp4`, sheet `.../outlook/dfWTGgi7xAs_sheet24.png`.
Cuts 3 = 2.6/min hard, 18.9/min soft. Silent first 1 s; then a long steady crescendo from -40 to -13 dB at 57 s
(loudest 54.75 to 58.75 s). Hit 17 s (rise 5.3 dB). The bed drops to -24 at 59 s, right before the end card;
seam 5.8 at 65 s (the end sting is new music). Reveal: "Try the New Outlook" toggle at 0 s, flipped on at 3 s, toggle
lockup again 64 to 66 s, icon 67 s. 99.4 bpm steady; A minor/C major, key share 0.71. On beat 0.0: picture moves to
the music by morphs, not cuts.

- Hook: a single toggle, "Try the New Outlook", on soft grey; it flips on at 3 s and the camera dives through it
  into a blue tunnel. One action, one idea, in 3 s.
- UI: abstract first (the design system: type ramp, swatches, controls as 3D tokens on a grid paper floor), then
  real Outlook windows lifting off a desktop, then a dark mode act with calendar and To Do in macro.
- Type: no captions at all. The only words are the toggle label and the UI itself.
- Colour: cool white grid with Outlook blue and glass; dark navy and magenta for the second act.
- Music: calm, steady electronic at 99 bpm that builds slowly and evenly for almost a minute; it pulls back before
  the toggle comes back, and the end card has its own soft sting. Click and whoosh sound design on every UI move.
- End card: the toggle line (3 s), the Outlook icon alone on white (2 s). No Microsoft logo.
- Rejected for Outlook: `9fEgd6WDP2w` (2024 "Copilot in Outlook | Prioritize my inbox"), a captioned screen recording.

## What all ten share (for the grader)

- End cards are short: product lockup 1 to 3 s, Microsoft logo 2 to 4 s, on white or black; never over 4 s each.
- Hard cuts run 0 to 28/min; motion films sit near zero hard but 10 to 22/min soft, so judge one-canvas ads on soft.
- Tense and emotional films put the hit on or just before the reveal (Excel spot 27 s on 26 to 28 s, Office 80 s on
  81 s, OneDrive name 3 s then hit 6 s, OneDrive design cloud 8 s then drop 10 s), usually after a dip of 8 to 15 dB
  (23 s, 77 s, 8 s, Outlook design 59 s). Flat-bed product films (Teams, new Outlook) build with the cut rate instead.
- Type is short: 1 to 7 words a card, regular or light weight; 2026 Copilot work sets one word in serif italic.
