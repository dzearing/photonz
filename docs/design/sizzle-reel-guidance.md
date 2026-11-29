# Sizzle reel guidance: the measured rules

Rules for an agent making a 45 to 60 s software sizzle reel. Every number comes from the measured board in
`queue/audits/2026-11-28-sizzle-board/` (README and `board.json`): 16 music-led launch films from Apple, Linear,
The Browser Company, Raycast, Figma, Stripe, Vercel, Framer, Notion, Cursor and Screen Studio, measured by script on
2026-11-28. "Median (range)" is over those 16 unless a rule says otherwise. Where the board contradicts
`queue/audits/2026-11-28-sizzle-research.md` (written from memory), the board wins.

## 1. Shape: five sections, the reveal at three quarters

| Section | Share of film | At 45 s | At 60 s | Measured median (range) |
|---|---|---|---|---|
| Hook | 8% | 0 to 4 s | 0 to 5 s | 4.5 s (3 to 10.1), 8% (4 to 16) |
| Build | about 55% | 4 to 28 s | 5 to 38 s | 53% (25 to 82) |
| Peak | 11% | 28 to 33 s | 38 to 44.25 s | 8.7 s (2.1 to 28), 11% (3 to 31); starts at 62% (34 to 87) |
| Gap (optional) | | 33 to 33.75 s | 44.25 to 45 s | in 7 of 16 films; 0.75 s (0.25 to 5.25) |
| Reveal | 11 to 15% | 33.75 to 39.5 s | 45 to 54 s | 4.9 s (2 to 27); starts at 74% of the length (56 to 92) |
| End card | 4.5 to 5 s flat | 39.5 to 44 s | 54 to 59 s | 4.45 s (1 to 9.5); starts at 92% (67 to 97) |
| Silent tail | | 44 to 45 s | 59 to 60 s | 1.1 s (0 to 5.6) of silence after the music ends |

* The hook is one or two shots, not a flurry: the first cut comes at 3 s (0.1 to 22.8), and 5 of 16 hooks never cut.
* Pick one conceit for the whole film and let every section serve it (failed version 1.0s for Arc, a letter to the
  Start button for Raycast, one task from prompt to plan for Linear Agent, the failed recording for Screen Studio).

## 2. Cut rate per section

Two styles were measured; choose one per reel.

**Hard-cut montage** (real footage or real UI clips; 7 films):

| Section | Cuts per minute, median (range) | Average shot |
|---|---|---|
| Hook | 16 (0 to 75) | 1 or 2 shots |
| Build | 47 (24.5 to 52) | about 1.3 s |
| Peak | 45 (9 to 257) | about 1.3 s, plus at most one burst of up to 4 cuts a second lasting no more than 2 s (only Figma 2025 does it: 9 cuts in 2.1 s) |
| Reveal | 14 (0 to 48) | 2 or 3 held shots |
| End card | 0 (0 to 21) | one held lockup, or 2 to 3 short cards |

**One-camera motion design** (rebuilt UI, no footage; 9 films): few hard cuts. Even at the low detection threshold
the build runs 18 changes a minute (0 to 37), and Linear Agent (6) and v0 (none) barely cut at all. The camera does
the cutting: eased push-ins, slow drift and tilt, and one pull-back at the peak that shows scale
(Linear Agent at 40 s, Framer at 48 s, v0 at 38 s, Notion at 77 s).

The memory-based doc's "2 to 4 shots a second at the peak, one shot every 2 to 4 s in the build" is wrong both ways:
builds are faster than that and peaks are not a sustained blur.

## 3. Music: sync the big moments, not every cut

* Tempo: 120 BPM median (99 to 144). Choose a track between 110 and 130 BPM.
* **Do not grade a reel on how many cuts sit on a beat.** Across 398 cuts in 14 films, 27% fall within 60 ms of a
  beat against 25% by chance (z = 0.88), and shot lengths are whole numbers of beats no more often than chance (23%
  against 25%). The method found beat-locked cuts on a synthetic test (11 of 12), so this is real: pro editors are
  not cutting every shot to the frame of a beat.
* **Do sync the reveal and the end card.** In 13 of 16 films the cut into the reveal or the end card brings a jump in
  loudness of 3 dB or more (median biggest jump 5.1 dB, up to 15.2). Put the reveal cut on the track's biggest hit.
* **Gap before the reveal is optional; if used, make it a dip, not silence.** 7 of 16 films dip 9 dB or more right
  before the reveal: median 0.75 s (0.25 to 5.25) and 13 dB deep (9 to 27.5). None goes to true silence. The long
  form is Screen Studio's 11 s quiet pad that turns the story, then the beat returns with the product.
* **The loudest stretch is in the build or peak** (11 of 16; the reveal in 4; the end card in none). The music is
  already falling under the end card: about 14 dB under the loudest 4 s (median -13.6 dB, range -34 to 0), and ends
  with about 1 s of silence.

## 4. End card

* Hold 4 to 5 s (median 4.45 s, range 1 to 9.5). The memory doc's 2 to 3 s is too short.
* Logo or wordmark first, then at most two short cards (URL, date, "Available now", price). Small type, centred, on
  black or white. Fade the music under it and leave about 1 s of silence at the end.

## 5. Type

* At most 4 words on a card (median of each film's longest card is 4, range 2 to 7). One line.
* Small: cap height about 4% of the frame height (1.5 to 12, eyeballed). Big type is the exception, kept for single
  words: Arc's word cards (about 12%), Creator Studio's verbs, Notion's one giant typed word.
* It enters by fade, blur-to-sharp, or type-on with a cursor (Linear Releases, Raycast 2026, Vercel). Split two-part
  lines are common (Screen Studio: "Your camera" / "Your layout").
* A run of one-word cards at about one a second is a strong peak device (Creator Studio: "Prompt it.", "Perform it.",
  "Scrap it."; Raycast 2026: "NEW LAUNCHER DESIGN" and three more, one a second).

## 6. Camera

* Nothing sits dead still in a motion-design reel: slow drift, tilt or push on every hold (Linear, Framer, Raycast
  2026, v0, Vercel).
* Macro and shallow depth of field make UI feel physical (Raycast 2026, Vercel Ship, Screen Studio).
* Pull back once, at the peak, to show many results at once (four films above).
* Flat 2D with snap zooms to the cursor also works when the content is colourful (both Figma films, Notion).

## 7. Presenting the app

* Isolate the UI: rebuilt or cleaned panels with no window chrome, on black or white, one control at a time
  (Linear, Framer, Raycast 2026, Notion, v0). This is the most common treatment among the 16.
* A floating window on a soft wallpaper is the plain alternative (Cursor); tight crops of the real UI with a big
  cursor are the third (Figma).
* Device frames are rare: the MacBook Pro film (a hardware film) and a few iPad shots in Creator Studio.
* Real footage of a person at a real Mac is how Screen Studio sells a screen recorder: worth copying for Photonz,
  which is also a Mac tool for recording and editing.

## 8. What not to copy

The voice-led films (Warp's founder, Apple's WWDC presenters, the Superhuman creator ad) cut 5 to 8 times a minute
and have no musical arc. They are on the board as a contrast. A sizzle reel is music-led.
