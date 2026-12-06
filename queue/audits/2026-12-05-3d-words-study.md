# 3D words and end cards: what launch films do (study, 2026-12-05)

Task: `3d-words-and-end-cards-that-look-designed-not-li`.

## What was looked at

- **96 end cards**: the last lit frame of every cached launch film under
  `~/Movies/Photonz Sizzle Masters/brand-refs/` (17 brands: Google's Pixel
  films, Nike, Spotify, Airbnb, YouTube, Duolingo, and Microsoft's Windows,
  Edge, Copilot, Designer, Teams, Office, OneDrive, Outlook, Loop, Clipchamp
  films). Frames: `~/Movies/Photonz Sizzle Masters/end-card-study/`; two labelled
  contact sheets in `queue/reels/private/2026-12-05-end-card-study-sheet-{1,2}.png`
  (private: brand marks stay out of the public repo).
- **3D in the body of the films**: the Pixel "design" films
  (`google/35tYgtOzyXs_sheet24.png`), where the 3D is the product itself.
- **Take 1's end card**: `queue/reels/2026-12-04-the-photonz-reel-take-1-...mp4`
  at 37.5 s (`2026-12-05-3d-words-take1-before.png`).

## What they share

1. **3D type at the end: 0 of 96.** Every end card is a flat wordmark or icon plus
   wordmark. The few with dimension put a real object in the frame (a debossed
   swoosh on a notebook, a phone on a table), never extruded letters.
2. **Small.** Of the 69 cards that are a wordmark on a backdrop, the mark spans a
   median **24%** of the frame's width (10th to 90th percentile 5% to 59%, the top
   end being big lockups like "BREAKING4"). Take 1's word spanned **59%** at 37.5 s
   and more as it flew in.
3. **One colour.** White, black or the brand's one colour; multi-colour logos keep
   their own flat colours. No gradient runs through any of the 96 wordmarks.
4. **Plain or softly lit backdrop**, often the last shot blurred or a soft gradient;
   at most one short line or address under the mark.
5. **When 3D appears (the product films)**: satin and anodised surfaces, brushed or
   bead-blasted metal, glass; one soft key from above; edges machined so the chamfer
   catches **a thin bright line** while the face stays calm; motion is a slow turn of
   a few degrees and light travelling across the surface.

## The rules, as built

- Words extrude from the **font's own outlines**, not a traced picture.
- The standard look is **satin**, a **chamfer** (not a round pillow), depth about
  **16% of the cap height**, chamfer about **3%** (looks range 2.5% to 4%; a chamfer
  of 1.5% to 5% and a depth of at most 25% is the bar). Take 1: a round bevel of 5.3%
  and a depth of 48%.
- Four looks: satin, brushed metal, glass, graphite. Gloss stays readable in old
  documents but is not offered first and the skill never picks it.
- A dark softbox studio for solids: faces mirror the dark wall and stay calm, a
  45 degree chamfer on a letter's top mirrors the softbox overhead and lights up
  as one line. Moving the scene light (`set_light` keys) runs that line along the
  letters: the light sweep.
- The skill says: the end card is flat by default; 3D rarely, restrained, one
  colour, barely turned, light doing the work.

## Measured

| | take 1 | new (satin standard) | bar |
|---|---|---|---|
| outline error against the font, worst | 1.03 px | 0.0005 px | < 0.5 px |
| outline error, 99th percentile | 0.93 px | 0.0005 px | |
| runs straying past 1 px (spikes, bumps) | 1 to 2 | 0 | 0 |
| chamfer, share of cap height | 5.3%, round | 3.0%, chamfer | 1.5% to 5% |
| depth, share of cap height | 48% | 16% | at most 25% |
| face pixels burnt to white | 0.2% | 0% | under 5% |
| highlight share (lit 0.2 past the word's median) | 0.8% (render), 2.8% (reel frame) | 2.3% | under 20% (refs p90 33%) |
| mean saturation of the word | 0.54 (reel frame) | 0.09 (a neutral colour) | refs 0.15 to 0.82 |

Highlight share and saturation did **not** separate take 1 from the references:
the references' range is wide because of multi-colour logos and white wordmarks,
and take 1's shine was small. What read amateur was the geometry (a deep pillowy
round bevel, spikes, a word filling the frame) and the colour treatment (a gradient
through the letters), which the geometry bar and the skill's rules address. Measured
by `Tests/PhotonzRenderTests/EndCardTypeTests.swift` (frames with
`PHOTONZ_ENDCARD_OUT=<folder>`, reel frames with `PHOTONZ_ENDCARD_REEL=<folder>`)
and, for the reel frame and references, `/tmp/refstat.py`-style PIL measures
written into this task's log.
