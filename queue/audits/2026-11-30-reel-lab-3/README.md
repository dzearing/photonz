# Reel lab, batch 3 (2026-11-30): three Copilot Cowork ads and five re-cuts

## In one minute

Eight spec ads for Microsoft products. Three are new, for Copilot Cowork; five re-cut batch 2's ads to answer your
notes on their music and type. All were made through the Photonz agent tools alone on today's build (0.26.0, main at
33617a2ad, the loop's probe), except 3.1, re-typed this morning on 0.25.0. All are scored with music Photonz
generated for that edit, and one judge graded them against two of Microsoft's own films per product. **They are
spec ads, not made by or for Microsoft, and they stay on this Mac**: the Reels page (this Mac only),
`~/Movies/Photonz Reels`, and the masters, sheets, scripts and measures in
`~/Movies/Photonz Sizzle Masters/reel-lab-3/<n>/`. Nothing in this folder is a frame of an ad or of Microsoft's
films; the charts are loudness lines only.

| Ad | Product, length, music | Judge /10 | Batch 2 | Beats it? | Widest gaps (line scores of 2) |
| --- | --- | --- | --- | --- | --- |
| 3.6 Coming up fast | Copilot Cowork, 30 s, tense epic | **4** | new | | music (C minor), sound |
| 3.7 Launch | Copilot Cowork, 45 s, heroic epic | **3.5** | new | | hook, motion, sound |
| 3.8 While you're away | Copilot Cowork, 25 s, liquid drum and bass | **4.5** | new | | sound |
| 3.1 One prompt, re-typed | Microsoft 365 Copilot, 45 s, epic (batch 2's take kept) | **5** | 4.5 | yes, +0.5 | motion, sound |
| 3.2 A team's day | Microsoft Teams, 30 s, fun | **5** | 3.5 | yes, +1.5 | sound |
| 3.3 Every memory | OneDrive, 45 s, dance | **4.5** | 4.5 | **no, ties** | sound |
| 3.4 Done before Saturday | Office (Word, Excel, PowerPoint), 20 s, energetic | **5** | 3.5 | yes, +1.5 | (none under 3) |
| 3.5 A calmer inbox | Outlook, 30 s, warm trance | **4.5** | 3 | yes, +1.5 | hook, sound |

Batch average **4.5 of 10** (batch 2: 3.8, batch 1: 3.4). Microsoft's films sit at 7 to 9, so each ad is about 2.5
to 4.5 points from its references. The Cowork films are 7 (launch) and 8 (GA).

**OneDrive does not beat batch 2; it ties.** It fixes everything you named: a major key from the first bar instead
of F sharp minor, warm entrances, the product filling 11 of 19 shots, one OneDrive logo in Microsoft's own lettering,
then the Microsoft logo. The judge took it back for a flat bed from 16 to 33 s, a 7 s still end, and "On the web."
cut off at the frame edge (26.6 s). Batch 2's crescendo had scored higher on music.

**What changed in the music, against your note on each.**
- **Teams** ("not a consistent jingle"): one hook is stated in bar one and comes back in 82% of later phrases (the
  motif is 86% of all phrases), in D major throughout, steady 120, lifting on the reveal at 22 s.
- **OneDrive** ("depressing", "not fun"): bright dance in G major from the first bar; 8 of 9 windows read major.
- **Office** ("energetic but spazzy"): one steady G major groove at 124, beat spacing within 8 ms, phrases changing
  on the 4 bar lines, a step up at 8 s and a +12 dB hit on the reveal.
- **Outlook** ("boring and corporate"): warm trance in F major with a hook back in 93% of phrases, a quiet open, a
  lift at 7.5 s, a breakdown under the phone, and a release on the icon at 22.5 s.
- **Copilot**: batch 2's take 9 is kept; only the type changed, to big, moving lines that each say one thing.

**The three biggest gaps**

1. **Sound design is still the weakest line (2.1 of 5).** The only effects are one riser and one boom per ad, made
   with Make Music in a scratch video and laid by hand, and they sit 10 to 18 dB under the music, too quiet to hear.
   Nothing clicks on a tap, send, emoji or card. Went to `transitions-that-feel-expensive-a-modern-set-wit` (sound
   that lands with a transition) and into BUILDER-NOTES.md for batch 4 (lay effects at 0 to +3 dB).
2. **Every cut is a hard cut, because a push between enlarged or cropped clips blinks.** That measured 59x the
   transition's median at Cowork A 8.0 s and 42.9x at Teams 10.0 s; the bar is 3x. Every ad here zooms into the
   product, so no ad could use one. Filed p1 with a clean reproduction:
   `a-push-between-enlarged-or-cropped-clips-slides`. Transitions average 3.0 (batch 2: 2.6, all blur dissolves).
3. **Openings and endings hold still.** Four ads open on an empty frame, and the longest still holds are end
   lockups (3.1 holds 11 s, 3.7 and 3.3 4 to 7 s). Hook averages 2.75 and motion 2.9. In BUILDER-NOTES.md for
   batch 4.

**What moved since batch 2 (same rubric):**

| Line | Batch 2 | Batch 3 |
| --- | --- | --- |
| Hook | 2.6 | 2.75 |
| Footage | 3.0 | 3.0 |
| Motion | 2.6 | 2.9 |
| Type | 4.0 | 3.25 |
| Transitions | 2.6 | 3.0 |
| Music | 3.2 | 3.5 |
| Sound | 2.4 | 2.1 |
| Pacing | 3.0 | 3.75 |
| Colour | 3.8 | 3.5 |
| Ending | 3.4 | 3.25 |
| Overall | 3.8 | 4.5 |

- **Up:** pacing, music, transitions and motion. Reveals sat at 73 to 77% on the music's own hit, the end cards
  shrank, and no blur dissolves turned to mush.
- **Down:** type, because this judge read the bigger kinetic type harder: clipped lines at 7.5, 12.6 and 26.6 s and
  colliding words. Sound and colour also fell.

**Bugs and questions filed today:**
- `a-push-between-enlarged-or-cropped-clips-slides` (p1, reproduced on clean documents d2 and d3: 1.6x plain, 4.77x
  enlarged and cropped).
- `find-out-why-open-videos-vanished-from-the-probe` (p2: four open videos vanished under three agents; not
  reproduced in two tries).

Gaps already owned went onto their tasks: no Save As for a new video, and a recording added with no length erasing
later clips (both on `every-reel-feature-photonz-already-has-is-reacha`); stills held as clips (the same task); the
music yield per genre (`music-for-a-product-reel-builds-a-quiet-open-a-r`). Batch 4 (Edge, Loop, Clipchamp,
Designer, Windows) is filed as `reel-lab-batch-4-microsoft-edge-loop-clipchamp-d`.

## Music: one song per ad

Every ad's music is one `make_music` generation (no joins). This batch used the timing cue (`peakSeconds`), now one
generation arranged to an energy plan (since 7069827f2), alongside single-pass takes; the arranged take won every
new score. 192 takes were made across the seven new scores. The written gate reads the key per 5 s window and
counts the main key's share. It splits a I to V progression (C and G major) into two keys, so this batch adds a
second reading, `tools/keyfit.py`: how many windows fit the take's own main key. Both are reported. Measured on
each exported ad (take A):

| Ad | Takes / passing the written gate | Tempo windows | Keys per 5 s window | Gate share / keyfit | Hit against the reveal |
| --- | --- | --- | --- | --- | --- |
| 3.6 | 54 / 1 | 120 (read as 90, steady) | Cm Cm Cm C Cm Eb | 0.83 / n/a | 22.0 s on 22.0, +9.4 dB |
| 3.7 | 27 / 0 | 119.9, 119.8, 120.3, 119.9 | Em G C G C G G G G | 0.78 / 0.89 | 34.0 s on 34.0, +10.6 dB in 0.2 s |
| 3.8 | 21 / 4 | 172.0, 171.9 | C# C# Bbm C# Bbm | 1.0 / 1.0 | 18.0 s on 17.98, +4.6 dB |
| 3.1 | batch 2's take 9 | 117.1, 120.0, 120.1, 120.5 | D D D D Bm Bm D D Ab | 0.89 / n/a | 34 s on 34.0 (seam 5.96 at 40 s: the end card fade) |
| 3.2 | 27 / 5 | 120.0, 119.9, 120.1 | D D D D D D | 1.0 / 1.0 | 22 s on 22.0, +4.4 dB |
| 3.3 | 27 / 1 | 119.8, 122.4, 120.0 | G x8, Gm (final chord) | 0.89 / 1.0 | 34.0 s on 34.0, +5.4 dB |
| 3.4 | 18 / 5 | 123.9, 123.1 | G G G G | 1.0 / 1.0 | 15.45 s on 15.45, +12.1 dB |
| 3.5 | 18 / 0 | 128.0, 128.0, 128.1 | F C F F C Fm | 0.5 / 1.0 | 22.5 s on 22.5, +6.6 dB in 0.15 s |

Two ads meet the one-key bar only on the second reading: 3.7 has 7 of 9 windows on the written read and 3.5 has
3 of 6. Both are I to V splits, and both fit their main key in every window but one on keyfit. Only 3.6 is in a minor
key (tense epic allows it); the judge marked it down for that, as you would.

The energy charts are beside this folder (`../2026-11-30-reel-lab-3-ad-<n>-energy.png`): loudness every second for
takes A, B and C under the finished cut, with the cuts and the reveal. The two best takes of 3.2, 3.3, 3.5, 3.6,
3.7 and 3.8 are on the Listen page under the picture. 3.4's three takes measure too close to hear apart (within
2.3 dB everywhere), so it has no round. 3.1 keeps batch 2's music, which you already graded (5 and 4).

## Where everything is

- Briefs: `ADS.md` (the eight briefs), `BRIEF.md` (the builder brief), `BUILDER-NOTES.md` (every pitfall found today
  and the judge's lessons, for batch 4), `REFS-cowork.md` (the two Cowork films, the facts from Microsoft's pages,
  three conceits).
- Grades: `grades.json` (the single judge, all eight, with batch 2's and the first judge's grades beside each) and
  `grades-cowork-first-judge.json` (the first pass on the Cowork ads, before the fixes).
- Measures: `energy.json`, `ref-measures/`, and `tools/` (blink bar, keyfit, the light-ground type bar,
  export_measure).
- Masters, sheets and scripts: `~/Movies/Photonz Sizzle Masters/reel-lab-3/<n>/`. Microsoft's films:
  `~/Movies/Photonz Sizzle Masters/brand-refs/`.
