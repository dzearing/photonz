# Lamplighter (Ghoztty, 30 s)

## The idea

Ghoztty is a terminal that agents open panes in, on command. The film is a
lamplighter's walk: a single small lantern drifts through a dark, foggy hall
of standing glass panes, and each pane wakes, its text glowing, as the light
reaches it. As the lantern moves, every pane's shadow swings round the wet
floor. At the end the camera rises and the hall turns out to be laid out as a
Ghoztty window, split into panes.

## Why it fits

Panes appearing on command is the product. A light that travels and wakes
things is the most direct way to show it without a screen recording, and fog
plus one moving bulb is where real light looks most like a film.

## The set

* A long hall with a wet stone floor (glossy, dark, some roughness so the
  reflections smear a little).
* Six standing panes of thick glass, about door height, in two rows of three.
  On each, a few lines of terminal text, which glow when the pane wakes.
* Dense haze low to the floor, thinning upward.

## The light plan

| Light | Where | What it reveals |
| --- | --- | --- |
| Lantern: a small bulb (omni), warm | Moves along the hall at knee height on a path between the panes | Haze round it, shadows of the pane frames swinging across the floor, a gleam on each glass edge it passes |
| Pane glow: each pane's text, emissive | Comes on as the lantern reaches it | The pane lights the fog in front of it and itself in the floor |
| Moon: a cold, dim directional light | From high behind | A faint rim on every pane so the hall reads before the lantern reaches it |

## Shot list

| # | Time | Shot | Camera | VFX it carries |
| --- | --- | --- | --- | --- |
| 1 | 0 to 5 s | Fog and dark. The lantern drifts in low from the left; the edge of the first pane catches it as a line of light | Tracks beside the lantern; shallow depth of field on the lantern | Travelling gleam, volumetric glow |
| 2 | 5 to 11 s | The lantern passes the first row; the panes' shadows swing round the floor as it goes; each pane wakes as it is reached | Slow dolly back ahead of the lantern | Moving shadows, reflections in the wet floor, emissive panes |
| 3 | 11 to 17 s | The lantern speeds up; three panes wake in rhythm with the beat | A whip after the lantern, then two cuts on the beat | Motion blur on the whip |
| 4 | 17 to 24 s | The reveal: the camera rises to look straight down; the six lit panes stand in the grid of a split Ghoztty window, the lantern in the middle. The music's big moment at 18 s | Crane up and tip down 90 degrees | Extruded solids lit by the scene, a beam of haze cut by the panes |
| 5 | 24 to 30 s | End card: the Ghoztty wordmark extruded in frosted glass, lit from behind by the lantern. Line: `Panes on command.` | Slow push in, focus pulls from the lantern to the wordmark | Focus pull |

## Materials

Wet stone floor, thick clear glass panes with bevelled edges, emissive
terminal text, frosted glass wordmark.

## Music

A low drone with a soft click for each pane that wakes, a pulse entering at
11 s, the full chord on the reveal at 18 s. Mastered to -14 LUFS, no rise over
6 LU in half a second.

## What it must not look like

No screen recording on a card, no terminal window flying in, no
headline-and-panel beats. It does not reuse the earlier Ghoztty reels
(reel-lab-1-4, the make_reel takes), whose shots are panes on a flat
backdrop.

## What Photonz needs for it

* A bulb that moves along a path: `set_light kind bulb`, keyed.
* Panes that stand turned in the room: under real light turned flat layers
  stand flat today, which is open on the real-light task.
* Text that glows and lights the fog: emission exists for a model's screen; an
  emissive extruded or flat piece under real light is to check at build time.
* A focus pull and motion blur under real light: missing today (filed).

## As shot (2026-12-10, pass 1)

Built by `Scripts/lamplighter-reel.mjs` through the agent tools on the probe.
What changed from the plan above, and why:

* **One row, not two.** Panes standing at different depths do not share a
  floor in a document: a solid further back drops to the floor while the
  words in front of it stay where they were laid. All six stand at one depth
  and the camera gives the hall its depth (low tracking shots, a whip).
* **The reveal is the panes gathering, not a crane.** A document's camera
  tips no further than 85 degrees and its set is a wall, so a straight-down
  look at a grid on the floor is out. Instead the six panes glide together
  into a 3 by 2 window on the music's peak (19.95 s), the top row coming to
  rest on the bottom row.
* **Terminals are words on the glass**: text layers 16 points in front of
  each pane (inside the pane, a card is pushed up onto its top edge). They
  wake with an opacity flicker as the lantern reaches them.
* **The wordmark is flat on the wall**, not frosted glass, with the lantern
  below the frame so it is lit without its orb burning the letters.

## As shot (2026-12-10, pass 2)

Pass 1's judges (5 and 4 overall) asked for cuts, framings that differ,
terminals you can read, the headline away from the frame's edge, a real focus
pull and an end card that moves. Pass 2 keeps the idea and re-shoots it:

* **Thirteen shots, cut on bar lines and on the half bar between**, so the
  grid is not a metronome: a macro on the first pane's foot as the lantern's
  line runs along it, the first terminal filling the frame as it wakes, the
  row at floor level with its reflection, the third pane from the right, the
  fourth terminal close behind a whip, the row from above, the headline, the
  last terminal waking, the panes lifting seen low and wide, the gather, the
  window, a macro on the window's seam, the end card.
* **A real lens per shot** (`focalLength` 24 to 85, `aperture` 2 to 4,
  `focusOn` the terminal or pane the shot is about) instead of the older
  blur, and a `pullFrom` the window to the wordmark on the end card.
* **The headline moved left** (x 200) and the lantern dimmed to half while it
  is on screen, so its glow no longer sits behind the words.
* **The end card pushes in** from the window to the wordmark for its whole
  six seconds.
* **No vendor names on the terminals**: the agents' commands read `agent`.
* Haze 0.06 to 0.035, dust 0.12 to 0.1, bloom 8 to 5.

## As shot (2026-12-10, pass 3)

Pass 2's judges (5 and 5 overall) asked for the product doing something
before the logo, fewer repeated gold pane dollies, a shorter end card whose
focus pull reads, calmer music and less glow on the headline. Pass 3:

* **The hero moment is the product's own move.** At 3 s the first terminal
  types `agent split right` letter by letter and the second pane slides out of
  the first and wakes: Ghoztty opening a pane on command, filmed at 85 mm with
  the camera easing back to take in both panes.
* **One dolly fewer, one shot in another colour.** The third-pane dolly is
  folded into the floor-level shot, and the high shot of the row (10 to 12 s)
  drops the lantern to a glimmer so the cool moonlit rim leads. A second cool
  shot, the whole window seen from above after the seam macro, replaces two
  seconds of end card.
* **A 4 s end card that racks in**: 85 mm at f1.4, opening focused short of
  everything (`focusDistance` 1.5, all soft) and coming sharp on the wordmark
  by 27.5 s. Pass 2's pull between the window and the wall did not read: at a
  wide framing they are too near each other in depth to part.
* **Music take 3** of the same request (6.3 LU at most, on the reveal), bloom
  5 to 3, the lantern at 0.35 under the headline.

## As shot (2026-12-11, pass 4)

The user on pass 2: "quite amazing but buggy, especially in how the glass
moves up without the text", "very jank". Pass 3's judges: speckle on the glass,
neighbours' words cut at the frame edge, a second line before the logo. Pass 4,
with the terminals now on the panes' faces and clear glass rendered clean:

* **The gather never passes one pane through another.** The three panes bound
  for the top row lift straight up in their own columns (16.25 to 17.8 s), then
  all six slide sideways on one shared curve (18.0 to 19.85 s), so each row
  closes like a zip. Pass 3 sent each pane on its own diagonal and they crossed.
* **The lantern glides.** It is keyed after the camera: the camera's Hold cuts
  were landing on the lantern's keys, so it sat still and jumped (14.2 s and
  16.35 s).
* **The moonlit rim is a glint, not a disc** (softness 1 to 0.4).
* **Close-ups hold one terminal**: pushed in at 8.5, 14 and 23 s so no
  neighbour's words are cut by the frame edge.
* **A second line**, "Every agent, one window.", on the wall above the window
  as it locks, before the end card.
* **Music take 3 with a level line**: 2.5 dB down through the middle and 2 dB
  on the hit, back over 2.4 s, so the loudest moment is the reveal and nothing
  rises more than 6 LU in half a second.
