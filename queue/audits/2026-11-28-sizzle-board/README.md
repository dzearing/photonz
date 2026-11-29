# Sizzle reference board, measured (2026-11-28)

This board replaces the remembered numbers in `queue/audits/2026-11-28-sizzle-research.md` with measured ones. 20 official launch films were downloaded at 1080p and measured by script; 16 of them are music-led sizzles and the cross-film medians below use only those 16. The other 4 are voice-led (a founder, a presenter or a creator talking) and are kept on the board as a contrast, not as a target. Every film is under 3 minutes except the iOS 26 Liquid Glass film (4 min 34 s), of which only the first 120 s were measured.

The machine-readable board is `board.json` next to this file (one object per film). The films themselves live outside the repo in `~/Library/Caches/photonz-sizzle-refs/films/<id>.mp4`, with the measuring scripts and 1 fps contact sheets beside them (`scripts/`, `sheets/`).

## How it was measured

* **Length, size, frame rate**: ffprobe.
* **Cuts**: ffmpeg's scene score for every frame. Live-action and high-contrast films use a threshold of 0.30 (counts at 0.25 and 0.40 are in `board.json`; on Arc 1.0 they are 20, 19 and 14, so the count moves about 25 per cent across that range). Motion-design films built from near-black or near-white UI (Linear, v0, Cursor, Framer, Notion, Raycast 2026, Creator Studio, Vercel Ship) barely register at 0.30 (Linear Agent scores 0 cuts), so they use 0.08 with cuts closer than 0.5 s merged; each was checked against its contact sheet. **Dissolves, morphs and camera moves are not counted as cuts**, so motion-design films undercount; v0 has no detectable cut at any threshold because the whole film is one virtual camera move.
* **Sections**: hook, build, peak, reveal and end card were set by hand from the contact sheet, the loudness curve and the cut density, to 0.1 s. Cuts per minute count the cuts inside a section, not the one that opens it.
* **Music**: librosa beat tracking for tempo and beat times; RMS loudness every 0.25 s; ffmpeg `silencedetect` at -40 dB for 0.25 s.
* **On-beat share**: the share of cuts within 60 ms of a tracked beat, next to the share a randomly placed cut would get given that film's beat rate. The pipeline was checked on a synthetic film whose 12 cuts sit exactly on a click track: it scored 11 of 12 on beat against 24 per cent by chance, so it can see beat-locked cutting when it is there.
* **Gap before the reveal**: a dip of 9 dB or more under the 75th-percentile level of the 20 s before the reveal, ending between 1.5 s before and 0.5 s after the reveal starts.
* **Uncertain**: tempo on ambient or voice-heavy tracks (librosa falls back to about 117.5 BPM when the pulse is unclear: 8 films read exactly 117.5, so treat those tempos as unknown); section boundaries are judgement to about 1 s; type size and words per card were read off 240 px thumbnails, so they are approximate; music character was read from the loudness curve, not listened to.

## Cross-film summary (16 music-led films)

Medians, with the range in brackets.

| Measure | Median (range) |
|---|---|
| Length | 59.7 s (30.1 to 116.7) |
| Tempo | 120.2 BPM (99.4 to 143.6); 123 BPM (99.4 to 143.6) in the 12 films with a clear pulse |
| Cuts per minute, whole film | 18.6 (0 to 51) |
| Hook: length / share of film / cuts per min | 4.5 s (3 to 10.1) / 8% (4 to 16) / 15.5 (0 to 75) (present in 16 of 16) |
| Build: length / share of film / cuts per min | 33.5 s (10.9 to 84) / 53% (25 to 82) / 25.1 (0 to 52.2) (present in 16 of 16) |
| Peak: length / share of film / cuts per min | 8.7 s (2.1 to 28) / 11% (3 to 31) / 17.2 (0 to 257.1) (present in 14 of 16) |
| Reveal: length / share of film / cuts per min | 4.9 s (2 to 27) / 11% (3 to 33) / 0 (0 to 47.7) (present in 15 of 16) |
| End card: length / share of film / cuts per min | 4.5 s (1 to 9.5) / 7% (1 to 25) / 0 (0 to 21.1) (present in 16 of 16) |
| Cuts per min in the 7 hard-cut films (Arc, Raycast Windows, Stripe, MacBook Pro, Screen Studio, Figma 2025, Figma 2024): hook / build / peak / reveal / end card | 16.2 / 46.8 / 44.5 / 13.6 / 0.0 |
| First cut | 3 s (0.1 to 22.8) |
| Gap (dip) before the reveal | 7 of 16 films; length 0.75 s (0.25 to 5.25), depth 13.1 dB (9.1 to 27.5). None of them is true silence |
| Loudness jump of 3 dB or more on the reveal or end-card cut | 13 of 16 films; median biggest jump 5.1 dB (-0.9 to 15.2) |
| Cuts within 60 ms of a beat | 27% of 398 cuts in 14 films, against 25% by chance (z = 0.88, not significant); per film 26% (8 to 44) against 24% (22 to 28) by chance |
| Shot lengths within 1/8 beat of a whole number of beats (phase-free test) | 23% of 360 shots, chance 25% |
| Where the loudest 4 s sits | build 7, peak 4, reveal 4, hook 1, end card 0 |
| End card hold | 4.45 s (1 to 9.5) |
| End card level against the loudest 4 s | -13.6 dB (-34 to 0.2) |
| Most words on one text card | 4 (2 to 7) |
| Cap height of the main type, share of frame height (eyeballed) | 4% (1.5 to 12) |

What the numbers say in plain words:

* **Cutting is not locked to the beat.** Across 398 cuts the share near a beat is what chance gives, and the shot lengths are no more often whole numbers of beats than chance either. What does line up with the music is the few big moments: in 13 of 16 films the cut into the reveal or the end card comes with a jump in level of 3 dB or more.
* **The build is the busy part, not the peak.** In the hard-cut films the build runs about 47 cuts a minute (a shot every 1.3 s). The peak is a short burst at a similar rate (Figma 2025 is the only one near 4 cuts a second, for 2 s); the reveal slows right down, and the end card is a held frame.
* **The end card is long and quiet.** About 4.5 s, with the music already falling: the end card sits about 14 dB under the loudest stretch, which is in the build or peak, never the end card.
* **A gap before the reveal is common but not universal, and it is a dip, not silence.** 7 of 16; most are under a second; Screen Studio's is an 11 s quiet pad (the last 5.25 s of it 27 dB down) that turns the story.
* **Type is small and short.** At most about 4 words to a card, and a cap height of about 4 per cent of the frame. Only Arc's word cards (about 12 per cent) and the single-word cards in Creator Studio and Notion go big.

## Where the measurement contradicts the memory-based research

| Research doc said (from memory) | Measured |
|---|---|
| Cuts land on downbeats; reveals on the drop | Cuts sit on beats no more than chance (27% against 25%). The reveal or end-card cut does carry a level jump in 13 of 16 |
| Peak runs 2 to 4 shots a second | Median peak is 17 cuts a minute (all films) or 45 (hard-cut films). Only Figma 2025 reaches about 4 a second, for 2.1 s |
| Build runs one shot per 2 to 4 s | Hard-cut builds are faster: about one shot per 1.3 s. Motion-design builds have almost no cuts at all: they move the camera instead |
| Act shares 20% hook, 50% build, 20% peak, 10% end card | 8% hook, 53% build, 11% peak, 11% reveal, 7% end card |
| Hook in the first 1 to 2 s | The hook lasts about 4.5 s, usually one or two shots, and the first cut comes at about 3 s (5 of 16 hooks have no cut at all) |
| A 0.3 to 1 s silence before the reveal | 7 of 16 have a dip of 9 dB or more, median 0.75 s; none is true silence (-40 dB) |
| End card held 2 to 3 s | Median 4.45 s, range 1 to 9.5 s |
| Headlines are large, 2 to 5 words | Words per card fits (at most about 4). Size does not: the median cap height is about 4% of the frame |
| Linear films run 45 to 90 s | The two Linear films measured are 30 s and 55 s |
| Raycast: red and dark grade, keycap overlays | The two Raycast films measured are monochrome (archive footage, black chrome) with no keycaps |
| Figma Config openers run 2 to 4 min | The Config launch films are 80 s; the long openers were not measured |
| The window floats over a dark or soft gradient, never a desktop | True for Cursor (wallpaper) and the rebuilt-UI films; Screen Studio and the MacBook Pro film show the real app on a real laptop in a real room |

## The films

### 1. Arc 1.0 | Everything or nothing (The Browser Company, 2023)

https://www.youtube.com/watch?v=n5Vwrj1gEWs · 34.3 s · 1672x1080 at 29.97 fps · music-led, archival + UI

| Section | Seconds | Share | Cuts/min |
|---|---|---|---|
| hook | 0 to 5.1 | 15% | 0 |
| build | 5.1 to 21.2 | 47% | 52.2 |
| peak | 21.2 to 24.4 | 9% | 18.8 |
| reveal | 24.4 to 29.6 | 15% | 11.5 |
| endCard | 29.6 to 34.3 | 14% | 12.8 |

Measured: 19 cuts at threshold 0.3 (33.2 a minute); tempo 136 BPM; cuts on a beat 21% against 28% by chance; gap before reveal none; loudest 4 s at 26.25 to 30.25 s; level change on key cuts: reveal +5.3 dB, endCard -0.2 dB; end card 4.7 s.

* **Camera**: Locked-off archival footage; the UI shots hold still with a slight push. No 3D moves.
* **App presentation**: Archive clips of failed 'version 1.0' inventions in a rounded film-frame border with a tiny caption; the app appears only in the last 8 s as raw full-screen captures of real Arc pages.
* **Type**: Serif, white on black or over footage, 1 to 2 words per card ('can mean', 'everything', 'nothing', 'Arc', 'v1.0', 'Today'), cut in hard, about 15 per cent of frame height.
* **Transitions**: Hard cuts only; the word cards are their own shots between clips.
* **Music**: Bed starts on frame 1 and stays level (about -9 dB RMS); loudest 26 to 30 s under the UI reveal. No dropout.
* **The idea**: Frames the launch with a joke about every other version 1.0 that flopped, so the product shows up as the punchline.

### 2. A New Start | Raycast for Windows (Raycast, 2025)

https://www.youtube.com/watch?v=QTcUR5BjN2M · 52.9 s · 1920x1080 at 24 fps · music-led, archival + UI

| Section | Seconds | Share | Cuts/min |
|---|---|---|---|
| hook | 0 to 4.5 | 8% | 26.7 |
| build | 4.5 to 24 | 37% | 49.2 |
| peak | 24 to 33.9 | 19% | 30.3 |
| reveal | 33.9 to 48 | 27% | 17 |
| endCard | 48 to 52.9 | 9% | 0 |

Measured: 29 cuts at threshold 0.3 (32.9 a minute); tempo 136 BPM; cuts on a beat 39% against 27% by chance; gap before reveal 32.75 to 33.5 s, 10.2 dB down; loudest 4 s at 36 to 40 s; level change on key cuts: reveal +11.6 dB, endCard -10.2 dB; end card 4.9 s.

* **Camera**: Archive footage as found; the reveal is one long push through clouds and fog until the dark launcher resolves.
* **App presentation**: Thirty years of Windows nostalgia (Start button, Solitaire, BSOD, 'Please wait', error cascades, the shut down menu), then the Raycast window resolves dim and small out of fog. Raw captures, no device frame.
* **Type**: Monospace type-on 'DEAR START BUTTON' as a letter; end card in small condensed serif, 2 to 3 words ('Discover Raycast', 'Now on Windows').
* **Transitions**: Hard cuts through the montage, a glitch/datamosh on the BSOD, then slow dissolves through cloud into the product.
* **Music**: 1.9 s of silence opens it, then a bed with frequent dips (voice or letter reading likely, not verified by ear). Loudest 36 to 40 s, inside the reveal; level falls to -42 dB under the end card.
* **The idea**: A love letter to the Start button: the product is pitched as the next thing to sit where the Start button sat.

### 3. Introducing Linear Agent (Linear, 2026)

https://www.youtube.com/watch?v=mRql2VJ99gM · 54.9 s · 1920x960 at 60 fps · music-led, motion design (rebuilt UI)

| Section | Seconds | Share | Cuts/min |
|---|---|---|---|
| hook | 0 to 3 | 6% | 0 |
| build | 3 to 40.6 | 68% | 6.4 |
| peak | 40.6 to 45.1 | 8% | 0 |
| reveal | 45.1 to 50 | 9% | 0 |
| endCard | 50 to 54.9 | 9% | 0 |

Measured: 7 cuts at threshold 0.08 (7.6 a minute); tempo 117.5 BPM (pulse unclear); cuts on a beat 43% against 24% by chance; gap before reveal none; loudest 4 s at 3 to 7 s; level change on key cuts: reveal +3.7 dB, endCard -0 dB; end card 4.9 s.

* **Camera**: Continuous slow 3D tilt and drift over a dark UI that never sits flat; push-ins to the prompt field; one pull-back to the full app at 40 s.
* **App presentation**: Rebuilt, near-black Linear UI floating with no window chrome or backdrop: the panel itself is the frame; tight crops on a single field or list.
* **Type**: Almost none until the end: one line, small (about 5 per cent of height), soft-focus blur-in 'Linear. At your command'.
* **Transitions**: No hard cuts at all (scene score never passes 0.20); camera moves and blur-dissolves between UI states.
* **Music**: Quiet ambient bed at about -31 dB with one accent at 4 s and one at 41 s (the pull-back). No drop.
* **The idea**: One continuous camera move through a single conversation with the agent: the whole film is one task from prompt to plan.

### 4. Introducing v0: Generative UI (Vercel, 2023)

https://www.youtube.com/watch?v=By9wCB9IZp0 · 47.5 s · 1920x1080 at 60 fps · music-led, motion design (rebuilt UI)

| Section | Seconds | Share | Cuts/min |
|---|---|---|---|
| hook | 0 to 4 | 8% | 0 |
| build | 4 to 35 | 65% | 0 |
| peak | 35 to 38 | 6% | 0 |
| reveal | 38 to 40 | 4% | 0 |
| endCard | 40 to 47.5 | 16% | 0 |

Measured: 0 cuts at threshold 0.08 (0 a minute); tempo 99.4 BPM; cuts on a beat no cuts to test; gap before reveal none; loudest 4 s at 29.75 to 33.75 s; level change on key cuts: reveal -0.1 dB, endCard +0.2 dB; end card 7.5 s.

* **Camera**: One unbroken virtual camera: pans and eased zooms between the prompt bar and the generated page; a final pull-back reveals a wall of generations.
* **App presentation**: Rebuilt white UI on white, no window frame, with a cursor; the generated dashboard assembles in place.
* **Type**: Prompt text typed into a pill ('What will you ship?', 'A SaaS dashboard layout'); end card wordmarks v0, v0.dev, Vercel, one word each.
* **Transitions**: None detected (no scene score above 0.08; two faint changes at 0.06); every change is a camera move or an in-place UI morph.
* **Music**: Steady bed that climbs slowly from -24 to -17 dB, loudest 30 to 34 s, fades out over the last 3 s.
* **The idea**: Type a sentence, watch the page build itself: the prompt bar is the hero and the result appears without a cut.

### 5. Introducing Cursor 2.0 (Cursor, 2025)

https://www.youtube.com/watch?v=An8IM-kPyms · 64.5 s · 1920x1080 at 60 fps · music-led, motion design (real UI)

| Section | Seconds | Share | Cuts/min |
|---|---|---|---|
| hook | 0 to 4.5 | 7% | 0 |
| build | 4.5 to 42.6 | 59% | 3.1 |
| peak | 42.6 to 62.3 | 31% | 18.3 |
| endCard | 62.3 to 64.5 | 3% | 0 |

Measured: 9 cuts at threshold 0.08 (8.4 a minute); tempo 112.3 BPM; cuts on a beat 44% against 23% by chance; gap before reveal 60.75 to 61 s, 10 dB down; loudest 4 s at 43 to 47 s; level change on key cuts: endCard +5.8 dB; end card 2.2 s.

* **Camera**: Mostly locked frame on a large app window; eased zooms into the composer, the diff and the browser pane.
* **App presentation**: Real app captures (light theme) as a floating window on a soft painterly wallpaper; full-frame title cards on white between demos.
* **Type**: Small, regular-weight sentence cards centred on white, 4 to 7 words ('Run a task across multiple models.'), typed or faded on.
* **Transitions**: Soft fades between title cards and UI; one hard cut to the logo on black at 62.3 s.
* **Music**: Low ambient bed (about -31 dB) with no build; no drop; the logo comes in on the only hard cut.
* **The idea**: A calm feature list told as alternating sentence card and real demo, ending on a black logo slam.

### 6. Framer 3.0 with Agents, Branching, and a new Community (Framer, 2026)

https://www.youtube.com/watch?v=6aioEoCdBJw · 75.2 s · 1920x1080 at 29.97 fps · music-led, motion design (rebuilt UI)

| Section | Seconds | Share | Cuts/min |
|---|---|---|---|
| hook | 0 to 10.1 | 13% | 5.9 |
| build | 10.1 to 46 | 48% | 21.7 |
| peak | 46 to 54.2 | 11% | 14.6 |
| reveal | 54.2 to 62.4 | 11% | 14.6 |
| endCard | 62.4 to 71.9 | 13% | 6.3 |

Measured: 21 cuts at threshold 0.08 (16.8 a minute); tempo 123 BPM (pulse unclear); cuts on a beat 22% against 24% by chance; gap before reveal 53.75 to 54 s, 9.1 dB down; loudest 4 s at 34.25 to 38.25 s; level change on key cuts: reveal +1.9 dB, endCard +3.9 dB; end card 9.5 s.

* **Camera**: Constant drift and slow rotation in 3D; macro on a glowing Publish button; the peak pulls back from one site to a grid of dozens.
* **App presentation**: Rebuilt UI fragments in Framer blue on black, lit by a neon edge line that draws them on; multiplayer cursors with names; then real sites tiled.
* **Type**: Small white sentence over glass light streaks, built word by word ('Welcome to a whole new Framer', 'Design with agents'), 3 to 6 words.
* **Transitions**: Light-line wipes, glow blooms and dissolves; few hard cuts (5 at 0.30).
* **Music**: Opens silent then a steady bed from 2 s; loudest 34 to 38 s; drops about 10 dB at 50 to 53 s right before the type reveal; fades to silence over the logo.
* **The idea**: A line of light draws the product into being, then the type reveal rides glass light streaks.

### 7. Introducing Notion 3.0: Agents (Notion, 2025)

https://www.youtube.com/watch?v=R1cF4T4lgI4 · 90.0 s · 1920x1080 at 24 fps · music-led, motion design (rebuilt UI)

| Section | Seconds | Share | Cuts/min |
|---|---|---|---|
| hook | 0 to 4 | 4% | 30 |
| build | 4 to 72 | 76% | 17.6 |
| peak | 72 to 82 | 11% | 0 |
| reveal | 82 to 85 | 3% | 20 |
| endCard | 85 to 90 | 6% | 12 |

Measured: 26 cuts at threshold 0.08 (17.3 a minute); tempo 123 BPM; cuts on a beat 25% against 24% by chance; gap before reveal none; loudest 4 s at 64 to 68 s; level change on key cuts: reveal -1 dB, endCard +4.1 dB; end card 5 s.

* **Camera**: Flat 2D; eased zoom and pan inside the UI; crops tight on the prompt box; pull-back to a grid of agents at the peak.
* **App presentation**: Rebuilt Notion UI, black on white with a blue frame edge; hand-drawn mascot faces as characters; cursor visible.
* **Type**: Big bold sans, black on white, 4 to 5 words per line ('You assign the tasks.'), and one giant type-on word ('Create') filling the frame.
* **Transitions**: Cuts and slides between UI crops; mascot pops; a few full-frame type cards.
* **Music**: First 10 s quiet (about -30 dB) under the opening line, then an even bed near -14 dB to the end with no dropout.
* **The idea**: Your agents are characters: illustrated faces wearing hats stand in for the AI and make a dry workflow feel like a team.

### 8. AI that moves with you | Try Superhuman (Superhuman, 2026)

https://www.youtube.com/watch?v=DdDDuCEZHKw · 58.3 s · 1920x1080 at 30 fps · talking head (creator ad) · **not in the medians**

| Section | Seconds | Share | Cuts/min |
|---|---|---|---|
| hook | 0 to 14.8 | 25% | 0 |
| build | 14.8 to 45.2 | 52% | 5.9 |
| reveal | 45.2 to 54 | 15% | 0 |
| endCard | 54 to 58.3 | 7% | 0 |

Measured: 5 cuts at threshold 0.3 (5.1 a minute); tempo 117.5 BPM (pulse unclear); cuts on a beat 0% against 24% by chance; gap before reveal 44.25 to 45 s, 18.3 dB down; loudest 4 s at 5.5 to 9.5 s; level change on key cuts: reveal +14 dB, endCard +4.2 dB; end card 4.3 s.

* **Camera**: Locked medium shot of a creator on a sofa; screen inserts slide in as picture-in-picture.
* **App presentation**: Real app captures as large rounded cards over a blurred shot of the speaker.
* **Type**: None beyond small logo bug and end-card URL.
* **Transitions**: Hard cuts and slide-ins.
* **Music**: Speech throughout; short silences between sentences. Not a sizzle structure.
* **The idea**: A person explains it in her own words: trust from a face rather than from craft.

### 9. WWDC25: Say hello to Liquid Glass (Apple, 2025)

https://www.youtube.com/watch?v=Skd4U-srK80 · 86.4 s · 1920x1080 at 29.97 fps · presenter-led (WWDC developer intro) · **not in the medians**

| Section | Seconds | Share | Cuts/min |
|---|---|---|---|
| hook | 0 to 7.1 | 8% | 0 |
| build | 7.1 to 58 | 59% | 5.9 |
| peak | 58 to 70 | 14% | 10 |
| reveal | 70 to 82 | 14% | 15 |
| endCard | 82 to 86.4 | 5% | 0 |

Measured: 11 cuts at threshold 0.3 (7.6 a minute); tempo 117.5 BPM (pulse unclear); cuts on a beat 0% against 24% by chance; gap before reveal none; loudest 4 s at 76.5 to 80.5 s; level change on key cuts: reveal +0.5 dB, endCard -3.9 dB; end card 4.4 s.

* **Camera**: Slow macro pushes and gentle orbits over glass objects; locked frame on the presenter.
* **App presentation**: Single UI elements (a toolbar, one button) rebuilt as physical glass objects in a studio, then placed over photographic wallpapers; real water and glass as metaphor.
* **Type**: None on screen except the WWDC25 end mark.
* **Transitions**: Hard cuts and dissolves; morphs of the glass capsule.
* **Music**: Voice-led, many 0.3 to 1 s pauses between sentences; quiet bed under the glass shots.
* **The idea**: Explain a material by filming real water and glass next to the UI made of it.

### 10. Introducing Warp 2.0: The Agentic Development Environment (Warp, 2025)

https://www.youtube.com/watch?v=k9BRhSbVSpI · 146.6 s · 1920x1080 at 23.976 fps · presenter-led (founder VO) · **not in the medians**

| Section | Seconds | Share | Cuts/min |
|---|---|---|---|
| hook | 0 to 10 | 7% | 24 |
| build | 10 to 125.6 | 79% | 1 |
| peak | 125.6 to 140.7 | 10% | 15.9 |
| endCard | 140.7 to 146.6 | 4% | 0 |

Measured: 11 cuts at threshold 0.3 (4.5 a minute); tempo 117.5 BPM (pulse unclear); cuts on a beat 36% against 23% by chance; gap before reveal 140.5 to 140.75 s, 18 dB down; loudest 4 s at 93 to 97 s; level change on key cuts: endCard -6.3 dB; end card 5.9 s.

* **Camera**: Slow push-ins on the founder; window inserts slide in from the right.
* **App presentation**: Real app captures in a floating window with a warm gradient frame, composited beside the speaker.
* **Type**: Huge split title cards over the speaker ('Warp 2.0', 'Warp Drive'), plus big benchmark numbers (71%, #1).
* **Transitions**: Hard cuts between angles; windows slide on and off.
* **Music**: Speech-led throughout; no musical peak.
* **The idea**: The founder makes the case on camera and the product sits beside him as proof.

### 11. Stripe Sessions 2024 (Stripe, 2024)

https://www.youtube.com/watch?v=KH0_HM6e66w · 108.9 s · 1920x1080 at 23.976 fps · music-led event recap with sound bites

| Section | Seconds | Share | Cuts/min |
|---|---|---|---|
| hook | 0 to 7.4 | 7% | 16.2 |
| build | 7.4 to 60 | 48% | 44.5 |
| peak | 60 to 88 | 26% | 62.1 |
| reveal | 88 to 105.6 | 16% | 47.7 |
| endCard | 105.6 to 108.9 | 3% | 0 |

Measured: 84 cuts at threshold 0.3 (46.3 a minute); tempo 117.5 BPM (pulse unclear); cuts on a beat 23% against 24% by chance; gap before reveal 87.25 to 88.25 s, 14.9 dB down; loudest 4 s at 4.5 to 8.5 s; level change on key cuts: reveal -7.8 dB, endCard +7.4 dB; end card 3.3 s.

* **Camera**: Handheld and gimbal live action: crowd sweeps, stage wides, macro on payment terminals.
* **App presentation**: Live event footage; product appears on stage screens and devices, never as a clean capture.
* **Type**: Lower thirds for speakers; logo lockup 'stripe SESSIONS' as a white-label box on a gradient mesh at start and end.
* **Transitions**: Hard cuts on a fast rhythm (84 cuts in 109 s), a few flash bursts (8 cuts in 64 to 66 s).
* **Music**: Driving bed under speaker sound bites; loudest at 5 to 9 s (the logo); a speech-led lull at 36 to 41 s.
* **The idea**: Energy of a room full of people: the brand is the event, the product is what people are holding.

### 12. New MacBook Pro with PROLED XDR Display: The first-ever Mac with Touch (Apple, 2026)

https://www.youtube.com/watch?v=hnZI5uUSdEo · 116.7 s · 1920x1080 at 23.976 fps · music-led, live action + device

| Section | Seconds | Share | Cuts/min |
|---|---|---|---|
| hook | 0 to 7 | 6% | 0 |
| build | 7 to 91 | 72% | 25.7 |
| peak | 91 to 104 | 11% | 9.2 |
| reveal | 104 to 110 | 5% | 0 |
| endCard | 110 to 111.7 | 2% | 0 |

Measured: 39 cuts at threshold 0.3 (20 a minute); tempo 143.6 BPM; cuts on a beat 24% against 28% by chance; gap before reveal none; loudest 4 s at 86 to 90 s; level change on key cuts: reveal -0.1 dB, endCard +7.1 dB; end card 1.7 s.

* **Camera**: Wide-angle FPV moves: fast push-ins, whip pans with motion blur, orbiting drone over rocks; almost nothing is static.
* **App presentation**: The real device in real places, screen composited at full brightness; spec lines float in 3D in the scene next to the laptop.
* **Type**: Short spec lines, 2 to 5 words ('Up to 2000 nits peak brightness', '3 pounds light', 'MagSafe'), small, tracked into the scene, faded on.
* **Transitions**: Hard cuts and whip-pan match moves; two near-silent breaths at 28 s and 39 s.
* **Music**: Driving track from 1 s; two dropouts (28 s at -37 dB, 39 to 40 s at -31 dB); a softer stretch 91 to 96 s then the build to the last hit at 110 s; logo then 5 s of black silence.
* **The idea**: Take the laptop everywhere in one breathless camera move; the lid closing on the Apple logo is the full stop.

### 13. Introducing Screen Studio 4.0 (Screen Studio, 2026)

https://www.youtube.com/watch?v=MxAa8g8qFz4 · 82.6 s · 1440x1080 at 23.976 fps · music-led, live action + UI

| Section | Seconds | Share | Cuts/min |
|---|---|---|---|
| hook | 0 to 7.5 | 9% | 16 |
| build | 7.5 to 28 | 25% | 46.8 |
| peak | 28 to 37.2 | 11% | 58.7 |
| gap | 37.2 to 49 | 14% | 20.3 |
| reveal | 49 to 76 | 33% | 37.8 |
| endCard | 76 to 81.7 | 7% | 21.1 |

Measured: 50 cuts at threshold 0.3 (36.3 a minute); tempo 123 BPM; cuts on a beat 34% against 25% by chance; gap before reveal 43.5 to 48.75 s, 27.5 dB down; loudest 4 s at 33.25 to 37.25 s; level change on key cuts: reveal +15.2 dB, endCard -1.2 dB; end card 5.7 s.

* **Camera**: Shallow-focus close-ups of hands, eyes and screen; macro over the Dock; slow push-ins.
* **App presentation**: Real app filmed on a real MacBook in a dim room, mixed with clean full-screen captures; the camera bubble and zoom features shown in-frame.
* **Type**: Small white sans over footage, 3 to 6 words, two-part lines ('Focus on your ideas' / 'We'll take care of the rest', 'Your camera' / 'Your layout').
* **Transitions**: Hard cuts accelerating to about one per second at the peak; then an 11 s quiet stretch; feature beats cut on the music after.
* **Music**: Builds to the loudest point at 33 to 37 s (about -7 dB), then drops by up to 27 dB to a quiet pad from 37.5 to 48.5 s while the old recording goes in the Trash; the beat returns at 49 s with the reveal.
* **The idea**: Live the pain first (a failed screen recording), go quiet, then show the fix: the gap is the turn of the story.

### 14. Introducing Linear Releases (Linear, 2026)

https://www.youtube.com/watch?v=6dIwFoQ0eVg · 30.1 s · 1920x960 at 60 fps · music-led, motion design (rebuilt UI)

| Section | Seconds | Share | Cuts/min |
|---|---|---|---|
| hook | 0 to 4.7 | 16% | 12.8 |
| build | 4.7 to 15.6 | 36% | 11 |
| peak | 15.6 to 21.7 | 20% | 0 |
| reveal | 21.7 to 26 | 14% | 0 |
| endCard | 26 to 30.1 | 14% | 0 |

Measured: 4 cuts at threshold 0.08 (8 a minute); tempo 112.3 BPM (pulse unclear); cuts on a beat 50% against 22% by chance; gap before reveal none; loudest 4 s at 17.75 to 21.75 s; level change on key cuts: reveal -0.2 dB, endCard +4.9 dB; end card 4.1 s.

* **Camera**: Slow lateral drift and tilt across branching issue lines; boards fanned in 3D depth.
* **App presentation**: Abstract rebuilt data (issue ids on branching curves) and tilted release boards, grey on black.
* **Type**: Monospace capitals with a block cursor typed on, 1 to 4 words ('PLAN AND TRACK RELEASES', 'RELEASES', 'AVAILABLE NOW'), small.
* **Transitions**: Soft dissolves through black; no hard cuts.
* **Music**: Quiet ambient bed (-22 to -30 dB); loudest 17.8 to 21.8 s, then it thins under the type-on and fades on the logo.
* **The idea**: Releases drawn as a river of issues branching and merging: the data itself is the visual.

### 15. New Raycast. Coming 2026 (Raycast, 2025)

https://www.youtube.com/watch?v=Mi173xGb0ZA · 38.6 s · 1920x1080 at 30 fps · music-led, motion design (rebuilt UI)

| Section | Seconds | Share | Cuts/min |
|---|---|---|---|
| hook | 0 to 4 | 10% | 15 |
| build | 4 to 26.2 | 57% | 18.9 |
| gap | 26.2 to 28.3 | 5% | 28.6 |
| reveal | 28.3 to 36 | 20% | 0 |
| endCard | 36 to 38.6 | 7% | 0 |

Measured: 9 cuts at threshold 0.08 (14 a minute); tempo 129.2 BPM; cuts on a beat 29% against 27% by chance; gap before reveal 26.75 to 28 s, 13.6 dB down; loudest 4 s at 21.5 to 25.5 s; level change on key cuts: reveal +9.1 dB, endCard +2.4 dB; end card 2.6 s.

* **Camera**: Extreme macro on the launcher with shallow depth of field; slow slides over a black chrome surface.
* **App presentation**: Rebuilt launcher UI isolated on liquid black chrome; one element at a time (search field, emoji grid, voice wave).
* **Type**: Tiny monospace caps with wide spacing, 2 to 4 words per card ('NEW LAUNCHER DESIGN', 'NEW RAYCAST COMING 2026'), one card per second at the end.
* **Transitions**: Slides and focus pulls; hard cut to black for the type cards.
* **Music**: Loud, punchy bed (-8 dB) with clear dips; a 2 s dip at 26 to 28 s under 'Checking for updates...' then the loudest hit at 28.3 s on the cut to the type cards.
* **The idea**: Treat the launcher like jewellery: macro lens, black chrome, one control at a time.

### 16. Introducing Apple Creator Studio (Apple, 2026)

https://www.youtube.com/watch?v=ISYIEmQxs2M · 35.1 s · 1920x1080 at 23.976 fps · music-led, kinetic type + UI

| Section | Seconds | Share | Cuts/min |
|---|---|---|---|
| hook | 0 to 3 | 9% | 20 |
| build | 3 to 16 | 37% | 36.9 |
| peak | 16 to 26 | 28% | 24 |
| reveal | 26 to 29 | 9% | 0 |
| endCard | 29 to 30 | 3% | 0 |

Measured: 13 cuts at threshold 0.08 (22.2 a minute); tempo 117.5 BPM (pulse unclear); cuts on a beat 8% against 24% by chance; gap before reveal none; loudest 4 s at 18 to 22 s; level change on key cuts: reveal +3.1 dB, endCard -20.6 dB; end card 1 s.

* **Camera**: Mostly flat; device and UI crops scale in; a hand enters frame once.
* **App presentation**: Black stage; app timelines and canvases as isolated objects; app icons as a Dock row.
* **Type**: The star: one word or two per card ('One', 'Endless', 'Prompt it.', 'Perform it.', 'Scrap it.'), large, each word animated in its own style (blur, glitch, colour, distortion).
* **Transitions**: Type morphs and in-place style changes; almost no hard cuts (1 at 0.30).
* **Music**: Steady bed from 1 s; a dip at 22 s; last hits at 25 to 28.5 s; then 5.6 s of silent black.
* **The idea**: Verbs as the montage: each word is styled the way the app would make it.

### 17. Vercel Ship 2024 (Vercel, 2024)

https://www.youtube.com/watch?v=PHvw0IP7dEU · 35.9 s · 1920x1080 at 60 fps · music-led, motion design (macro of web page)

| Section | Seconds | Share | Cuts/min |
|---|---|---|---|
| hook | 0 to 3 | 8% | 20 |
| build | 3 to 16.3 | 37% | 31.6 |
| peak | 16.3 to 20 | 10% | 16.2 |
| reveal | 20 to 24 | 11% | 0 |
| endCard | 24 to 33.1 | 25% | 0 |

Measured: 9 cuts at threshold 0.08 (15 a minute); tempo 117.5 BPM (pulse unclear); cuts on a beat 33% against 23% by chance; gap before reveal none; loudest 4 s at 21.75 to 25.75 s; level change on key cuts: reveal +6 dB, endCard +1 dB; end card 9.1 s.

* **Camera**: Macro, shallow-focus tilts across a printed-looking page; letters drift past the lens.
* **App presentation**: The event website itself, shot as a physical object with depth of field; particles dissolve type and logo.
* **Type**: Huge cut-up 'SHIP' letters, then small monospace date and URL cards ('23 MAY 2024 NEW YORK CITY').
* **Transitions**: Particle dissolves and focus pulls; a few hard cuts.
* **Music**: Sparse first 10 s, then the bed kicks in at 11 s and holds -9 dB from 20 to 28 s; fades out over the wordmark.
* **The idea**: Make a web page feel physical: macro lens, depth of field, ink-like particles.

### 18. All the launches at Config 2025 | Figma (Figma, 2025)

https://www.youtube.com/watch?v=NHodnYFUT_I · 81.2 s · 1920x1080 at 24 fps · music-led, motion design (real UI + graphics)

| Section | Seconds | Share | Cuts/min |
|---|---|---|---|
| hook | 0 to 4.5 | 6% | 40 |
| build | 4.5 to 70.5 | 81% | 49.1 |
| peak | 70.5 to 72.6 | 3% | 257.1 |
| reveal | 72.6 to 77 | 5% | 13.6 |
| endCard | 77 to 81.2 | 5% | 14.3 |

Measured: 69 cuts at threshold 0.3 (51 a minute); tempo 129.2 BPM; cuts on a beat 27% against 26% by chance; gap before reveal none; loudest 4 s at 71.75 to 75.75 s; level change on key cuts: reveal -0.9 dB, endCard -1.3 dB; end card 4.2 s.

* **Camera**: Flat 2D; scale snaps, slides and quick zooms to the cursor.
* **App presentation**: Real Figma UI cropped tight with named multiplayer cursors; product names on full-frame colour cards; heavy illustrated artwork as content.
* **Type**: Product name cards, 2 words, medium size, often split into a grid ('Fig/ma Sit/es'); end line 'All in Figma'.
* **Transitions**: Hard cuts on a fast grid (69 in 81 s), shape wipes, a 2 s flash montage (9 cuts in 71 to 73 s).
* **Music**: Bed in from 1 s, steady around -15 dB, loudest 72 to 76 s on the closing line, out by 79 s.
* **The idea**: A chaptered product roll call (Sites, Make, Draw, Buzz), each chapter a name card then two or three cuts of the product.

### 19. All the Launches at Config 2024 | Figma (Figma, 2024)

https://www.youtube.com/watch?v=0wCIP2Ox-EQ · 80.1 s · 1920x1080 at 24 fps · music-led, motion design (real UI + graphics)

| Section | Seconds | Share | Cuts/min |
|---|---|---|---|
| hook | 0 to 8 | 10% | 75 |
| build | 8 to 74 | 82% | 24.5 |
| reveal | 74 to 76 | 2% | 0 |
| endCard | 76 to 80.1 | 5% | 0 |

Measured: 38 cuts at threshold 0.3 (28.5 a minute); tempo 107.7 BPM; cuts on a beat 24% against 22% by chance; gap before reveal 72.5 to 72.75 s, 13.1 dB down; loudest 4 s at 40 to 44 s; level change on key cuts: reveal +0.9 dB, endCard +1.1 dB; end card 4.1 s.

* **Camera**: Flat 2D; snap zooms to the cursor; giant cursor as a character.
* **App presentation**: Real UI cropped tight and scaled up, with an oversized black cursor; product names on colour cards.
* **Type**: Product names on colour cards, 2 words ('Figma Slides', 'Dev Mode', 'Figma AI'), white, medium.
* **Transitions**: Hard cuts, stop-motion shape animation in the hook, scale wipes.
* **Music**: Even bed from frame 1 at about -12 dB with no dynamic arc; fades in the last 2 s.
* **The idea**: Roll call again: one colour card per launch, then the cursor does the talking.

### 20. iOS 26: Introducing Liquid Glass (Apple, 2025)

https://www.youtube.com/watch?v=jGztGfRujSE · 273.8 s (first 120 s measured) · 1920x1080 at 29.97 fps · presenter-led (WWDC keynote segment) · **not in the medians**

| Section | Seconds | Share | Cuts/min |
|---|---|---|---|
| hook | 0 to 12.3 | 10% | 19.5 |
| build | 12.3 to 104.3 | 77% | 14.3 |
| reveal | 104.3 to 113 | 7% | 0 |

Measured: 29 cuts at threshold 0.3 (14.5 a minute); tempo 117.5 BPM (pulse unclear); cuts on a beat 18% against 23% by chance; gap before reveal none; loudest 4 s at 5.75 to 9.75 s; level change on key cuts: reveal +2.3 dB; end card not reached.

* **Camera**: Slow architectural glides in the hook; presenter on a slow dolly; product macros with slow orbit; the reveal is a slow push over a dark glass rim.
* **App presentation**: Devices in hand and on desks; UI elements rebuilt as glass in extreme macro; presenter between.
* **Type**: Title 'Liquid Glass' in glass material, large, centred, only once.
* **Transitions**: Hard cuts and dissolves; the reveal fades from dark.
* **Music**: Voice-led; a music bed under the hook; the reveal at 104 s rides a swell (loudest of the back half at 107 s).
* **The idea**: Build the material as an object before naming it; the name appears made of the material.
