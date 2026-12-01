# Reel lab rubric (batch 1, reused by every later batch)

Each line is scored 1 to 5 with ONE sentence of evidence naming the second (or frame on the sheet) it is
seen at. 5 = indistinguishable from the reference films on this line; 4 = a pro would accept it;
3 = competent but plainly amateur next to the references; 2 = a visible problem a viewer notices;
1 = broken or absent.

1. Hook in the first 2 s: does the first frame and the first two seconds make you want to keep watching?
2. Footage presentation: is the app legible, isolated and framed (backdrop, crop, corner, shadow) the way the
   references present their UI?
3. Motion quality: eased, purposeful moves; nothing dead still; no hitch, jitter or drift; motion blur where
   things move fast.
4. Type: words per card (at most 4), size, weight, placement, entrance; legible on what is behind it.
5. Transitions: cuts and transitions fit the style and land cleanly.
6. Music fit and build: does the track suit the mood and build from intro to peak, falling under the end card?
7. Sound design: hits, risers, whooshes, a dip before the reveal; any gaps, clicks or seams.
8. Pacing against the music: section lengths and cut rate against the measured board (hook about 8%, build
   about 55%, reveal at about 74%, end card 4 to 5 s); big moments land on big musical moments.
9. Colour and finish: one look across the film, grade, contrast, no washed or muddy frames.
10. Ending: end card held 4 to 5 s (shorter for a 15 s film), clean lockup, music falling, about 1 s tail.

Also give an overall out of 10 on the same scale the 2026-11-28 benchmark used (Screen Studio 4.0 = 8,
Linear Agent = 6, the agent Photonz benchmark reel = 5, the agent Ghoztty benchmark reel = 3).

## Originality: a gate, from batch 6 on (2026-12-01)

The user, 2026-12-01: "i feel like these ads you're making are clones of existing ads." They were: batches 3 to 5
were mostly the brands' own footage re-cut (measured per ad in `queue/audits/2026-12-01-reel-references-before.md`).
The references are there to measure the FINISH against (pace, type, sound, ending), never to copy. Lines 1 to 10
grade how close the finish gets; nothing in them rewards using the reference's shots, story or words.

An ad passes the gate only when all five hold, measured by `node queue/bin/reel-refs.mjs` from its document:

1. **Ours fills at least half the picture's seconds**: our own captures of the real product, Photonz titles,
   backdrops, shapes and anything we made. A held frame of their film is theirs.
2. **The films it is judged against fill a quarter or less.** Their end card lockup counts here.
3. **Its own story**: not the reference's conceit or arc ("a prompt is typed, images bloom, the name lands" is
   theirs if their film does it).
4. **Its own order**: our beats do not come in the reference's order.
5. **Its own lines**: no line is a reference's line or a cut of one ("Describe it. Design it." out of "If you can
   describe it, you can design it." is theirs).

The judge writes an 11th line, **Originality**, scored 1 to 5 with its evidence (5 = a viewer who knows the
reference would not connect them; 1 = a re-cut of it), and an ad that fails the gate is not posted until it passes.
Every ad is posted with its references: `reel-add.mjs <ad> --private --refs <source.json>` (the source shape is in
`queue/reels/README.md`), so the Reels page shows the films, the sources bar and how ours differs beside it.
