# Reel lab ads against their references: the before (2026-12-01)

The user, 2026-12-01: "i feel like these ads you're making are clones of existing ads." Measured for every posted
batch 3, 4 and 5 ad. The picture is read from each ad's Photonz document every 0.05 s on a 32 by 18 grid: each cell
is the topmost clip's source, or ours where no clip covers it (our type, backdrops and cards). Sources were traced
clip by clip from the builders' scripts and the batches' FOOTAGE tables (`node queue/bin/reel-refs.mjs`; the source
files are private, beside the ads). Kinds: **ref** cut from the films the ad was judged against (their end card
too), **brand** other films of the brand, **page** the brand's product pages and their imagery (batch 3's "captures"
were of Microsoft's signed-out page imagery), **ours** made by us. Lines: distinct on screen lines that are a
reference's words or a phrase cut out of one (product names not counted). Story, order, look: does ours follow
the reference (same, partly, own), judged from each film's beat sheet.

| Ad | Ref | Brand | Page | Ours | Lines theirs | Story | Order | Look | Gate |
| --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |
| 3.1 Microsoft 365 Copilot | 0% | 0% | 74% | 26% | 0 of 11 | partly | partly | partly | fail |
| 3.2 Microsoft Teams | 0% | 0% | 92% | 8% | 0 of 10 | partly | partly | partly | fail |
| 3.3 OneDrive | 16% | 0% | 64% | 20% | 0 of 12 | partly | partly | partly | fail |
| 3.4 Office: Word, Excel, PowerPoint | 7% | 0% | 84% | 9% | 0 of 7 | partly | partly | partly | fail |
| 3.5 Outlook | 16% | 0% | 75% | 9% | 0 of 5 | partly | partly | partly | fail |
| 3.6 Microsoft Copilot Cowork | 76% | 0% | 7% | 17% | 3 of 10 | same | same | partly | fail |
| 3.7 Microsoft Copilot Cowork | 13% | 0% | 74% | 12% | 1 of 7 | partly | partly | partly | fail |
| 3.8 Microsoft Copilot Cowork | 6% | 0% | 82% | 13% | 1 of 7 | partly | partly | own | fail |
| 4.1 Microsoft Edge | 65% | 33% | 0% | 2% | 1 of 6 | same | partly | same | fail |
| 4.2 Microsoft Loop | 78% | 9% | 0% | 14% | 0 of 6 | partly | partly | same | fail |
| 4.3 Microsoft Clipchamp | 51% | 48% | 0% | 2% | 1 of 7 | same | same | same | fail |
| 4.4 Microsoft Designer | 42% | 18% | 40% | 0% | 3 of 4 | same | partly | same | fail |
| 4.5 Windows 11 | 44% | 28% | 28% | 0% | 1 of 5 | partly | own | partly | fail |
| 5.1 Google Pixel 11 Pro | 49% | 37% | 0% | 14% | 4 of 6 | same | partly | same | fail |
| 5.2 YouTube | 50% | 16% | 0% | 34% | 5 of 6 | same | partly | same | fail |
| 5.3 Nike Running | 58% | 42% | 0% | 0% | 0 of 2 | same | partly | partly | fail |
| **All 16** (520 s) | 34% | 14% | 40% | 12% | | | | | 0 of 16 |

## What it says

- **None of the sixteen is ours.** Across 520 seconds of picture, 12% is ours, and that is our type, backdrops and plain cards around and between the brands' shots. No ad has a single shot we captured or made.
- **Batch 3 is the product pages re-framed** (64 to 92% page imagery in seven of eight); Cowork A is the launch film re-cut (76% from it, in nearly its order).
- **Batches 4 and 5 are the reference films re-cut**: 42 to 78% of each ad is the very films it was graded against, and the rest is the brand's other films and pages. Designer (4.4), Windows (4.5) and Nike (5.3) have no frame of ours at all.
- **No ad has its own story**: 7 of 16 follow a reference's story outright and the other 9 partly; only 3.8's look and 4.5's order are their own. Most end on the reference's own lockup. Lines are the reference's own in 5.2 (5 of 6), 5.1 (4 of 6) and 4.4 (3 of 4).
- **Why**: every batch brief asked for the brand's own footage to fill the frame (batch 5: "the product or the brand's own footage filling the frame on at least a third of the beats") and the rubric scores closeness to the references (5 = indistinguishable from them). Copying is what scored.

## What changes

The originality gate (`queue/audits/2026-11-29-reel-lab-2/RUBRIC.md`, from batch 6): ours fills at least half the
picture, the judged-against films a quarter or less, and the story, order and lines are not a reference's. Batch 6's
checklist now asks for it and for every ad to be posted with its references. Each ad's card on the Reels page shows
its reference films, the sources bar, these numbers and how ours differs, with a side by side player.
