# Reel lab, batch 2 (2026-11-29): five Microsoft spec ads

## In one minute

Five spec ads for Microsoft products, each made by an agent through the Photonz tools alone on today's build (0.25.0,
main 08:24 build, the loop's probe app), scored with music Photonz generated for that edit, and graded by one judge
against two of Microsoft's own ads for the same product. **They are spec ads, not made by or for Microsoft, and they
stay on this Mac**: the dashboard's Reels page ("Reel lab 2.1" to "2.5", tagged this Mac only), `~/Movies/Photonz
Reels`, and the masters with their contact sheets in `~/Movies/Photonz Sizzle Masters/reel-lab-2/`. Nothing in this
folder is a frame of an ad or of Microsoft's films.

| Ad | Product, length, mood, music | Judge /10 | Its Microsoft references | Widest gaps |
| --- | --- | --- | --- | --- |
| 2.1 One prompt | Microsoft 365 Copilot, 45 s, epic build, epic | **4.5** | 8 and 9 | hook, sound, transitions, footage |
| 2.2 A team's day | Microsoft Teams, 30 s, playful, fun | **3.5** | 8 and 7 | motion, pacing, sound |
| 2.3 Every memory | OneDrive, 60 s, emotional, emotional epic | **4.5** | 9 and 9 | transitions, hook, footage, colour |
| 2.4 Due at 9 | Office (Word, Excel, PowerPoint), 15 s, tense reveal, drum and bass | **3.5** | 8 and 8 | music, sound, hook, pacing |
| 2.5 A calmer inbox | Outlook, 30 s, calm premium, electronic | **3** | 8 and 8 | motion, ending, pacing, transitions |

Batch average **3.8 of 10** (batch 1: 3.4). Microsoft's own films average 8.2 on the same scale, so every ad is about
4 to 5.5 points from its references.

**The three biggest gaps**

1. **Still brand cards fill the back of the film, and the reveals land early.** Dead-still lockups run 10 s in 2.5
   (19.9 to 30 s) and 9.5 s in 2.2; 2.2, 2.3 and 2.5 show the logo twice; reveals at 54%, 61% and 64% (2.2, 2.4,
   2.5) because the music's own hit came early. Microsoft holds a card 1 to 3 s and keeps it moving. Went to
   `a-sizzle-reel-skill-how-an-agent-plans-paces-and` and `music-for-a-product-reel-builds-a-quiet-open-a-r`.
2. **Sound design is close to absent** (2.4 of 5). One effect per ad at most, always on the reveal, each one made
   by generating a 2 to 4 s "riser" or "impact" piece of music; Microsoft's films click, ping or whoosh on every UI
   move. Went to `music-presets-that-build-a-library-of-scored-tra`.
3. **Flat stills joined by blur dissolves instead of a camera** (motion 2.6, transitions 2.6). The blur-through
   leaves mush or double exposures (2.1 at 4.4, 16.3, 20.3 s; 2.3 at 15.6, 25.6 s; 2.5 at 2.6, 5.0, 9.8 s);
   Microsoft pushes into one element and grows the next out of it, or tilts the UI in 3D. Went to
   `transitions-that-feel-expensive-a-modern-set-wit` and `a-camera-for-the-whole-edit-drift-push-in-whip-p`.

**What moved since batch 1 (same rubric).** Type 2.8 to 4.0, footage 2.2 to 3.0, colour 3.2 to 3.8 and hook 2.0
to 2.6 rose: Microsoft's own product art captured clean at 2x is far better footage than batch 1's page crops, and
the builders kept every card to four words or fewer. Transitions 3.0 to 2.6, pacing 3.4 to 3.0, ending 3.8 to 3.4,
motion 2.8 to 2.6 and sound 2.6 to 2.4 fell: the ads are slideshows of stills with long still end cards, and pacing
paid for reveals moved to meet the music. Music held at 3.2, but two ads (2.1, 2.3) now land a real hit on the reveal
inside one song. No video gap from batch 1 has closed (none of those tasks has landed yet).

**Bugs found and filed today (p1, reproduced on a clean document):**
`trying-another-music-take-keeps-the-volume-and-f` (swapping the music take throws away its volume and fades),
`a-clip-added-with-no-track-named-goes-on-v1-not` (lands on the backdrop track below V1 and cuts it),
`making-text-bigger-widens-its-box-instead-of-bre` (a bigger one-line title breaks mid-word into a column).
Fixed here: `Scripts/mcp-call.mjs` cut a piped answer off at 65,536 bytes.

## Music: one song per ad (the hard gate)

Every ad's music is one single-pass `make_music` take (one generation, one prompt, one seed, no timing cue), made in
the ad's document before any title existed, then the picture was cut to it. Builders made 252 takes in all and
ranked them with `tools/music_rank.py`. Measured on the exported ad (take A):

| Ad | Takes made / passing | Tempo (10 s windows) | Key per 5 s window | Main key share | Its hit against the reveal |
| --- | --- | --- | --- | --- | --- |
| 2.1 | 54 / 3 | 117.3, 120.0, 120.1, 120.5 | D D D D Bm Bm D D Ab | 0.89 | music returns at 33.95 s, reveal 34.0 s |
| 2.2 | 36 / 10 | 117.9 throughout | C Am C C F C | 0.83 | returns on the beat at 16.28 s, reveal 16.28 s |
| 2.3 | 108 / 1 | 118.0 throughout | F#m x5, D, A, A, F#m x3, A | 0.92 | 45 s, reveal 44.96 s (made by a level dip and a riser) |
| 2.4 | 24 / 5 | one window (15 s) | Fm Fm Fm | 1.00 | 9 s, reveal 9.14 s |
| 2.5 | 30 / 3 | 100.1, 100.0 | F#m F#m F#m C# F#m F#m | 0.83 | 19.2 s, reveal 19.19 s |

Relative major and minor count as one key. Every take passes one key and one tempo, with two things to know:

- **2.1's first 10 s window reads 117.3** against 120.0 after. That is one stumbled beat in the sparse first two
  seconds: every window from 2.5 s on reads 120.0 +/- 0.2. **Its last 5 s rise a half step** (D to Eb, Ab and Db
  readings from 40 s, under the end card, as the level falls from -19 to -47 dB). It is one generation, but a
  listener may hear the ending go somewhere else. The only take that holds D to the end (take B) has no hit
  (+0.7 dB), so A stays in the ad and **both are on the Listen page** for your ear to decide.
- **2.3's take is the only one of 108 that holds one key**, and its own swell is at 18 s, not near the 45 s
  reveal: the hit at the reveal is a -15 dB dip into a separately generated riser over the same take.

Energy curves (short-term loudness every second for takes A, B and C under the same cut, with cut, reveal and end-card
lines): `ad-1-energy.png` to `ad-5-energy.png`. The judge kept take A for 2.1, 2.2, 2.3 and 2.5 and take B for 2.4
(its tempo reads as 172 half time, drum and bass, where A reads as house). The ad on the Reels page carries take A.

**Listen page:** round "Reel lab 2, music under the picture", five pairs, each ad played twice with takes A and B
under the same picture, sides shuffled, one line over each saying what differs.

**Against the music under Microsoft's references:** genre and tempo fit well for 2.2 (118 against 117.5 and 123),
2.5 (100 against 99) and 2.3; the references shape tension with level (a 10 dB drop before a +7 dB hit on the
reveal in the Excel spot and the 2022 Office film) where our takes vary 2 to 5 dB (2.2, 2.4, 2.5). 2.3's 12 dB
crescendo into a +6.7 dB hit matches DzXBdc8Dfmg's shape but does not breathe first; 2.1's near-silent breath into
the hit at 34 s is the closest to a reference of the five. Each ad's full music verdict is in `grades.json`.

Nothing was re-scored: no music task has landed since these were made (the music quality task's work is stashed).

## Rubric, per line (1 to 5)

| Line | 2.1 | 2.2 | 2.3 | 2.4 | 2.5 | Batch 2 | Batch 1 |
| --- | --- | --- | --- | --- | --- | --- | --- |
| Hook in the first 2 s | 2 | 3 | 2 | 3 | 3 | 2.6 | 2.0 |
| Footage presentation | 3 | 3 | 3 | 3 | 3 | 3.0 | 2.2 |
| Motion quality | 3 | 2 | 3 | 3 | 2 | 2.6 | 2.8 |
| Type | 4 | 4 | 4 | 4 | 4 | 4.0 | 2.8 |
| Transitions | 3 | 3 | 2 | 3 | 2 | 2.6 | 3.0 |
| Music fit and build | 4 | 3 | 4 | 2 | 3 | 3.2 | 3.2 |
| Sound design | 2 | 2 | 3 | 2 | 3 | 2.4 | 2.6 |
| Pacing against the music | 4 | 2 | 4 | 3 | 2 | 3.0 | 3.4 |
| Colour and finish | 4 | 4 | 3 | 4 | 4 | 3.8 | 3.2 |
| Ending | 4 | 3 | 4 | 4 | 2 | 3.4 | 3.8 |
| Overall /10 | 4.5 | 3.5 | 4.5 | 3.5 | 3 | 3.8 | 3.4 |

Each score's sentence of evidence with its second, and what the Microsoft reference does on every line scored 3 or
less, is in `grades.json`, with each ad's three fixes phrased as what the editor's tools would need to do.

## References

Ten films from Microsoft's own channels (`REFS.md`, measures in `ref-measures/`; films, sheets and audio in
`~/Movies/Photonz Sizzle Masters/brand-refs/`, never in git): Copilot B4mJO6F5kok (2024) and c5dsS21bt04 (2026);
Teams 1BLiwgyLH0A (2023) and jnkXIdNmng0 (2024); OneDrive Ba7zone0Xk0 (2025) and DzXBdc8Dfmg (2023); Office
R1JEJbQAME8 (2022) and the Excel TV spot Ndj9Jk-tGKo (2026); Outlook Mei3QcQ66Mw (2023) and dfWTGgi7xAs (2022). No
music-led Word, Excel and PowerPoint suite film newer than 2022 exists on Microsoft's channels.

## How it was made

- Briefs (`ADS.md`) differ in at least two of length, mood and music; five genres from the sizzle set, none
  repeated from batch 1.
- Footage is the products' own UI imagery from their signed-out product pages (Microsoft's staged sample content and
  fictional people), captured at 2x with no browser chrome (`tools/capture.mjs`), plus two of Microsoft's product
  demo videos from those pages (Excel in 2.4, Outlook in 2.5) and each product's icon. Every web app asked for a
  sign-in on 2026-11-29 and there is no sample account, so no ad shows the live app being used.
- An agent cannot put a still on a video, so every still was held as a silent clip (`tools/still2clip.sh`).
- Five builder agents worked in parallel in their own documents on the probe from one brief (`BRIEF.md`; its tool
  paths under /tmp now live in `tools/`), 25 to 65 minutes and 200 to 340 tool calls each, most of them framing keys
  worked out by hand. One reference agent found and measured the ten films; one judge graded all five from the
  exports, sheets, cut times and loudness without reading the builders' notes.
- The first version of `music_rank.py` read tempo in steps of about 4%, so every 120 BPM take read unsteady and
  builders asked for 117.45 BPM to pass it. It now fits a line through each window's beats, and checks the ending
  is in key (added after 2.1's half-step ending). The table above is measured with the fixed tool.

## Where every gap went

| Gap | Ads | Went to |
| --- | --- | --- |
| Few takes hold one key (1 of 108 for 2.3); harmony words ignored; endings drift (2.1 at 40 s); flat builds (2.4 rises 0.8 to 1.4 dB); asked tempo not heard (2.4) | 5 | `generated-music-sounds-commercial-mixed-and-mast` |
| A take's own hit lands early whatever the prompt says, so reveals moved to 54 to 64% | 5 | `music-for-a-product-reel-builds-a-quiet-open-a-r` |
| No risers, impacts or whooshes; generated impacts clash in key | 5 | `music-presets-that-build-a-library-of-scored-tra` |
| Beat grid of a take is the asked tempo, not heard (reported, not reproduced) | 1 | `photonz-hears-the-beats-bars-and-build-of-any-mu` |
| No still on a video; add_track_* return no id; add_shape has no time or track; no close for a document; 'replaced' omits a tail | 5 | `every-reel-feature-photonz-already-has-is-reacha` |
| Framing one region costs about 9 calls; no gradient backdrop; transparent clips reported both kept and drawn white | 5 | `screen-recordings-sit-on-a-designed-backdrop-no` |
| No camera pull-back, no 3D or depth | 4 | `a-camera-for-the-whole-edit-drift-push-in-whip-p` |
| No type-on; one entrance style | 3 | `kinetic-type-that-hits-letters-words-and-lines-a` |
| Blur-through dissolves go to mush | 3 | `transitions-that-feel-expensive-a-modern-set-wit` |
| Still end cards too long, logo twice, early reveals | 4 | `a-sizzle-reel-skill-how-an-agent-plans-paces-and` |
| contact_sheet once showed an older frame (two builders, not reproduced); scene detector misses blur and slide transitions | 2 | `an-agent-can-watch-its-own-video-and-tell-whethe` |
| No motion blur on pushes | 3 | `motion-that-feels-like-apple-springs-speed-ramps` |
| Swapping the take drops its volume and fades | 4 | new p1: `trying-another-music-take-keeps-the-volume-and-f` |
| add_clip with no track lands on the backdrop track | 2 | new p1: `a-clip-added-with-no-track-named-goes-on-v1-not` |
| A bigger title breaks mid-word | 2 | new p1: `making-text-bigger-widens-its-box-instead-of-bre` |
| `Scripts/mcp-call.mjs` cut piped answers at 64 KB | 1 | fixed in this task |

Left in the task's log (below the bar): `set_keys` refuses a key after a layer ends; an icon clip in 2.5 picked up
a 0.4 s fade nobody set (seen once); 'SF Pro Rounded' is refused because only the system's private rounded face is
installed; Segoe is not on the Mac, so every ad is set in SF Pro.

Next: `reel-lab-batch-3-five-more-microsoft-product-ads` (Edge, Loop, Clipchamp, Designer, Windows), after the two
music tasks land.
