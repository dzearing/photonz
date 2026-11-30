# Reel lab batch 3: the eight briefs

Five re-cuts of batch 2 (same product and conceit, new music that answers the user's note, new type to the kinetic
bar, the product filling the frame on some beats) and three new Copilot Cowork ads. No two ads share a genre.
Batch 2's judge notes for each re-cut are in `queue/audits/2026-11-29-reel-lab-2/grades.json` (read your ad's
entry: its weakest lines and its three fixes are the brief too). Batch 2's working folder for each ad,
`/tmp/reellab2/<batch 2 n>/`, still has its `clips/` (stills held as clips and Microsoft's demo videos), `cap/`
(the raw 2x captures with `manifest.json`), plans and scripts: start from them, recapture only what you need.

The user on batch 2's music, 2026-11-29: "batch 2 is improved from 1, but the music just doesn't hit right.
onedrive is depressing, m365 is energetic but kind of in a spazzy way, outlook feels boring and corporate, teams
whistle is cute but it isn't a consistent jingle, feels weird and all over the place. the copilot one is quite
awesome." The user's grades of batch 2's music on the Listen page (1 to 5, 2026-11-30): Copilot 5 and 4, Teams 3
and 4 (A tagged cheesy), OneDrive 1 and 1, Office 2 and 3 (harsh, squashed), Outlook 1 and 1. Their genre grades
(round 3): epic 5, heroic epic 4, energetic 4 (one take; the other 1), tense or dark 4, dance 3, fun 3, trance 3,
dubstep 3, emotional epic 1 to 2, ambient 1 to 3, drum and bass 1 to 3, electronic 1.

| Ad | Product | Batch 2 | Length | Mood | Genre (app's Genre menu) | Conceit | The bar for its music |
| --- | --- | --- | --- | --- | --- | --- | --- |
| 3.1 | Microsoft 365 Copilot | 2.1, 4.5 | 45 s | epic build | epic (KEPT: batch 2's take 9) | one prompt turns a blank page into finished work across Word, Excel, PowerPoint and Outlook | unchanged: the user called it "quite awesome". TYPE is the job: "the typography is small, bland, can't be read, doesn't convey a message" |
| 3.2 | Microsoft Teams | 2.2, 3.5 | 30 s | playful, bright | fun | a team's day in quick, bright moments: chat, a call, a shared file, a reaction | ONE memorable motif stated, repeated and resolved: a real jingle, not a melody that wanders |
| 3.3 | OneDrive | 2.3, 4.5 | 45 s | joyful, warm, uplifting | dance | your memories and files, safe and with you on every device | uplifting, major key, warm, fun; no minor take at all ("depressing"; and "not fun at all") |
| 3.4 | Office: Word, Excel, PowerPoint | 2.4, 3.5 | 20 s | confident deadline | energetic | the deadline is close; three apps get it done | energy that drives forward on a steady groove with clear phrases; not busy, jittery or restless ("spazzy") |
| 3.5 | Outlook | 2.5, 3.0 | 30 s | calm, warm, premium | trance (if no take passes, electronic, and log it) | a calmer inbox: mail and calendar in one quiet place | calm can still have a hook, warmth and a lift; not generic hold music ("boring and corporate") |
| 3.6 | Copilot Cowork (A) | new | 30 s | against the clock | tense epic | from REFS-cowork.md, conceit A | builds momentum and resolves on a massive hit on the reveal; tense is fine, never sad |
| 3.7 | Copilot Cowork (B) | new | 45 s | triumphant | heroic epic | from REFS-cowork.md, conceit B | bold, triumphant, major key, a clear build to the reveal |
| 3.8 | Copilot Cowork (C) | new | 25 s | calm, done while you are away | drum and bass (liquid; if no take passes, dubstep, and log it) | from REFS-cowork.md, conceit C | smooth steady groove, warm, hopeful, major key, a lift into the end card |

The genres' words in the app's Genre menu (`Sources/PhotonzCore/MusicGenre.swift`), to start each prompt from:

- **epic**: epic cinematic hybrid trailer, pulsing synth ostinato, huge low brass and strings, massive drums,
  risers and impacts, builds layer by layer to a powerful climax, proud and uplifting, major key, instrumental
- **fun**: fun modern upbeat electronic pop, one catchy synth hook repeated throughout, punchy beat, bouncy synth
  bass, claps, confident and stylish, major key, polished production, instrumental
- **dance**: uplifting modern dance pop with a house groove, happy and euphoric, bright major key synth and piano
  chords, four on the floor kick, sidechained, bouncy bass, claps, catchy bright lead, polished production,
  instrumental
- **energetic**: energetic upbeat electronic pop for a product launch, happy and uplifting, bright major key
  chords, driving four on the floor kick, punchy big drums, bouncy synth bass, bright catchy synth lead, risers
  into a big hit, confident and fast, instrumental
- **trance**: driving modern cinematic trance, pulsing rolling bassline, tight drums, wide evolving synths,
  restrained and polished, builds with filter sweeps and risers, confident, instrumental
- **electronic**: modern electronic, one catchy synth hook, warm punchy synth bass, crisp drums, sidechained pads,
  sleek and exciting, major key, instrumental
- **tense epic**: epic cinematic anticipation, driving low string ostinato, ticking pulse, rising strings and synths,
  building momentum, confident and exciting, resolving into a massive hit, instrumental
- **heroic epic**: heroic epic orchestral trailer, bold french horns, driving strings, big taiko and hybrid drums,
  triumphant and powerful, major key, instrumental
- **drum and bass**: subtle liquid drum and bass, smooth steady rolling groove, warm sub bass, atmospheric pads,
  builds with risers into a fuller section, hopeful, major key, instrumental
- **dubstep**: modern melodic dubstep, heavy sub bass, growling wobble bass drop, half time drums, risers, big and
  uplifting, major key, instrumental

For a steadier groove (3.4) and a calmer pulse (3.5, 3.8), say the tempo with `bpm` (energetic about 124, trance
about 128 or a half-time feel, liquid drum and bass 172 heard as 86) and add words for what the user missed
("steady", "clear 4 and 8 bar phrases", "warm", "one hook that returns").

## Per ad: where to start

- **3.1 Copilot, re-typed.** Rebuild batch 2's edit from `/tmp/reellab2/1/` (clips in `clips/`, its build scripts
  in `scripts/`, the edit's `read_document` dumps `d2.json` and `d10.json`, its plans `plan1.json` and
  `plan2.json`, `measures.json`). Same footage, same cuts on the same bars, same music: take 9,
  `/Users/dzearing/Library/Application Support/Photonz/Music/music-20261129-104027-3.wav` (add it with `add_clip`
  on a sound track at 0; if that file is gone, take A's audio is in `/tmp/reellab2/1/takeA.wav`), and the impact
  layer at 33.88 s (`/tmp/reellab2/1/music/impactD1.wav`). Then replace every line of type to the kinetic bar: the
  benefit lines were about 4.6% of the frame height, bottom centre under a screenshot, the same on every beat. You
  may move a shot's framing so the line has room, and make the product fill the frame on beats where it did not,
  but keep the cuts and the music. Batch 2's four music genres do not apply (no new music), so the three exports
  are: A the re-typed cut with take 9, B the same with batch 2's take B (take 39, find its wav in the `batch*.json`
  files), C batch 2's original export for comparison (`/tmp/reellab2/1/ad-takeA.mp4`, copy only).
- **3.2 Teams.** Batch 2's folder `/tmp/reellab2/2/` (clips: chat, meet, community, streamline, icon). References:
  `brand-refs/teams/` 1BLiwgyLH0A and jnkXIdNmng0 (REFS.md section 2).
- **3.3 OneDrive.** Batch 2's folder `/tmp/reellab2/3/` (15 clips). A type-only re-cut of it was made on
  2026-11-30 (private reel "OneDrive ad re-cut for type", `queue/reels/private/2026-11-30-onedrive-ad-re-cut-for-type.mp4`;
  its contact sheet `queue/reels/private/2026-11-30-onedrive-recut-contact-sheet.png`; scripts in
  `/tmp/reellab2/3/scripts/` dated 2026-11-30): its type is the starting point, but in 6 of 8 beats the product
  was a small card on a plain light blue backdrop and 4 of 8 used the same layout; fix that. The music changes
  completely. References: `brand-refs/onedrive/` Ba7zone0Xk0 and DzXBdc8Dfmg.
- **3.4 Office.** Batch 2's folder `/tmp/reellab2/4/` (Excel demo video, Word and PowerPoint clips, icons).
  References: `brand-refs/office/` R1JEJbQAME8 and Ndj9Jk-tGKo.
- **3.5 Outlook.** Batch 2's folder `/tmp/reellab2/5/` (agent, both, cal, coach, mobile, msg, summ, white icon).
  Batch 2 held a dead-still lockup for 10 s at the end; reveal at 64%. References: `brand-refs/outlook/` Mei3QcQ66Mw
  and dfWTGgi7xAs.
- **3.6 to 3.8 Copilot Cowork.** Each reads `REFS-cowork.md` beside this file (the facts from Microsoft's own pages,
  the footage list with paths under `/tmp/reellab3/cowork/`, the two reference films and three conceits). Your ad
  is its conceit A, B or C. Each Cowork ad: its own story, start to finish (the ask, the plan, the work happening,
  the finished result); at least six cuts, joined by transitions that pass the blink bar; the type and music
  hitting the cuts; no more than one shot of footage shared with another Cowork ad and never the same reveal
  shot. Say only what Microsoft's pages say Cowork does.
