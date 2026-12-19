# The music model

Photonz writes the music for an edit on the Mac: a person (or an agent)
describes it, and one instrumental track of the edit's exact length lands under
the edit, its biggest moment where the edit needs it and a real ending on the
edit's last frame. Asked for by the user on 2026-11-28; the task is
`photonz-writes-the-music-an-ai-music-model-built`.

## Which model, and why

Stable Audio 3 (medium, with the small-music model for Macs that cannot hold
the medium one), run by mlx-audio on MLX. Chosen against ACE-Step 1.5 on the
same six moods at 30 and 60 s; the numbers are in
`queue/audits/2026-11-28-music-model-comparison.md`. In short:

| | Stable Audio 3 medium | Stable Audio 3 small | ACE-Step 1.5 turbo |
| --- | --- | --- | --- |
| Fits its own mood (CLAP, of 12) | 11 | 10 | 7 (5 with its planner) |
| Prompt fit, mean CLAP | 0.43 | 0.42 | 0.30 |
| A minute of music | about 3 s | under 1 s | 4 s (10 s with its planner) |
| Peak memory | 7.5 GB in the server (10 GB uncapped) | 5.3 GB | 35 to 38 GB as shipped |
| Download | 5.9 GB | 3.6 GB | about 10 GB plus torch |
| Licence | Stability AI Community | same | MIT |

MusicGen was never a candidate: its weights are CC-BY-NC.

## The licence, plainly

The weights are under the Stability AI Community License: free for research,
personal use and for commercial use by anyone whose annual revenue is under
US$1M; above that the licence ends and an enterprise licence is needed from
Stability. Outputs belong to whoever makes them ("You own any outputs
generated from the Models"), so a person may use what it writes in a video
they publish. Anyone who receives the model as part of an integrated end-user
product is not bound by the commercial section (Section III); the product's
maker is, and must register with Stability for commercial use, ship the
licence and its notice, and say "Powered by Stability AI" where people see it.
Photonz does all three in Settings and ships both texts in
`Contents/Resources/MusicModel/`. The text encoder (T5Gemma) is under the
Gemma Terms of Use: Google claims no rights in outputs.

## How it is set up and run

The same way as the picture model (`AskPictureModelPlan`):
`MusicModelPlan` in PhotonzCore pins the files and revision of each size, the
exact packages (15, no torch, 300 MB unpacked), the private environment built
by the `uv` Photonz ships, the server's environment and its port range
(19700 to 20499, apart from the chat and picture models' and Ollama's). The
server is `Scripts/music-model/server.py`, copied into the bundle by
`Scripts/build-app.sh`.

`POST /compose` takes a `MusicRequest` (prompt, seconds, bpm, peak, takes,
seed) and answers a `MusicMade`: every take written as a WAV, best first, each
with what was measured on it. `POST /cancel` stops the take being made at its
next step. Progress is one line in the file named by
`PHOTONZ_MUSIC_PROGRESS` ("take 2/3").

When a Mac cannot hold both models at once (`holdsBesidePictures`), Photonz
lets one go before starting the other.

## Fitting the edit (`Scripts/music-model/compose.py`)

Nothing in it knows about any kind of music; the request's words describe
the music and these general steps fit it to the edit:

* **Takes that differ** (`apart.py`, 2026-12-10). The first take is the
  request as asked. Each later take swaps three of its sound phrases for
  phrases of a neighbouring genre in the Genre menu's data (`styles.json`:
  the same family and kind, within 20 per cent of the tempo, the same mode
  when the words ask one), and when the tempo is the genre's own, plays up
  to 6 per cent faster or slower. Mastering and ranking still read the
  request's own words. A take whose fingerprint (tonal balance, swing and
  groove) is within `NEAR_COPY` of one kept before it is made again, twice a
  request at most. Soundscapes vary by seed only. Measured with
  `Scripts/music-score/variety.sh` (LAION CLAP): mean likeness inside a
  request 0.950 to 0.859, near copies 86 of 111 pairs to 7 of 60
  (`queue/audits/2026-12-10-music-take-variety.md`).

* **The ending.** A take with a moment ends on its own final hit (the plan's
  `end`, below) only where that hit lands (`shape.lands`: its downbeat leaves
  the edit's end a beat and 1.4 s to a beat and the room's 2 s ring, give or
  take a quarter beat; the plan prefers such a bar). Where none lands the
  music plays on and fades down over two bars, 2 to 5 s, linear in dB, never
  starting inside the bar after the moment (`shape.fade_down`; the plan's end
  says `"ring": "fade"`). A take or preset re-cut on its bars
  (`MusicPresetFit`, `MusicTakeFit`) ends on its recorded hit only where that
  ring fills the room (`MusicPreset.ringLands`) and otherwise fades the same
  way. The user, 2026-12-08: fade down, rather than stop and reverb out, music
  that does not quite end on the beat. It is told 3 s more than it plays (`TAIL`), so the model's
  own ending always falls after the edit's end. A take with none (Ambient,
  Peak None) is told 1.6 s more, since the model rings out a couple of
  seconds before the length it is told; one that still does not ring out is
  given the same final hit with no impact under it, or with no beat to find,
  its last 3 s faded (`compose.finished`). An ending only counts when, after
  its last loud moment, it decays at least 1 s to 40 dB under the loud
  passages and nothing falls 15 dB inside 100 ms from above -30 dB
  (`shape.ending`). Until 2026-11-30 it asked only that the last quarter
  second be quiet: the clear-4 dance take played its full beat to 29.7 s,
  ran out of audio and was padded with silence, and passed; 11 of the 13
  requests that morning ended cut or still sounding.
* **The peak (2026-11-30: one generation, arranged).** A track with a peak
  is ONE generation from one description and one seed over its whole length,
  so its key, tempo, chords and instruments are the same either side of the
  moment. Until 2026-11-30 it was two: a sparse build, then everything after
  the moment in-painted from different words and the next seed, which the user
  heard as "doing music format A until time X came along and then it did B";
  that path (and the `form` option that tried to carry the build's phrase
  across) is gone. Now (`Scripts/music-model/shape.py`):
  * **On the phrase (2026-11-30).** The model starts its music on a downbeat
    and writes its parts in 4 bar phrases from there. The take's phrase
    lines are read from where its parts change (`shape.phrase_origin`: each
    band a bar either side of every beat, the beat phased by the kick, the
    line at the music's start winning a near tie), and the take is told
    enough more (`compose.lead_for`) and started late enough that one of
    them falls exactly on the moment, after the model's intro. Until then
    the bar lines were the kick's strongest beat alone, which on four on the
    floor is beat 3 as often as beat 1: the clear-4 dance take's plan sat
    half a bar early, its top came in half a bar before the 4 bar line and
    its kick stepped up a bar before the 8 (the user: "it transitions on the
    build up too soon, it adds layers at weird spots");
  * an energy plan is laid on its bar lines (`shape.plan`), every change on a
    phrase line counted from the moment both ways (the start of the track is
    the pickup into the first one): open, a build of one phrase (two above
    160 BPM) ending on the hit, the hit, a breakdown and a rebuild a phrase
    each, a lift, and the `end`: a final downbeat on a bar line (a phrase
    line when one falls there, else a two bar line) a beat and 1.4 s to
    4.5 s before the edit's end, whose first beat plays as written, then the
    drums stop and its chord is held (a spectral freeze) and rings out to
    -50 dB at the edit's end, with an impact under it. A late moment becomes
    the lift with a first hit before it; an open of two phrases or more lets
    the groove in on a phrase line; with no room after the moment it is
    open, build, lift;
  * the take is arranged to the plan (`shape.arrange`): per section the kick
    (the percussive part below about 250 Hz, median filtered), the bass (the
    sustained part below about 150 Hz) and, in a breakdown only, the drums'
    top are held back or let in, stepped bar by bar through a build, with the
    kick and bass out for the last two beats before each hit; the rest of the
    music plays as generated in every section. Nothing is filtered and
    nothing rides the level: until 2026-11-30 a low pass on the whole mix
    (1100 to 5000 Hz) and a level ride of -5 to -12.5 dB made the build, and
    the user heard it as "excessively muffled" and "the volume ... jumps and
    jumps". A noise riser swells into every hit and lift with a synthesised,
    full band impact on it (made per request, nothing stored);
  * the master is told the plan: no range lift, no drop ride, no glue
    compressor, the low end compressor on the loudest few per cent only, and
    nothing pushes the held back sections down after the limiter.
  * **Clarity** (`shape.clarity`, folded into the shape checks): every 1 s
    window carries at least half the hits' median share of energy above
    4 kHz (the fade in and the last 3 s aside); 3 s loudness never moves
    more than 4 dB in 2 s except rising into a planned hit; a hit lands 1 to
    6 dB over the end of its build, which rose over its last two bars;
    nothing after the first hit sits 6 dB under it but one breakdown; the
    loudness range (EBU LRA) is at most 8 LU, 4 for ambient. Compose ranks
    takes by it and makes up to three more while none is full band and free
    of lurches. Read the full band bar as a ranking, not a gate: on
    2026-11-30 none of the 26 real sizzle cues in `refs-sizzle` met it (a
    median 26% of their seconds under it, the longest such run a median of
    11 s), because a quiet open with fewer parts carries less top. Today's
    13 requests sit at 0 to 30%, the longest run at most 9 s.
  * **The model's own intro is left out** of a planned take of 20 s or more
    (`compose.intro_skip`): it is told 6 s more and starts on the first bar
    line at least 6 s in that falls on the moment, so the open is the
    music's body with its parts held back. The model's first seconds were
    where 9 of 13 genres played dull and quiet. A 15 s request keeps its
    intro: told 6 s more its hit fell under its build in 2 of 3 seeds.
  * Into a breakdown the parts go half way in the bar before it and the rest
    on its downbeat (until 2026-11-30 the second step came a bar into the
    breakdown, part way through its phrase), so the level eases down rather
    than falling 4 to 5 dB at once.
  * **Phrase numbers** (`shape.changes`, in `shape.report` as `phrase`): every
    change of 3 dB or more in a band, a bar either side of a beat, with its
    bar counted from the moment and whether it sits on a phrase line, in
    the bar before one (a fill, a riser, a stop before a hit) or part way
    through a phrase. The `onPhrase` check: every change of the plan on a
    phrase line and none of the take's own of 6 dB or more part way through
    one. Compose ranks takes by it (4 points) and makes up to three more
    while none is on the phrase, clear and in the asked mode. On the 13
    request set (2026-11-30) energetic, epic, dance, fun, trance, ambient
    and electronic have none; tense, dark, emotional and heroic epic,
    dubstep and drum and bass write some movement of their own part way
    through a phrase (2 to 6 changes each), which no arrangement moves.
  A take answers its `plan` and `shape` (the numbers below), and its `peak`
  is the moment as asked. `make-set.py --no-arrange` makes the same takes
  without the arrangement, for comparison.
* **Shape numbers** (`shape.py <file or folder> [--prompts prompts.json]
  [--made made.json]`, numpy only, the music tools' Python): 3 s loudness
  every 3 s; the quiet to loud range (reported; its floor of 10 dB went
  with the low pass, 2026-11-30); the hit over the 4 bars before it (1.5
  dB), the breakdown under the hit (2 dB), the last lift no
  quieter than the hit; every rise of 6 dB in 2 s on 3 s loudness and of 7 dB
  in half a second on 400 ms loudness, each prepared (the 6 s before it rose
  2 dB) or a stop then hit, and landing within a sixteenth of a bar line (its
  strongest drum hit); onsets per bar (percussive band flux) and active
  octaves per bar (within 6 dB of their loudest) either side of the hit; and the key, tempo and chroma either
  side of the moment, the chroma at least 0.77 (`sameMusic`: the 10th
  percentile of 26 real sizzle cues across their biggest rise). The 8 bar key
  and tempo reads either side are reported, not checked: real cues pass the
  key read in 6 of 13 and the tempo read in 3 of 10 (they read the chord and
  the drums, 2026-11-30), so "the same key" is the one song check's job.
  Ambient (no peak) is judged steady instead. Checks:
  `Scripts/music-model/test_shape.py`.
* **Steady music** (no peak: Ambient, Peak None, make_music `steady`): the
  master leaves out the range lift and rides the 1.5 s loudness back toward
  the take's median (6:1 past 1 LU, at most 6 dB, the fade in and ring out
  left alone), and takes rank 2 for each steady check met (within 3 dB of the
  median, no 1 s rise over 2 dB, the last third no louder than the first).
* **Mode.** Words that ask for a major key get up to three more takes while
  none so far holds together in a major key. The words matter more: 12 seeds
  each, "electronic rock ... distorted synth bass" read major 4 times, "upbeat
  electronic pop ... bright major key chords, bouncy synth bass" 12; "house
  dance pop ... deep bass" once, "uplifting dance pop with a house groove ...
  bright major key synth and piano chords" 12 (2026-11-30).
* **Slowed takes** keep their plan on their own bars: a take played a touch
  slower so its ending lands moves its sections, its bar lines and its tempo
  together (`stretched_plan`).
* **Tempo.** The tempo asked for, else the one heard in the take (onset
  strength autocorrelated over 60 to 180 BPM, one to four beats on, leaning
  towards 120), so every take answers a tempo and beat times. On test clicks
  it reads within half a beat a minute from 90 to 160; at the ends of the range
  it can read half or double, whose grid still falls on the beats.
* **Takes.** Three by default; the best first: a real ending within a beat of
  the edit's end (the sound gone, 45 dB under, within a beat of it), one
  song (coherence below), then 2 for each shape check met.

Measured on 10 generations (six moods at 30 s with a drop at 20 s, four at
60 s with a drop at 40 s, three takes each, 2026-11-28): the ending within a
beat of the edit's end in 9 of 10, a jump of 3 dB or more at the asked moment
in 10 of 10 (4 by the music alone, 6 with the build mixed under).

## In the app

* **Settings > Music** (`MusicSettingsSection`): one row, the size the Mac can
  hold, what Mac it needs and its download size before anything starts,
  Download (only the files not already on the Mac, then the tools built by
  `uv`, with a bar and Stop), Delete once set up, and "Powered by Stability AI"
  with the licence beside it. Takes already made stay when it is deleted.
* **`MusicServer`** runs it like `AskPictureServer`: started on the first
  request, let go after the idle minutes, stopped on quit, and under the
  helper's watch so a crashed Photonz leaves nothing behind. On a Mac that
  cannot hold both models it lets the other one go first. Takes are written to
  `~/Library/Application Support/Photonz/Music`.
* **Sequence > Make Music…** (`MakeMusicSheet`, `EditorState+Music`, switch
  `next-make-music`, on in Next): words (or a mood from the menu), a length that
  opens on the In to Out range or the whole edit, a tempo left on Auto. Make
  shows which take and the time left, with Cancel; then the takes, best first,
  each with a play button, the one under the edit marked In Use and Use on the
  others. A take lands at the In mark (or the start) on the first sound track
  free for its length, named "Music, take N", as one undo step; Use replaces it
  in place, also one step.
* **Agents**: `make_music` (words, or a `genre` by name), `list_music_genres`, `list_music_takes`, `place_music`; the ready made presets through `list_music_presets` and `place_music_preset` (see "Presets" below)
  (`MusicMaking.swift`, `AgentMusicWork`), each take answered with its `bpm`
  and `beats`. The shipped skill's reel recipe scores with `make_music`, falling
  back to a loop only when the model is not set up.
* Walks: `music-model-in-settings-walk`, `make-music-for-an-edit-walk`,
  `make-music-from-the-sheet-walk`. All three need the model's weights on the
  Mac. The Settings walk's setup says `musicToolsMissing`: it gets a folder of
  its own holding clones of the Mac's weights and no tools, so its Download
  builds the tools every run whether or not the Mac has set the model up (it
  failed in a rotating check on 2026-11-29 once the Mac had).

## Endings land on the edit's end

A take is told again by how far its ending missed, twice at most. One that
still rings out early by no more than 2 per cent of its length is played that
much slower (`compose.stretched`, a third of a semitone at most), landing its
ending a quarter beat before the edit's end; its tempo, beats and peak are
answered at the new speed. Measured 2026-11-29 on the kit's 10 generations
(six moods at 30 s, four at 60 s, three takes each, 120 BPM, peak asked):
endings within one beat 10 of 10 (9 of 10 before, the 60 s playful saved by a
1.48 per cent slow-down), a jump of 3 dB or more at the peak 10 of 10.

## The peak, by default

Asked outright (the sheet's Peak row, `make_music`'s `peakSeconds`) it lands
there. Otherwise `PhotonzDocument.musicPeakSeconds` (`MusicPeak.swift`):

* a marker named Drop inside the music: Sequence > Mark as Drop, or the
  marker's right-click, names the marker at the playhead (one Drop at a time;
  a second press unmarks it), and the ruler writes "Drop" beside its flag;
* else the start of the end card: the title starting last among those that run
  to the music's end (within half a second) and hold the screen for less than
  half of it;
* else none. A peak with less than a second either side is none.

The sheet's Peak row opens on that choice by name ("Drop at 0:12", "End card
at 0:26", or Auto when the edit has neither) and offers None and every marker
inside the music. Walk: `music-peaks-at-the-drop-marker-walk`.

## The Library's Music shelf

In a video, Library > Catalog has a Music kind (`VideoCatalogCategory.music`)
whenever Make Music is on: Make Music first (double click opens the sheet),
then every take made for this edit, named for the words it was asked for with
"Take N · 0:30" under it. A take plays from its play button, a double click or
Use in Edit puts it under the edit (the same one undo step as the sheet's Use),
and the take in use wears a check. Takes live with the editor window, not the
document, so a reopened edit's shelf starts with Make Music alone. Walk:
`music-shelf-in-the-library-walk`.

## The mix and master (`Scripts/music-model/master.py`)

Every take passes through it before it reaches the person
(`compose.mastered`, after the takes are made and before they are ranked),
asked for on 2026-11-28 because the model's own output was not commercial
grade: levels from -18.7 to -11.5 LUFS, true peaks over 0 dBTP with clipped
samples, a loudness range up to 19 LU, and a drop that was sometimes not the
loudest moment. Pure numpy, so it ships in the music tools Settings already
installs, deterministic, about 1 s for 30 s of music and 2 to 3 s for 60 s:

1. EQ toward the median tonal balance of 16 production library cues (six
   bands, 60 per cent of the way, within -8 to +6 dB per band), linear phase.
2. Below 120 Hz made mono and held by a slow 3:1 compressor.
3. Glue: 2:1 over the whole mix, about 2 dB on the loudest passages.
4. Range: passages more than 6 LU under the loud level brought up at 2:1 (at
   most 8 dB), never into silence, the first second or the ring-out.
5. Width: side held at least 4 dB under mid, so a mono sum loses little.
6. The drop: the build lowered until the drop rises 3.5 dB over the 4 s before
   it (at most 6 dB), and every 2 s after the drop louder than the drop
   brought down to it, so the asked moment is the loudest.
7. Loudness: -14 LUFS integrated (BS.1770, gated), a 4x oversampled
   look-ahead true peak limiter, iterated until the level lands within 0.1
   LU; true peak at or under -1 dBTP. If the limiter took the drop under
   3.2 dB, the build goes down by the rest and it runs again.

A mastered take's `jump` is its K-weighted rise (the measure the master holds),
and it carries `master`: the EQ per band, the build cut, what was taken off
after the drop, the range lift, LUFS, true peak, rise and how far the loudest
2 s sit over the drop. Checks: `Scripts/music-model/test_master.py`, run with
the music tools' Python (plain asserts, numpy only).

## Mastered to the genre's references: four stages (2026-12-02)

Since 2026-12-02 `master.master` masters every take in four stages, each with
one job, matched to the two library cues of the genre its words ask for (the
user, passing on a producer's advice: match the reference's EQ, compression,
stereo width and loudness, and "do not complicate the chain"). The production
chain below and the master above stay in the code as `chain="produced"` and
`chain=False` for the Listen page's pairs.

1. **EQ** all the way to the genre's balance (`produce.CURVES`), cuts to
   -12 dB (-18 presence, -20 air: generated tops are hiss), lifts to +8
   (+6 sub).
2. **One compressor**, solved from the gap: the gentlest ratio (soft knee,
   5 ms attack, 150 ms release, threshold at the take's loud level) that
   leaves the limiter at most 3 dB to take at the genre's loudness, held so
   it moves the EQ's balance at most 0.9 dB and a planned hit's rise at most
   0.5 LU. A take asked to stay even gets a slow leveller instead (0.3 s /
   1.5 s, threshold at its median), set from its loudness range against the
   references' at its length.
3. **Width per band** (side against mid: 120 to 500 Hz, to 2 kHz, to 8 kHz,
   to 16 kHz) brought to the references', solved against the widths it makes;
   mono under 160 Hz.
4. **True peak limiter** to the genre's integrated loudness (-14.1 dance to
   -7.9 epic, `produce.MATCH`) under -1 dBTP (the references' own true peaks
   read over 0 as decoded from a stream; a file over -1 dBTP clips once
   encoded to AAC). It stops short where going further would take more than
   1 LU off a planned hit's rise (`done["short"]`).

Measured on the 13 request set (`Scripts/music-score/production.py match`, the
references by `refs4`): every band within 2 dB 13/13, width per band within
2 dB 13/13, dynamics (crest at the same ceiling, punch, the 3 s range at the
take's length) 10/13, loudness within 0.5 LU 7/13, all four 7/13; the chain
before it 0/13. Where loudness falls short (energetic 4 LU, epic 3.3, fun,
electronic, dark and emotional epic) the generated hit's peaks stand too far
over its body to be pushed further without flattening the hit. Since
2026-12-04 the stems' peaks are shaped first where that happens (see Stems,
below): 10/13 all four.

## The production chain (`Scripts/music-model/produce.py`)

Asked for on 2026-11-30 ("a processing chain ... so that it sounds
professionally tailored rather than just pure ai output"). Before the master's
loudness stages, every take is finished the way a mix and mastering engineer
would finish it, with settings for the kind of music its words ask for
(`produce.style_of`: the Genre menu's twelve sizzle genres, anything else as music
in general). `master.master(..., words=prompt)` runs it; `chain=False` is the
master as it was.

What measuring 13 raw takes against 26 production cues found
(`Scripts/music-score/production.py`): generated music is not dull, it is
bright with hiss. Above 8 kHz it is as flat as noise (spectral flatness 0.38
to 0.51, over every reference), and the hiss sits half in the drums and half
in the rest by the median split. The old one-curve EQ turned it down with the
music (cutting presence and air by its full 6 dB on dance and energetic) and
still left every genre but fun more than 2 dB off its own references.

Per part (the harmonic and percussive split shape.py arranges by, the bins
above 2 kHz pooled in fours to make it quicker):

* the hiss floor above 5 kHz lowered (up to 9 dB) under the partials, the
  frames where a hit lands keeping most of their top;
* the rest's top lifted (at most 6 dB) in a passage that has lost it, toward
  six tenths of the top it has in its loud passages (the epic family's dark
  opens);
* drums: a transient shaper (up to 4 dB on a hit's first milliseconds) and
  parallel compression (6:1, mixed under the dry drums, level kept);
* bass: soft saturation high passed at 150 Hz, overtones about 16 dB under it,
  so a bass line reads on a laptop;
* the rest: an exciter (2 to 6 kHz driven, only the overtones above 6.5 kHz
  kept) and, for epic, emotional epic, trance and ambient, a short room.

Then, per genre: EQ toward that genre's own reference balance (90 per cent of
the way, solved against the spectrum it makes, so a lopsided take lands where
it is asked; a band the music does not play, 25 dB or more under its share,
is not chased), the low end as before, a three band compressor over each
band's loudest few per cent, gentle saturation, the side above 4 kHz widened,
a second small EQ the rest of the way to the curve, a guard that eases any
3 s loudness step over 3.7 dB (at most 1.5 dB, never a rise into a hit or the
ending), and side lowered until a mono sum loses at most 1.4 LU. The range
lift, drop ride, loudness and limiter follow unchanged.

Measured on 2026-11-30 (13 sizzle takes and the 5 reel lab ads): every band
the take plays within 2 dB of its genre's references on 13 of 13 and 5 of 5
(today's master: 1 of 13 and 0 of 5; the ambient take plays nothing under
60 Hz, which the chain does not invent); the top's flatness, the mono sum, crest and short term
punch inside the references' range on all; never lurching on 11 of 13 against
today's 10, full band on 6 against 5, one song and endings unchanged. It takes
about 3 s for a minute of music (today's master alone: about 1 s). Checks:
`Scripts/music-model/test_produce.py`.

## One song (`Scripts/music-model/coherence.py`)

Every take also carries `coherence`: its main key (the key, a relative major
and minor counted as one, its whole chroma fits best), `keyFit` (the share of
its 5 s windows that fit that key well), `moved` (three windows in a row that
another key fits clearly better: a modulation), whether the ending stays near
it, and any silent opening, dropout or join hole. Compose ranks takes by it
(`rank_bonus`: up to 12 for a key held, full marks from a fit share of 0.75 so
moving chords cost nothing, less 6 for a change of key, less 20 for a silent
opening, a dropout or a hole), so of a request's takes the one that holds
together is offered first. It is a plain FFT chroma from spectral peaks (numpy
only, it ships), with its own bars set on 52 cuts of 26 real production cues.
Checks: `Scripts/music-model/test_coherence.py`.

Until 2026-11-30 both checks asked that 80% of the windows READ as the main
key. A window on the IV or V chord reads as that chord's own key, so that
counted chord movement as wander: 40 of 52 real cue cuts failed it, about as
many as our takes, and ranking by it favoured takes whose chords barely move.

The gate itself is `Scripts/music-score/score.sh coherence <files> [--prompts
prompts.json]` (librosa CQT chroma, measuring only): at least a quarter of the
5 s windows fit the main key at 0.5 or better (the real cues' 10th
percentile; their median is 0.67), no change of key (three windows in a row
that one other key fits better by 0.3; none of the 52 real cuts does), the
last two windows not both far from it, no 10 s window off the tempo by 3%,
no seam into another key, no opening of more than 1 s under -40 LUFS, no
dropout; with `--prompts`, a minor main key fails every genre but tense epic
and dark epic, and ambient must hold within 3 dB with no swell. The take the
user liked on 2026-11-29 passes and the trance take they disliked fails.

## The music quality score (`Scripts/music-score/`)

`score.sh report <file or folder> [--prompts prompts.json]` judges any audio
file line by line against the range of real production music: loudness
(integrated, range, true peak), punch (crest, the drop's rise, the loudest
moment over the drop), tonal balance (distance in dB from the reference
curve), width (side against mid, mono loss, side under 150 Hz), harmony (key
strength and steadiness, chord changes on the bar line, how much repeats 4
or 8 bars on), structure (sections from self-similarity, their level wander),
tempo steadiness and artefacts (clipping, noise floor, transient sharpness,
warble on held notes). It runs in its own environment built by uv (librosa
ISC, pyloudnorm MIT, scipy and numpy BSD, soundfile BSD), never in the app.
`aesthetics.sh` adds Meta's Audiobox Aesthetics (CC-BY 4.0) as a learned
second opinion. `make-set.py` makes the fixed 13 requests in `prompts.json`
the way the app does; `separation.py` says how well the score tells the
references from a set.

`reference.json` holds numbers only: 16 cues from production music libraries
(Audio Network, Made My Day Music, Audiomachine) in the six moods, each
measured whole and as 30 s and 60 s cuts; a line's range is the 10th to 90th
percentile, one-sided where more (or less) is only better; true peak and
clipping are held to the delivery standard (-1 dBTP, none) since the
references are YouTube encodes. The music itself stays in
`~/Library/Caches/photonz-music-quality/refs`, never in the repo.

What calibration showed (2026-11-29): the loudness, peak, punch and range
lines separate the model's output from the references; the harmony lines do
not yet (the model passes them as often as the references, and two
implementations of key steadiness disagree on 30 to 60 s tracks), so they
are not yet a measure of the "random progression" a listener hears. The
user's blind votes on the dashboard's Listen page (`queue/bin/listen.mjs`)
are the judge there.

## Stems (2026-12-03)

Every take comes in parts: drums, bass, chords and pads, and lead and voices,
each a WAV beside the take (`music-<stamp>-<n>-drums.wav` and so on) that
adds back to it to the sample. Asked for by the user on 2026-12-02 ("generate
the stems of the song to add/remove elements ... rather than a single audio
stream"); task `music-comes-as-stems-drums-bass-chords-lead-and`, study in
`queue/audits/2026-12-03-music-comes-as-stems.json`.

* **How the parts are made.** The ONE take is separated, never generated part
  by part: separation is the only way to get parts of the same music that add
  back to it (per-part generation kept the tempo and key but made different
  music, correlation 0.22 to 0.79). The separation is Demucs (htdemucs, MIT)
  as ported to MLX by demucs-mlx (MIT), so no Torch: against Demucs on Torch
  it leaks the same amount of other parts into each stem within 0.8 dB on
  four genres, splits a 30 s take in about 0.4 s once warm, and the server's
  peak stayed at 6.4 GB with it (the music model's own). `split.py` loads it
  only while splitting and lets it go. A part more than 30 dB under the take
  gets no file of its own and goes into the chords and pads, and so does what
  the separation left out, so the files add up exactly.
* **How it is installed.** Its weights (168 MB, `MusicModelPlan.stems`,
  pinned revision) and four small MIT packages (`stemsPackages`) are added to
  the music tools with a stamp of their own (`stems-installed.txt`), so a
  build from before stems still finds its tools whole in the folder every
  build shares. A new download brings them with the model; a Mac set up
  before stems fetches them in the background the first time music is made
  (`MusicServer.fetchStemsIfMissing`), and the takes after that come in parts.
* **In the document.** A music clip stays ONE clip, like Final Cut's audio
  components: `Layer.soundStems` lists its parts, each with its own level line
  (measured from the clip's start, as the clip's is), mute and solo. The one
  mix plan (`audioMix()`) plays the heard stems IN PLACE of the take, one
  segment each on a voice of its own, at the clip's level times the stem's,
  with the clip's EQ, compressor and noise cleaning on each stem's own copy;
  so the player and the export hear it the same way, and a clip whose stems
  are untouched sounds exactly as the take. A move, trim or cut takes every
  stem with it. The export's headroom reads a stem as its share of the take's
  peak (`AudioHeadroom.stemPeak`): counted one by one, stems whose peaks meet
  with opposite signs read up to twice as loud as the take and held the whole
  mix down for nothing (`StemsMixdownTests`).
* **For an agent.** `read_document` lists a clip's stems; `set_sound` with a
  `stem` sets that part's volume and level line (the drums out for a stretch
  with points at -90 dB), or mutes or solos it.
* **On the timeline.** A stemmed clip opens into a lane per stem under its
  track's arrow (name, mute, solo, waveform, level line).
* **Bars thrown away, played again or put in another order** never click and
  never split the stems apart (`MusicJoinSeam`, `TransitionSound.swift`).
  Every stem plays the clip's own pieces, so a cut, a removed piece or Clip >
  Repeat Piece (also on the clip's right-click More, and `repeat_piece` for an
  agent) moves them all to the sample. Wherever a clip that is only sound
  skips or repeats a stretch, the two sides cross in 12 ms that END at the
  join: the piece going out fades over its last moments while the next fades
  up over the music that led into it in the file, so its downbeat lands whole
  on the bar line. The same crossing the Python study measured at 0 dB or
  under against the take (`stems.py splice`); read back from a real mix, a
  butted join reads +7.7 dB in its top and the crossed one -0.6
  (`MusicJoinSeamExportTests`). A recording's own sound is left as it was: its
  cuts are the picture's. Repeat Piece moves whatever follows on the clip's
  own track along, the way a held frame of this track does.
* **The reel plan is played with the drums as their own part (2026-12-04).**
  The server holds the separation for the whole request (`split.Splitter`),
  splits each take before it is arranged, and `shape.arrange(stems=...)`
  holds the drum stem's kick and top back and lets them in, where until then
  the drums were the harmonic and percussive median split, which held the
  music's own struck notes back with them and left the cymbals' wash in the
  music. The rest of the music plays as written, its bass held by its low
  band as before: muting the whole bass stem took its overtones out of the
  open too, and on five takes that left a dance open 1.1 LU over the loudness
  range limit and three takes failing checks one stream passed. Measured on
  energetic, dance, dark epic, dubstep and emotional epic, the same takes
  arranged both ways and mastered (`stems_arrange.py`, re-splitting the
  result): the drums in the open sit 3 to 8 dB further back than the split
  left them (energetic -19.9 dB under the hit against -15.1, dance -17.7
  against -12.3, dubstep -22.1 against -13.8), the shape checks within one of
  the split's (8 failed checks against 7, the new one a build 0.1 dB short of
  its rise), the same time per request, and 0.26 GB more at the server's peak
  (the split held between takes). Five blind pairs on the Listen page ("Reel
  music: drums brought in as their own part") are the judge. A take that
  cannot be split is arranged from one stream as before (`playedOn` in the
  plan says which). The stems the timeline gets are still split from the
  finished take, so they add back to what is heard.
* **One take, any length (2026-12-04).** A take placed under an edit of
  another length than it was made for, or with its moment asked somewhere
  else, is re-cut by its own bars (`MusicTakeFit.swift`): the server's answer
  carries the plan it arranged the take to and the bar lines under it, which
  is everything the presets' bar fit needs, so the take is fitted the same
  way (bars of the open or the groove played again or left out, a 45 s cut
  of a 30 s take hitting twice). The fit is then moved so the hit's downbeat
  lands on the asked second exactly rather than on the nearest bar line, the
  first piece reaching further into the take or, where the take has nothing
  before its first bar, starting on a pickup cut from that bar's own end. It
  lands on the clip as pieces of the one clip, so every stem goes with them
  and every join is crossed on its bar line (`MusicJoinSeam`). With stems,
  the drum stem's level sits at the floor through the plan's open and comes
  up in 20 ms ending on the bar where it ends, so the hit has every stem.
  place_music takes `seconds` and `peakSeconds`; the Music shelf's Use fits
  the take to the edit as it stands (its In to Out, its Drop marker or end
  card). Measured on the walk `one-take-cut-to-every-length-walk` with
  `Scripts/music-model/recut_measure.py`.
* **Peaks shaped on the stems before the master (2026-12-04).** When the
  four stage master stops more than 0.4 LU under its genre's loudness (it
  will not take more than 1 LU off a planned hit), `master.master(parts=)`
  asks for the take's stems (the request's `split.Splitter`, so a take
  already at its loudness is never split) and masters it again with each
  stem's peaks rounded off over its own 0.4 s level (`shape_peaks`: a tanh
  knee 3 dB under the cap, 4x oversampled, 10 s at a time). Four rungs
  (`SHAPE_RUNGS`): drums at 4 dB; drums at 2 dB with a 30 ms limiter
  release; drums 3, bass and chords 4; drums 2, bass and chords 3 with the
  30 ms release. Drum heavy hits need only the drums; dense ones (epic,
  electronic, dark epic) carry their loudest peaks in the bass and chords
  too. The shallowest rung that lands within 0.4 LU is kept, else the
  nearest, and a rung counts only when it keeps the punch (the loudest
  10 ms of each second over the second, within 1.5 dB of the genre's
  references or no lower than the take had) and every planned rise within
  1 LU of the take's own unshaped one (the limiter is held to the unshaped
  rises, `rises_from`). Rungs run two at a time (about 0.9 GB each while
  they run on a 60 s take). Measured on the 13 genre set (sets/prod-raw,
  `Scripts/music-score/production.py match`): loudness within 0.5 LU
  10/13 (7 before), dynamics 13/13 (10), all four 10/13 (7); still short
  energetic 1.0 LU (4.0 before), epic 1.1 (3.3), fun 1.6 (1.6: every rung
  that reaches its level costs its punch). Shaping after the compressor
  instead (only the limiter run again) was tried and cost more punch:
  energetic stayed 4.0 short. A 30 s take masters in 1.4 s (2.4 s before:
  the oversampled peak reading now pads to a fast FFT length), and with
  stems shaped in about 3 s more.

## The Genre menu in depth (2026-12-03)

The user: "piano abstract, quiet low tones, soft wind and relaxing beach
sounds". The menu was thirteen loud sizzle genres; anything else typed was read
as "general" and mastered to the sizzle median (-12.1 LUFS, and a soft wind bed
got +8 dB of presence and air from the EQ). Now:

* **Catalog** (`MusicGenre.catalog`, `MusicFamily.all`, PhotonzCore): 48
  entries in nine families filed the way production libraries file theirs:
  Piano, Ambient, Soundscapes, Lo-fi and chill, Acoustic and folk, Cinematic
  underscore, Corporate and tech, Epic, Electronic and dance. Each has words
  (general production or field recording language, never a stored sound), a
  tempo or none, an energy, what it goes under, and a kind: `music`, `bed`
  (held music with no beat to keep: abstract piano, drones, pads) or
  `soundscape` (no music at all: wind, waves, rain, forest, stream, night,
  city, cafe, room tone). The sizzle set is kept word for word, less Fun,
  retired on 2026-12-19 (the user: "it's the worst music"): what still asks
  for it by name gets Dance and is told so (`RetiredMusic`).
* **Picker** (`MusicGenrePicker`): the Genre control opens a browser, families
  left and the family's entries right (each with what it goes under and its
  tempo, "No beat" or "Loops"), and a search field over both
  (`MusicGenre.search`: name, family, words, what it goes under).
* **The music tools know each entry** (`Scripts/music-model/styles.json`,
  written by `Scripts/music-score/depth.py catalog` from the app's own catalog
  and checked word for word by `MusicCatalogTests`). `produce.style_of` takes a
  catalog entry's exact words first, then rules for words of a person's own
  (a soundscape only when the words name no music), then "calm" (the median of
  the quiet entries) for quiet words, else "general".
* **Mastering numbers per entry** (`depth.py refs`): two reference cues per new
  entry, found by a search at measure time and kept in
  `~/Library/Caches/photonz-music-quality/refs-depth` (never in git; tutorials
  with talking thrown out by hand), measured for tonal balance, loudness,
  crest, range and width. Field recordings are uploaded at any level (city
  traffic at -7.5 LUFS, crickets at -43), so a soundscape is held between the
  family median and 4 LU under it. A soundscape's EQ may cut to -30 dB (field
  recordings are high passed), never lift more than music's.
* **Soundscapes loop** (`compose.compose_loop`): no beats, bars, ending or drop
  plan; told the length plus a join, its first second and last seconds left
  out, the end crossfaded (equal power) under the start so it plays end to
  start with no seam (`seam_db`, `test_loop.py`). Stems are not split for them.
* **Beds** need only hold together as one piece (no key clarity or beat check)
  and a bed of struck notes (piano, guitar, harp) is not ranked down for being
  struck the way Ambient's pads are.
* **Agents**: `list_music_genres` lists the families and entries;
  `make_music` takes `genre` by id or name (its words, tempo, and no peak for
  one that never builds).

Measured 2026-12-03 (`depth.py compare` on one take per entry, 30 s): every
non-building entry lands on its references' loudness within 0.3 LU; tonal
balance is inside 2 dB a band for 17 of 48, with the model's forest and wind
still far from real recordings (sub and air). Heard: the Listen round "Music in
depth, 2026-12-03" (each take beside a real cue of its kind, and the four asks
before and after).

## How a cue arrives at its hit (`Scripts/music-model/arrival.py`, 2026-12-06)

The user on the Photonz reel take 1: "there were places where i felt like the
volume cranked up too abruptly". Measured (ffmpeg ebur128): momentary -26 LUFS
at 14.1 s, -14 at 14.9 s. The generated cue alone jumps 3.3 LU there; the jump
was the edit's level line (down 7 dB for a second, back up 9.5 dB in 30 ms),
made because `watch_video` asked for a hit and a level step reads as one.

`arrival.py <wav|folder> [--hit s]` reads any track the same way: `jump` (the
momentary high in the second after the hit over the low in the second
before), `rise1` and `rise3` (1 s and 3 s after against before), `gap` (the
hit's 2 s over the open's first 4 s), `built` (the share of that gap climbed
before the hit) and `largest` (the biggest 1 s momentary rise anywhere).
With no `--hit` it finds the drop. On the 26 sizzle library cues at their
drops: jump 4.0 to 40 LU (median 10), rise1 median 6.8, gap median 7.3, built
median 0.03 (real drops arrive mostly in one step). On today's generated
takes: jump 1.2 to 5.6, rise1 under 3.3, built 0.02 to 1. So the generator is
inside the references and gentler than them; its hits stand only 0 to 3 LU
over the build's loudest moment (the references 0.3 to 27, median 6.5),
which is why an agent reaches for the fader. A sound measure cannot tell a
fader slam from a real drop (several references rise evenly in every band),
so the fader is caught where it is made: `watch_video` names a level line
that turns a layer's every sounding part up 6 dB within 150 ms
(`MusicLevelJump.swift`). `arrival_study.py` makes a request set once and
arranges and masters it under different riser levels on the same
generations: a riser 6 dB quieter moved the hit's stand by 0.3 LU.

## Not built yet

* Any marker name but Drop from a person's hand: the model takes any name
  (`nameMarker`), and only Mark as Drop sets one.


## Presets: ready made music, fitted to any edit

Photonz ships a few finished tracks per sizzle genre (`Resources/MusicPresets`,
AAC plus `presets.json`), so a person or an agent gets good music with no
model download and no wait.

* **Made by the climb** (`Scripts/music-presets/climb.py`): per genre, takes
  from this model with the genre's own words, rounds of generate, measure,
  keep the best and change what lost (length, seeds), every take's numbers in
  `queue/audits/music-presets/rounds.jsonl`. A take ships only when it passes
  the bar: -14 LUFS within 1 LU, true peak at or under -1 dBTP, a real ending,
  one song (key held in 80 per cent of windows, the asked mode, a clear key,
  no stumble, tempo within 3 per cent in every 10 s window), full band with no
  lurch, parts arriving on the phrase, and a jump of 3 dB or more into the
  cue (Ambient: even, no swell, held tones). `climb.py export` writes the
  passing ones.
* **Fitted, never regenerated** (`MusicPreset.fit`, PhotonzCore): the
  preset's own bars in another order. It keeps the opening, keeps the build
  into the moment, shortens or repeats the bars between on section and
  phrase lines, puts the moment on the bar nearest where the edit asks (Drop
  marker, end card, else in proportion), and lands its final hit so the ring
  ends on the edit's last frame (a beat of the pickup may be left out to do
  it; a fade, at most a beat, only over the ring). Every join is on a bar
  line, crossed in 12 ms (1.5 s for Ambient's held tones).
* **One clip** (`MusicPresetRender`, PhotonzMedia): the fit is written to one
  WAV in the takes folder and placed as one clip on one sound track, in place
  of the music there, one undo step.
* **Measured as heard**: `PHOTONZ_PRESET_FITS=<dir>` runs
  `MusicPresetFitStudyTests` (every preset at 15, 30, 45 and 60 s) and
  `Scripts/music-presets/measure-fits.py <dir>` reads each fit's loudness,
  true peak, jump into the moment, ending and joins.
* **Licence**: the Stability AI Community License gives the person
  generating ownership of the outputs, which are not Derivative Works, so the
  presets ship in the app and may be used in commercial videos; the model's
  NOTICE travels beside them.
