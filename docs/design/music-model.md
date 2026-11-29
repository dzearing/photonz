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

* **The ending.** The model rings out a couple of seconds before the length it
  is told, so it is told a little more (1.6 s), and a take whose ending missed
  is made again told the difference, up to twice. An ending only counts when
  the last quarter second has fallen 20 dB under the loud passages, so a note
  cut off at the edit's end is never mistaken for one.
* **The peak.** With a peak asked for, the build is made first and kept fixed in
  the model's latent space while the model fills the rest from the same words
  at full energy (in-painting), joined on the bar line nearest the moment. When
  the music alone jumps under 3.5 dB there, the build is mixed under the drop by
  the shortfall (at most 4 dB) with a short dip before it, as 7 of the sizzle
  board's 16 launch films do.
* **Tempo.** The tempo asked for, else the one heard in the take (onset
  strength autocorrelated over 60 to 180 BPM, one to four beats on, leaning
  towards 120), so every take answers a tempo and beat times. On test clicks
  it reads within half a beat a minute from 90 to 160; at the ends of the range
  it can read half or double, whose grid still falls on the beats.
* **Takes.** Three by default; the best first: a real ending within a beat of
  the edit's end, then the biggest jump.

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
* **Agents**: `make_music`, `list_music_takes`, `place_music`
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

## Not built yet

* Any marker name but Drop from a person's hand: the model takes any name
  (`nameMarker`), and only Mark as Drop sets one.
