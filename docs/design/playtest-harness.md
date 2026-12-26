# Scripted playtest harness

A way for an unmanned run to drive the real editor: open a file in the probe
build, press keys, click and drag on the canvas, render the window offscreen
at the moments you care about, and read back what the editor thinks happened.
It exists so an audit starts from a working walk instead of rebuilding one by
hand. Three audits in a row did that before this landed.

The harness lives in `Sources/Photonz/Playtest/PlaytestHarness.swift`. The
script format lives in `PhotonzCore` (`PlaytestScript.swift`, tested) so a
malformed script fails with a readable error before anything runs.

## Who can run it

- **Only the probe bundle** (`dist/Photonz Probe.app`, `com.dzearing.photonz.probe`)
  ever acts on a script. The dev app a person works in never does, and the
  shipping build does not contain the code: `Scripts/build-app.sh` defines
  `PHOTONZ_PLAYTEST` for the dev and probe variants only. Dev carries the code
  so dev and probe share one compiled product and flipping between them never
  triggers a rebuild.
- **`swift build` therefore cannot see a mistake in the harness at all**, and
  neither can `Scripts/test.sh`: `PlaytestHarness.swift` is behind that flag, so
  a plain build compiles none of it and reports a clean build over code that
  does not compile. Adding a `PlaytestAction` is the way this bites, because the
  harness switches over the action list TWICE and the second one is exhaustive.
  After touching anything under `Sources/Photonz/Playtest/`, build the probe
  (`Scripts/probe-app.sh`, which is safe to run as often as you like) before
  believing it builds.
- **The probe asks for a permission at most once in its life.** On macOS 26 a
  Screen Recording request from an app without the grant (`CGRequestScreenCaptureAccess`
  OR any ScreenCaptureKit call) puts up "would like to record this computer's
  screen and audio" every time, Deny records nothing, and each dialog waits in a
  queue behind the one on screen after the app has quit. Asking once per launch
  therefore left the person a stack of them on 2026-11-26 (they denied twelve in
  a row, each next one up 30 ms later). Every request now goes through
  `PermissionGate` over `PermissionAskPolicy` (core, tested): never when granted,
  once per launch in a person's app, once EVER in the probe, remembered in
  `dist/probe-permission-asks.json`; every capture checks the grant before it
  touches ScreenCaptureKit (`ScreenCapturer.requireGrant`), and the probe never
  opens a Settings pane. Without the grant, snapshots fall back to offscreen
  renders (an excused miss), film steps fail naming the grant, and menu pictures
  say they were not taken. `queue/bin/permission-drill.sh` launches the probe ten
  times read as ungranted and must count one ask; it runs at the end of
  `queue/bin/focus-drill.sh`. To read a system dialog nobody can see, the probe
  photographs another process's windows with `--window-peek <owner>`
  (`WindowPeekDiag`).
- The probe is launched with `--playtest <script.json>` (via `open --args`).
  Nothing is read from a fixed location, so a stale request can never fire.
- The probe never becomes the active app, and macOS would not let it if we
  tried. The window it opens is kept at zero alpha for the whole run, so a
  person at the machine sees nothing and keeps their keyboard focus. That one
  fact decides which keyboard shortcuts a walk can press: see "Which shortcuts
  a walk can press" below.

## Run one

```bash
Scripts/playtest.sh Scripts/playtest/redline-walk.json           # build, run, wait, quit
Scripts/playtest-all.sh --no-build caption                       # the walks whose names match
Scripts/playtest.sh path/to/walk.json --no-build                 # reuse the built probe
Scripts/playtest.sh path/to/walk.json --keep                     # leave the probe running
PHOTONZ_PLAYTEST_TIMEOUT=300 Scripts/playtest.sh path/to/walk.json
```

The wrapper builds and launches the probe with the script, waits for
`done.json` in the output folder, prints it plus the last log lines, lists the
renders, and quits the probe. Exit status is 0 only when `done.json` says
`ok`. `Scripts/probe-app.sh --playtest <script>` does the launch alone.

### A live session: act, look, act again

A walk is written blind from start to end. `"live": "<folder>"` at the top level
keeps the probe up after the walk's own steps and takes more, a batch at a time:
write `1.json` (`{"steps": [...]}`, renamed into place whole), wait for
`1.done.json` (`status`, `error`, and what each step said), then `2.json`. A step
that fails ends its batch, not the session. A file called `end` ends it, and so
does 240 seconds of silence, after which the probe quits by itself
(`PlaytestLive`). It is how the loop's second pair of eyes uses the app
(`queue/bin/second-look-hand.mjs`); `Scripts/playtest.sh` waits for a walk to
finish, so start a live one with `Scripts/probe-app.sh --playtest`.

### Four ways a walk can end, and they are not the same news

| What happened | What it prints | Exit |
| --- | --- | --- |
| The walk ran | `done.json`, and the failing step when it failed | 0 / 1 |
| The APP DIED | `CRASHED` and the frames macOS wrote down, ending at the thing being done | 4 |
| It ran out of road | `ran out of time after 180s, with the app still running` | 1 |
| The screen was locked and it needs a name | `COULD NOT RUN` | 3 |

The second row is new on 2026-09-18 and is the reason the rest are spelled out.
A crashed walk leaves no `done.json`, which for a long time printed the same
`no done.json` a merely slow walk prints: on the night of 2026-09-17 the app
aborted on every layer rename, left twenty-one crash reports on disk, and four
sweeps in a row called it seven walks that took 187 seconds each. Nobody was
lied to on purpose, but nobody could have told either.

So a run now watches the app itself. The moment the process goes away without a
`done.json`, the walk ends (about six seconds, not the full 180) and
`Scripts/crash-report.mjs` reads the `.ips` macOS drops into
`~/Library/Logs/DiagnosticReports`, printing what killed it and the app's own
frames, top first:

```
==> Verdict: CRASHED  EXC_CRASH (SIGABRT) in EditorState.document.getter < EditorState.readWordsForRows.getter < closure #1 in EditorState.renameLayer(id:to:)
```

Two things it is careful about. A report is matched on the crash time INSIDE it
and never on the file's mtime, because macOS rewrites these files when it
symbolicates them and last night's crash can carry this minute's date. And
macOS writes one report per crash signature and then skips repeats for a while,
so when a crash left no report of its own the last recent one is offered with
that said in the same line: `no report of its own; the crash 77s earlier was
...`. Read one by hand with
`node Scripts/crash-report.mjs --file "<report>.ips"`; the drill is
`node Scripts/crash-report-drill.mjs`.

One crash is macOS's and not the app's, and it gets one rerun instead of a
verdict. About once in several thousand launches the probe dies in its first
seconds with `EXC_GUARD ... INVALID_OPTIONS on mach port 0` inside
`_XMIGPostNotification < _AXUIElementPostNotificationWithInfo`: AppKit sends an
accessibility notification to another app that watches windows (a window
switcher), by a port name that has died and been reused for one of the probe's
own kernel objects, and the kernel kills the sender. A ten-line C program that
sends HIServices' own message to `mach_task_self()` dies with the identical
guard and codes (2026-09-27). Nothing in Photonz sends that message, so
`crash-report.mjs` names it `macos-ax-notify` and says "a macOS fault, not the
app"; `playtest.sh` prints `==> First try: CRASHED ...` (not a `Verdict:`) and
runs the walk once more, and `playtest-all.sh` marks a pass that took two as
`ok  on a rerun: the first try hit a macOS fault`. A second one in a row is
reported as CRASHED like any other. `PHOTONZ_CRASH_REPORTS_DIR` points
`crash-report.mjs` at another folder, so a drill can hand it a report.

A probe crash, that fault or any other, deliberate or not, also used to leave
"Photonz (Probe) quit unexpectedly" over the person's work, and while it was up
no app could take focus, so every walk after it failed for want of a key
window. macOS shows that alert only when the crashed app was a regular Dock
app, which every video and tutorial walk makes the probe; an accessory probe
dies without one (ReportCrash logs "was NOT user visible"). Now
`Scripts/probe-crash-alert.mjs` closes it: `playtest.sh` runs it the moment it
sees the probe die, `probe-app.sh` before every launch and on `--quit`, and the
go loop between tasks. It closes only an alert that went up after the probe's
launch with a probe crash behind it (found in ReportCrash's own log, since macOS
stops writing reports for an app past a daily cap and still shows the alert),
and only when that alert is the one new one; anybody else's alert is left alone.
`node Scripts/probe-crash-alert-drill.mjs` is its drill.

`Scripts/playtest-all.sh` counts crashes apart from failures
(`==> 3 passed, 1 failed, 2 crashed`), lists what each died in above the counts,
and still puts their names in the list under it, so the walk check files them
like any other broken walk (`queue/bin/sweep-parse.mjs`).

The example walk, `Scripts/playtest/redline-walk.json`, opens the settings
fixture and walks the whole redline flow: Distance, Size, Gap, Alignment, a
captioned arrow, Copy as Spec List and Copy Image. Copy it and change the
points to write a new one.

## What you get back

**A run's folder holds that run's files and nothing else.** Before it writes a
line, a walk EMPTIES the folder it is about to write into, so the pictures in it
are the ones this run took. It used to delete only `done.json`, which read as
harmless and was not: a walk that stopped at step 17 sat in a folder still
holding step 20's photograph from a healthier run days earlier, with nothing on
the file to say which run it came from, and an audit ships a `-sc.png` picked
out of that folder by name. The first line of every `log.json` says what was
cleared. A walk refused because the screen was locked clears the folder too: it
took no pictures, so it leaves none, rather than leaving yesterday's under
today's `done.json`.

How much of the folder a run may claim is decided in `PlaytestOutputFolder`
(PhotonzCore, unit tested). Its own folder under `/tmp/photonz-playtest` is
emptied whole, hidden files aside. A folder anywhere else is assumed to be
shared with something that is not this walk — a folder beside the walk scripts
would be shared with 500 of them — so only the files a run writes under a fixed
name go (`log.json`, `done.json`, the menu shot notes), and the run says in its
log that any other picture there may be old.

Everything lands in the script's `out` folder. A walk that names none gets
`/tmp/photonz-playtest/<walk name>`: never a folder inside the repository,
because renders and captures run to megabytes and a default that lands in the
working copy gets committed by accident. A relative `out` is still relative to
the script, for the rare walk that wants its pictures beside it. A script that does not
parse lands there too, with `done.json` naming the step and the field, so a
typo comes back in a second rather than as a timeout on an empty folder:

- `<name>.png` for every `snapshot` (the editor window at 2x, exactly what a
  person would see) and every `render` (the composited document). A `-sc.png`
  beside it takes in anything hanging off that window as well, which is how a
  tooltip — a window of its own, hung on the one it labels — is in the picture
  at all; the picture then covers the rectangle the family fills rather than
  the window alone.
- `log.json`: one entry per step with the elapsed time, what the step did,
  and, after anything that changes the editor, its state: tool, Measure mode,
  the chip under the canvas (`hint`: the Measure hint, or the Pen's line about
  what a click does and how to put the tool down), copy confirmation, layer count, whether Undo and Redo have
  anything to do (`canUndo`, `canRedo`), whether this process has focus at all
  (`appActive`, always false in a walk), every measurement (name, value,
  role, feet, frame), every annotation (shape, caption, frame), legend
  entries, whether the edge map is ready, who has the keyboard, and the
  pointer's shape (`cursor`: `arrow`, `openHand`, `closedHand`, `crosshair`,
  `resize-up-down`, `rotate`, …) alongside what the canvas DECIDED was under
  the pointer (`cue`: `none`, `grab`, `rotate`, `resize-<axis>`), the canvas grid as the layers
  themselves are drawing it (`grid`: the zoom, a strength per rung, and which
  side of the picture it is on, or "nothing drawn"). A `drag` line
  also reports the cursor WHILE the button was down, the only moment a
  closed-hand grab exists. The real OS pointer is not where a synthesized click
  is, so read the cursor from a `move` step's `describe`, not from the state
  line right after a drag.

  **Assert on `cue` and read `cursor` as corroboration.** `cue` is the app's own
  answer for the point the walk moved to, so it is exact and repeatable.
  `cursor` is the real OS pointer, and a walk's pointer is synthesized while
  the real one is somewhere else on the screen entirely: any redraw that
  re-reads the real pointer position hands the cue back, so one stage in a long
  walk can come back `arrow` while the other thirty agree. That is the harness,
  not the app. `Scripts/playtest/grab-cue.json` walks every handle on the canvas
  this way.
- `menus-<stage>.json` and `menus-<stage>.txt` for every `menus` step: the menu
  bar as a tree for a program, and the same reading as indented text you can
  `cat` when you want to quote a menu item.
- `done.json`: `status` (`ok`, `failed`, or `locked`), how many steps completed,
  and the error when one failed. A run with the screen locked adds
  `screenLocked`, `lockSafe` and, when it photographed anything, `pictureLabel`. The run stops at the first failing step; the
  log keeps everything before it.

## A locked screen takes the names, and only the names

Much of the above is found BY NAME: the button called "Add Effect", the row
called "Background". Some of those names are the app's own register of its
controls, which a lock cannot touch, and some are the accessibility label
SwiftUI hands to AppKit, which is the one thing a locked Mac takes away. With
the login window up, such a control is still laid out at the right place and the
right size and still carries its tooltip, and its name comes back empty, so a
walk reports it missing while it is on screen.

The rest of the app carries on. On a locked Mac a walk still drags out a
rectangle and moves things (`changed 7 ... last 608.0/448.0`), still has
animations running (`5 restless (animating CAShapeLayer transition)`), and still
photographs the window: on 2026-09-17, on a Mac locked since the 14th,
`redline-walk` ran all 70 steps and wrote fourteen real `-sc.png` pictures, and
`layers-list-follows-pick-walk` ran 103. So layout, animation, driving and
screen capture all keep working; only the accessibility names go.

So the walk set is sorted rather than stopped. `PlaytestLockSafety`
(PhotonzCore, unit tested) holds one list of the step kinds watched working
under a lock and one of the kinds a lock stops, with the reason each. A walk
made only of the first runs, with nothing to set:

| Layer | With a walk that survives a lock | With a walk that does not |
| --- | --- | --- |
| The harness | Runs it. `status` is the real verdict, with `screenLocked: true` and `lockSafe: true`, and `pictureLabel` says what the pictures cost. | `status: "locked"`, naming the step that needs a name and how many pictures forcing it would still get. |
| `Scripts/playtest.sh` | Exits 0 or 1 as usual, and prints the label to put under any picture that is shipped. | Exits **3**, not 1. |
| `Scripts/playtest-all.sh` | Counts it as a pass or a failure like any other. | Prints `COULD NOT RUN`, carries on to the rest of the walks named, and exits 3 at the end. |
| `queue/bin/walk-check.sh` | — | Files nothing for it and counts it as could-not-run in the check's record. |
| `Scripts/probe-app.sh` | Says `· screen locked` on its `Grants:` line, with the cost spelled out. | Same. |

Opening a panel menu joined that list on 2026-09-22, and it was the biggest
stop left in the set at 80 walks. Nothing about a `panelMenu` step needs the
menu to be ON SCREEN: its rows are read out of the button's own `NSMenu` and a
row is chosen with `performActionForItem(at:)`, both inside the app's own
process, and the menu's own name comes from the panel's register. What is still
refused is a `panelMenu` that asks for a `shot`, which is the one part that
really does need the menu drawn, and one opened by `clicking` another control,
which nobody has watched. The doubt that had kept the whole kind refused was the
colour picker, and it turned out to be about how a synthesized press was
delivered rather than about the lock: with the screen locked on 2026-09-22,
`picker-controls-walk` pressed a colour well and then pressed Solid, Linear, Add
a stop, Radial and Angular inside the popover it raised, and passed, as did nine
other walks that press a well.

A step kind joins the survives-a-lock list by being WATCHED working under one,
never by looking safe; anything unproven is refused rather than trusted. Force a
refused walk with `PHOTONZ_ALLOW_LOCKED_WALK=1` when you need the pictures it
can reach before its first name lookup: those pictures are the real window, even
though the run's later steps are a fact about the lock rather than about the app.

Every picture taken under a lock carries a label saying so, because one thing
about it is not what a person at the machine would see: colours can read dimmed.
A tutorial card used to be a second cost and stopped being one on 2026-09-22: a
guide a walk is driving keeps its card up however buried the window is
(`TutorialCardPresence`), and a `snapshot` taken while a guide is showing
refuses to photograph a window the card is missing from, reporting `locked`
rather than a failure when the screen is locked.
In an audit that label is the step's `shotNote`, and the dashboard prints it
under the picture.

### Pictures of the window in its in-front look

A walk never takes key (2026-09-26), and AppKit draws a window behind another
app in its background look: the system's blue button turns grey (in light mode
on macOS 26 white words on a white pill), an on switch, a picked segment and
the traffic lights turn grey. On 2026-10-09 that read as Edit Original's Done
"missing" in every light picture, and until 2026-11-12 nearly every audit
picture carried a note apologising for it.

So the harness LENDS each window it photographs the look it has in front
(`PlaytestFrontLook`): AppKit keeps a window's key look apart from whether it
is key, and `acquireKeyAppearance` hands over the look alone. The app stays
inactive, the window stays unkeyed and no become-key notification is posted,
so the person keeps their keys and their front window (`queue/bin/focus-drill.sh`
reads clean). Measured on 2026-11-12: a walk's pictures of the editor and of
Settings matched the same walk run with `"front": true` to the pixel, where
before the switch track read (77,75,74) against the in-front (56,122,244).
The window server takes the look back from a window shown a moment before (a
recording's window, at alpha 0 between pictures), so a window once lent keeps
it for the rest of the walk: the probe refuses `resignKeyAppearance` for it.
The one thing the lend cannot reach is a default (Return) button's blue, which
wants the app itself active.

Every picture, film and menu picture is lent the look before the shutter. A
walk about the background look itself (a button that must stay readable
behind) says `"behindLook": true` in its setup, and its pictures keep that
look. Only those, or a picture whose lend did not take, are listed in
`done.json`'s `behindPictures` beside `behindLabel`, the `Window captures:`
line says how many show the window's background look, and
`Scripts/playtest.sh` prints the label to put in the audit step's `shotNote`.
A button that must stay readable behind uses `.buttonStyle(.activeProminent)`
(`ActiveProminentButtonStyle`) rather than `.borderedProminent`.

The lock is NOT an excuse for a missing picture. `PlaytestCaptureLedger` used to
withhold a capture failure and report "macOS refuses every one" whenever the
screen was locked; both were wrong and both are gone, so a refused capture is a
failure whenever this app holds Screen Recording, locked or not.

Nothing tries to unlock the Mac, and nothing fights a person who locked it on
purpose. What the harness does do is hold a run that STARTED unlocked awake for
its length (`caffeinate -d -i -u`, bounded, released on exit), so a sweep can
never be locked out half way through — which is exactly what happened to the
sweep that began at 2026-09-14 20:42 and was four minutes old when the Mac
locked at 20:46:47. `PHOTONZ_WALK_AWAKE_SECONDS` caps that assertion (default
7200).

Full reasoning, and what the one night it went unnoticed cost:
`Sources/Photonz/Playtest/PlaytestScreenState.swift`.

## Script format

```json
{
  "out": "/tmp/photonz-playtest/my-walk",
  "setup": { "forget": ["text"], "captures": ["fixtures/probe.png"] },
  "steps": [
    { "do": "open", "file": "../../Tests/PhotonzRenderTests/Fixtures/settings-pane-2x.png", "width": 1280, "height": 840 },
    { "do": "measureMode", "mode": "size" },
    { "do": "move", "at": [356, 786] },
    { "do": "snapshot", "name": "size-hover" },
    { "do": "click", "at": [356, 786] },
    { "do": "describe", "stage": "size", "note": "Save Changes measured" }
  ]
}
```

Points are in **document units** (what the `open` log line reports, for a 2x
capture that is device pixels) unless a step says `"space": "view"` (the canvas
view's own points) or `"space": "window"` (the whole window, measured down from
its top-left corner). Window space is the only way to name a spot that is NOT on
the picture, like the right hand panel or the chrome beside it; the `blank` and
`open` log lines report the window size and the canvas size, so you can work out
where the panel starts. The `open` entry also states the document size and pixel
scale so you can read coordinates straight off the fixture.

In the modelling view a `move`, `click` or `windowDrag` point can also be a
point of the model: `"at": [x, y, z]` with `"space": "model"`, in metres with y
up, is aimed at wherever the active viewport's camera shows that point when the
step runs (`modeler-tape-measure-walk.json`). It survives a change of view or
window size, which hand-worked view points do not. A `drag` in the modelling
view notes what each move cost (median and slowest) and the longest main thread
pass from the press to just before the release, the frame a person waits on
while the model follows the pointer, with the landing left out
(`modeler-long-path-drag-walk.json`).

### What a walk needs set up, in the walk

The probe keeps its settings between runs on purpose: that is what a person's
app does. The cost is that a walk which changes one of them passes the first
time and fails the next, having gone looking for a value it moved itself. Two
walks were doing exactly that on 2026-09-04 — one changed the remembered text
size from 24 to 48 and then could not find the 24, and one needed a picture
copied into the Screenshots folder by hand and said so only in a note.

So a walk SAYS what it needs, in an optional `setup` block above `steps`, and
the harness performs it before step one and undoes it when the run ends, pass
or fail. The `setup` line is logged as step 0, so the log says what was done.

| In `setup` | what it takes | what happens |
| --- | --- | --- |
| `forget` | a list of memories (below) | Those settings go back to the values a machine that had never run Photonz would have, before the first step. |
| `captures` | picture files, relative to the script or absolute | Each is copied into the capture folder (`~/Pictures/Screenshots`) so History has it, and taken away again at the end. (The Library's Media shelf is the open document's own pictures and is not fed by this: put a picture in with `dropImage`.) A name already taken there fails the walk rather than writing over someone's screenshot. |
| `expectNoControl` | guide steps, named `"<guide>/<step>"` | Those steps are expected to point at a control that is NOT there, and the usual check turns around for them: the step has to find nothing, or the walk fails saying the declaration is out of date. For the rare walk that exercises the fallback on purpose, like skipping every step of the trim guide so nothing is trimmed and there is no Save button to ring. |
| `front` | `true` | The probe is the ACTIVE app for the whole walk, as every walk was until 2026-09-26. A walk never brings the probe forward otherwise (the person at the Mac keeps their keys), which leaves the menu bar frozen at launch and makes SwiftUI ignore some clicks and every drag. A walk that proves which menu row a chord reaches, or clicks a cut, a caption or a guide's control, says this. It then needs the Mac to itself (`queue/bin/walk-needs-the-mac.mjs`): it waits for the person to be away and stops if they come back. `windowDrag` and `dragGrip` take the front for their own drag without it. |
| `behindLook` | `true` | Every picture keeps the window's BACKGROUND look, the way it looks behind another app, instead of the in-front look the harness lends each photographed window (`PlaytestFrontLook`, 2026-11-12). Only for a walk about that look itself (`blue-confirm-buttons-read-behind-walk`, `edit-original-done-reads-behind-walk`); its pictures carry the background-look label. |
| `shown` | `true` | The editor's window stays at full alpha for the whole walk, behind the person's own windows, instead of sitting at zero alpha between pictures. For a walk timing the main thread while a video plays, so it times a window that is really drawn (`a-long-captioned-recording-plays-walk`, 2026-11-16). A guarded `wait` (`longestUnderMS`) also prints how many passes reached its limit (`LongPassTally`). |
| `flags` | features and whether each is on: `{ "next-measure-modes": false }` | Those features are switched for the length of the run and put back at the end, however it ends. The names are the ones in the Experiments window. |
| `history` | a count: `500` | History reads a made-up folder of that many captures instead of the person's own Screenshots folder: every third one a recording (the guides' sample), the rest four real screenshot shapes (a whole Retina screen, a window, a region, a toolbar the ratio cap crops), newest first a minute apart. Built once under `/tmp/photonz-playtest/generated-history-<count>` and reused. For a walk about how history copes with a big folder, whose numbers must not depend on whose Mac it ran on (`history-filter-switch-speed-walk`). |
| `scratch` | files, relative to the script or absolute | Each is copied into an EMPTY FOLDER OF THE WALK'S OWN, made fresh for the run and thrown away at the end. The walk names one as `"scratch/<file name>"` wherever a step takes a file. This is for a walk that WRITES beside the picture it opened — `saveLayers` keeps the layers next to it — so it starts from the same nothing every time and leaves nothing behind. |
| `referenceEdit` | `6`, `20` or `60` | The walk starts with the reference edit open (`Sources/PhotonzCore/ReferenceEdit.swift`): the long, busy video every speed fix measures against, that many minutes long, written fresh as a project under `~/Library/Caches/Photonz Reference Edit` and opened as a person opens one. Its four Retina screen recordings and its music are written there first if the Mac has none (about three minutes, once). `reference-edit-opens-walk` is the template; `Scripts/perf/reference-edit.sh 6` opens the same edit in the probe by hand. |
| `timedWithoutMarkers` | `true` | Every timed `press` and `action` is timed with the walk's own markers taken down, so its `mainBusy`/`longest` reading is what a person's click costs. The probe hangs an invisible AppKit view behind everything a walk finds by name, about 800 extra views with a clip picked, and SwiftUI pays for each whenever the panel changes (a first clip pick read 80ms with them, 35 to 50 without, 2026-10-07). They come down once the step has found what it clicks and go back up, settled, before the next step looks for anything; the log line says what taking them down cost and that it is not counted. Stopwatch walks say this; it adds about 0.7s a timed step. |
| `askModelMissing` | `true` | Ask finds no model downloaded: for the length of the walk the probe looks for Ask's models in an empty folder of its own, so a walk about Ask's first run on a fresh Mac (`ask-sets-itself-up-walk`) means the same on a Mac that has the model. |
| `offline` | `true` | The probe is cut off from everything but this Mac's loopback for the rest of its life (`PlaytestOffline`, a sandbox it puts on itself), and every program it starts after inherits the block, Ask's model servers included. Setup proves it with one fetch from the web that must fail and says so in the log. How a walk shows Ask runs with no network without touching the person's Wi-Fi (`ask-runs-with-no-network-walk`). |

The memories a walk can forget, by the word it uses:

| Word | What goes back to new |
| --- | --- |
| `text` | The font, size, weight and colour a new text block is made in. |
| `color` | The recent colours, the foreground and background fills, and which tab the colour picker opens on. |
| `shapes` | The look a new shape, arrow or callout is drawn in: paint, stroke, corner radius, and whether it has a fill at all. |
| `measure` | The Measure mode and the saved measure looks. |
| `tools` | Which tool each family in the toolbar stands for, the wand's reach, and what the Lens tool will next draw: its kind and the number each adjustment was last set to. |
| `groups` | Which groups in the layers list are open. |
| `panel` | Whether the dock and the Library are showing, how wide the dock is, which shelf the Library is on, and the order and collapsed state of the dock's sections. |
| `grid` | Whether the canvas grid is on, how far apart its lines are, how often one is stronger, and whether it draws rows as well as columns. |
| `frames` | The size a new frame is offered at, which is the last one made. |
| `tutorials` | Which guides have been finished, and where you stopped in any left part way. |
| `motion` | Whether the timing strip across the bottom is open or put away to its row. |

#### Switching a feature off for one walk

A guide is only offered when the feature it teaches is switched on, and plenty
else in the app reads a flag the same way, so "what this looks like switched
off" is half of what a walk has to be able to say. Name the features in `flags`:

```json
{ "setup": { "flags": { "next-measure-modes": false, "next-measure-panel": false } } }
```

Three things to know about it:

- **They are switched before the app has finished launching**, not at step one.
  The menu bar is built once, so a feature switched off after that still has its
  rows hanging in Help. The walk's script is read in `PhotonzApp.init` for this
  and nothing else (`PlaytestFlagOverrides`).
- **A name no feature answers to fails the walk**, when the script is read if no
  release has it and at setup if the release this probe runs does not. Switching
  nothing and passing anyway is the whole thing this replaces: before it, the
  flags-off half of a feature was checked by hand with `defaults write` and put
  back by memory, and the walk written for it passed either way, so it was
  deleted rather than left in the sweep.
- **Step 0 of the log says what the run was configured as**, including a feature
  that was already the way the walk asked for, because what a walk proves is the
  configuration it ran in and not the edit it happened to make:
  `ran with next-measure-modes off, next-measure-panel off (switched
  next-measure-modes, next-measure-panel; the rest were already so)`.

`Scripts/playtest/tutorial-shelf-measure-off-walk.json` and its `-on-` twin are
the pair this was built for: the Redlining tutorials shelf is gone from Help and
from the Tutorials window with the measure features off, and back with them on.

A walk that reads a setting it never set is the one to think about here. Drawing
a rectangle and then opening its Fill colour needs `"forget": ["shapes"]`,
because the shape tool remembers the look it was last left holding, and a
rectangle left with no fill at all has no Fill colour to open.

#### Every walk says it, and `"forget": ["all"]` is the answer when in doubt

Saying nothing is not the same as needing nothing, and for a long time 252 of
the 497 walks in the folder said nothing. What those walks were really running
against was the history of whichever machine they were on. Read off this one on
2026-09-16, that history was: a remembered text face of Georgia, a tutorial
stopped six steps in, three layer groups left open on a fixture, and a dock
section order one migration out of date. Not one walk asked for any of it, and
every one of them inherited all four.

So the line is not optional, and `Scripts/test.sh` holds every walk to it
(`PlaytestWalkSetupTests`). `"forget": ["all"]` is the whole of it for a walk
with no opinion, and it is the right default: it costs nothing to clear a
setting a walk never touches.

Naming areas instead is a claim, not a shortcut. A walk that writes
`"forget": ["text"]` is saying it wants everything else inherited on purpose,
and it owes the reader a line saying why.

### A guide that points at nothing fails the walk

Any walk that drives a tutorial is holding that tutorial to its own promise. The
harness checks it in two places, and neither needs a line in the walk:

* **As the walk lands on a step.** Every `{ "do": "waitFor", "condition":
  "tutorialStep" }` waits out a grace period for the step's control to be found
  on screen, and fails naming the guide, the step, the name nothing carries and
  every name that IS on screen. The walk's window is put in front first: the
  probe's windows are invisible and never active, and a guide over a covered
  window draws nothing on purpose.
* **At the end of the walk.** Every step the guide displayed is swept again, so
  a step the walk never waited on is still judged. A step that was never on
  screen long enough to find anything is reported in the log rather than failed,
  because a covered window is not a missing control.

`Scripts/test.sh` holds the other half: every guide in the catalogue has to have
a walk that waits on every one of its steps
(`TutorialWalkCoverageTests`). Together that is the whole claim: every guide is
driven, and every step of it pointed at something real.

### A walk hands the next one the machine it started with

`forget` says what a walk needs at the START. The END is the harness's job, and
it does it for every walk whether or not the walk said anything: as a run
finishes, pass or fail, every remembered setting in the table above goes back to
exactly the value it held before step one, and the `setup` line at the foot of
the log says which areas had to be put back.

This is what makes the ORDER of the walks stop mattering. Before it, four walks
passed on their own and failed inside the full run (2026-09-05): something
earlier had moved a text size, a colour or the dock under them, and the failure
said nothing about the app at all. A walk still watches the app remember things
while it runs, which is the point of the probe keeping its settings — it just
cannot spend that memory on the walk after it.

When a walk changes a setting it never declared, the same log line names it
("changed without saying so: text, panel"). Nothing fails over that, since the
machine is already back; it is the line to read when you want to know what a
walk is quietly touching, and therefore what it may be quietly reading.

### The probe keeps its hands off the keyboard and the mouse

The probe runs on a machine somebody else is using. So, alone among the three
bundles, it takes no system-wide input: it registers none of the capture
hotkeys (⇧⌘3/4/5/6, ⌃⇧F5, ⇧⌘H), and the capture history overlay does not close
when a click lands in another app. The switch is `AppFlavor.claimsInputOutsideItself`
in PhotonzCore; the dev and release builds behave exactly as before.

Without that, a walk is steerable by whoever is at the keyboard. The two
history walks failed in the sweep on 2026-09-06 and passed twelve times in a
row on a quiet machine minutes later: one click aimed at another window, or one
real ⇧⌘H aimed at the user's own Photonz, had taken the overlay down under a
walk that was checking it.

Nothing is lost from what a walk can check. A `shortcut` step presses ⇧⌘H
through the menu bar, which is in-process, and Escape and a click on another
Photonz window still dismiss the overlay, which is what the walks exercise.

A walk that has to prove what comes BACK when a document is opened afresh does
it inside itself, with `closeDocument` and a second `open`. Handing that proof
to a second walk, which is how it used to be done, made a walk that only passed
when another one had run first.

### The probe is silent to the room

Walks play real documents with real soundtracks. On 2026-11-26 the person at
the Mac heard music and synth voices from nowhere: a scrub walk's probe was
playing out of the built-in speakers (`pmset -g assertions` listed an
`audio-out BuiltInSpeakerDevice` assertion created for its pid). So the probe
tells Core Audio two things about itself the moment it launches
(`PlaytestSilentProbe`):

* `kAudioHardwarePropertyProcessIsAudible` 0: nothing the process plays is
  heard, on any device.
* `kAudioHardwarePropertySleepingIsAllowed` 1: its running output no longer
  keeps the Mac awake, which is what the `audio-out` assertion is. The loop
  holds the Mac awake on its own.

**Where the tap sits.** Nothing about the app's sound changes. The document's
engine, the scrub's engine and the plain video player still run on the real
output device, at its real rate, latency and clock; the system zeroes the
probe's share at the very last step, inside Core Audio, after the device has
taken it. Every measurement a walk makes is upstream of that: `listen` taps the
main mixer, the scrub counts the loudest sample it put on its engine, the speed
walk's sound tally and the sync checks read the engine's own clock and host
times. A tone on an engine read the same mixer peak (0.05), the same
presentation latency and a valid host time on its last render with the two
switches and without them. The alert beep is played by the system's sound
server, not the app, so the mute cannot reach it: in a silent probe `AppBeep`
skips it. A beep AppKit makes on its own (an unhandled key in a text field) can
still be heard.

`soundExpectPlaying` and `soundScrubAcrossIt` fail when the probe is audible
or holds an `audio-out` assertion while its sound plays, so every walk that
plays sound is the check, and `an-editing-session-walk` carries one, which puts
it in every walk check.

**To hear a walk**, run it by hand with the switch on:

```
PHOTONZ_PROBE_SOUND=1 Scripts/playtest.sh Scripts/playtest/hear-the-scrub-walk.json
```

`Scripts/probe-app.sh` passes it through to the app, and the probe logs
`Probe sound: heard out loud, as asked`. The dev and release apps are never
touched: the switch is compiled into the probe alone.

`Scripts/playtest-all.sh` with no walk named runs the walk check, the lean set
in `Scripts/walk-check.json`, and prints a line each. Run it twice in a row: the
same answers both times is what says the set can be trusted.

### The walk check: a lean set, run by the loop

Walks are for journeys through the app that no unit test can follow. The loop
runs one set of them, `Scripts/walk-check.json`: at most 60 walks, each with the
surface it covers and why it is there, in minutes, between tasks after any task
that lands code (`queue/bin/walk-check.sh`). A check skips window captures
(`PHOTONZ_PLAYTEST_CAPTURES=off`; the offscreen drawings are still written), does
not wait for a person at the Mac (a walk that needs the Mac to itself is skipped
and tried at the next check), and writes each walk that fails onto the open task
that owns it, or onto one standing walk task (`queue/bin/walk-check-record.mjs`).

```bash
Scripts/playtest-all.sh --no-build     # the walk check, by hand
queue/bin/walk-check.sh status         # what the loop's last check found
```

Until 2026-12-16 the loop ran every walk in the folder, 1,337 of them in about
7.5 hours, every three days in sittings with a rotating check in between: about
92 hours of the loop's wall clock in 30 days, for about seven real bugs. The
other walks are retired: nothing runs them, they still run by name, and the
folder only shrinks (`WalkCheckSetTests`). What a walk used to check that is not
a journey belongs in a unit or render test in `Scripts/test.sh`.

Naming walks is never gated, and while you are building it is the check you
want: `Scripts/playtest-all.sh --no-build caption` is seconds, not an hour.

`PlaytestWalkSetupTests` holds the rest of the line — no walk may hide
setup in prose, every borrowed picture has to exist, and no walk may name a menu
by a value an earlier step of the same walk chose.

| `do` | fields | what happens |
| --- | --- | --- |
| `blank` | optional `canvasWidth` `canvasHeight`, optional `width` `height`, optional `card`, optional `pixelScale` | Opens a NEW EMPTY WINDOW and hands it a blank white canvas, the way the empty window's Blank canvas row does once a size is chosen. Defaults to the offered size (`BlankCanvas.defaultPreset`). `width`/`height` set the window frame, as in `open`. `card` names a snapshot taken of the empty window first, which is the only way to photograph the onboarding card — it stops existing the moment a document arrives. This is how a walk starts from nothing instead of from a screenshot. `pixelScale` is how many of the document's numbers make one point: leave it out and the document counts one to one, the way a blank canvas always has; say `2` and it counts in twos, the way one opened from a Retina capture does. It is the only way a walk can put two documents that count differently side by side, which is what proves a shared component crosses between them at the size it should be (`shared-component-scale-walk.json`). |
| `startFromFrontDoor` | `press`, optional `tile` `answer` `width` `height` `card` `rest` `first` `gone` | Opens New Window's front door and presses `press` on it by pointer (and `answer` in the sheet it puts up), then takes over the editor that opens; the front door has to close on its own. `tile` picks a template first, `card` photographs the front door before the press. `rest` puts the walk's pointer on a Recent card by its file name, which brings its action row up, and `first` clicks controls of that row by pointer before the press (`"first": ["Copy project.photonz"]`), so a walk proves a card's Copy, Remove from Recent or Edit the way a hand reaches them, and `gone` claims a control (a card taken off Recent) has left the front door before the press (`front-door-recent-card-actions-walk.json`). |
| `open` | `file`, optional `width` `height` | Opens the file in an editor window (path relative to the script or absolute), waits until it can be driven, hides it, sizes it. Every later step targets this editor. A movie opens the way the app opens one: with `next-a-recording-is-a-document` on it lands in the ordinary editor as a document with time, so a walk can play any recording in `fixtures/`, not only the sample. |
| `memory` | optional `mark`, `underMB`, `editorsAtMost`, `withinPercentOf` + `percent` (default 20), `risingOver` | Reads Photonz's own memory the way Activity Monitor counts it (its footprint, after handing freed pages back) and how many picture editors are still alive, remembers it under `mark`, and fails when it is over `underMB`, more editors than `editorsAtMost` are alive, it is more than `percent` over the first reading marked `withinPercentOf`, or the readings marked `risingOver` keep climbing. Needs no window, survives a lock. The budget and why: `docs/design/memory.md`; the guard every rotating check runs: `closed-windows-give-their-memory-back-walk.json`. |
| `speed` | `measure` (`play`, `scrub`, `edits`, `idleBuilds`, `timeline`, `memory`, `export`, `compare`), optional `fromMS`, `seconds`, `speeds`, `edits`, `form`, `baseline` + `marginPercent` (default 50); a `play` step may add `atLeastPerSecond` and `worstGapMS` and then fails a canvas below that pace or holding one picture longer while the playhead moves | One measure of the speed walk on the open video, every number written into the walk's `speed.json` (`SpeedRun`): frames due against frames shown while it plays (whole and per transition), how far the picture trails a hand on the playhead, the longest main thread pass of an edit made while it plays, view bodies per playing frame, timeline refresh times, memory each second, export time. `compare` fails on any number worse than the baseline file by the margin plus a floor. Every measure is capped in time. Survives a lock. Short form: `speed-walk.json`; long form and compare: `Scripts/perf/speed-walk.sh`, `Scripts/perf/compare.sh`; design: `docs/design/video.md` 8e. |
| `wait` | `seconds`, optional `onTheClock` | Gives the editor up to `seconds` to finish what the step before it started, and carries on the moment it has. Never returns sooner than one run loop turn, never later than `seconds`, so nothing waits longer than it used to. Prefer `waitFor` when there is a condition to name. `onTheClock: true` spends the whole time instead, and is only for a walk about a CLOCK rather than about work: the line at the foot of the canvas leaves six seconds after it arrives whether the app is busy or not, so an ordinary wait is back in a tenth of a second having proved nothing about the six (`notice-waits-under-the-pointer-walk.json`). See "What a wait waits for" below. |
| `key` | `key`, optional `modifiers` | Presses and releases a key. `key` is one character or `return`, `escape`, `tab`, `space`, `delete`, `left`, `right`, `up`, `down`, or `option` for a tap of Option by itself. Modifiers: `command`, `shift`, `option`, `control`. Plain keys go to the window like typing; chords are offered to the window, then the menu bar, and then, if neither claimed them as a shortcut, sent to the window as an ordinary press (which is what ⇧↑ in a number field is). The log says who took them: `window`, `menu`, `responder chain`, `the field being typed in`, or `the default button "..."` when the press answered a question sheet. **A question sheet is answered by its name.** ⏎ at a sheet presses its default button and ⎋ presses Cancel, and a walk fails at the step if the sheet is still standing afterwards, with the `press` step to use instead. See "Answering a question the app asks" below. **⎋ puts away a popover that is up**, the way it does under a hand: the press is aimed at the popover rather than at the editor, and where AppKit would only do that for the key window — which the probe never has — the popover's own close runs instead, so the chevron that opened it goes back to shut. |
| `appKey` | `key`, optional `modifiers` | Presses and releases a key by handing it to the APPLICATION instead of posting it into the window. `key` goes straight to the window, which is right for typing and for menu shortcuts but invisible to anything watching the app as a whole — and an application-wide event monitor is what takes the history overlay down on Esc and on a click outside it. Use this when the thing you are driving listens to the app rather than to a window; use `key` for everything else. It does NOT need a document open: the press is stamped with the editor window when there is one and with whatever else the app has on screen otherwise, so the walks that stand on a first run can use it. |
| `shortcut` | `key`, optional `modifiers` `menuItem` `checked` | Presses a chord and REQUIRES it to reach a menu item that actually runs. Fails, loudly and with the reason, when no menu item carries the chord, when the item is not the one `menuItem` names, when something else takes the press, or when the item has nothing behind it. `checked` is for a SETTING's item: one that is simply on or off keeps ONE name and says its state with a checkmark, so `checked` names the tick the item must be wearing BEFORE the press and the walk fails when the checkmark lies. Use it for app-level shortcuts (Capture, New Window, Open); a window-scoped one fails by design and tells you to use `action` instead. See "Which shortcuts a walk can press" below. |
| `move` | `at` or `control`, optional `in`, `modifiers` | Moves the pointer without pressing anything (hover previews, snap dots, what the pointer SAYS a press would do, and anything the app does because something is being rested on). `at` is a point on the canvas. `control` rests on a control by the name the panel gives it, found and scrolled to exactly as a `press` finds one, with `in` naming its row when two wear the same words: use it for anything whose position depends on the words on it, because a button whose label changed moves and a walk aimed at numbers would come to rest beside it and quietly prove nothing. The log line says what the pointer came to rest on and what it walked off. `modifiers` are held while it rests there (`space` too, pressed as the key itself and held until the next pointer step: the Crop tool's open hand), which is how a walk reads a cue that only ⌥ brings up: the copy badge over a layer, and on a screen's own surface, where ⌥ means one thing on a picked screen and nothing at all on one that is not. See "What resting the pointer on something proves" below. |
| `pinch` | `to`, optional `steps` | Pinches the zoom to `to` (1 is 100%), around the middle of the canvas, in `steps` even nudges through the very call two fingers on a trackpad make. Every nudge is checked and the log line says whether the grid was drawn at each one, with `gridDuringPinch` in the state carrying one reading per nudge. This is the only step that can see a fault which exists only WHILE the zoom is moving: a `zoomIn` steps straight over it, and so does a snapshot, since the redraw that takes the picture is the redraw that puts things back. `Scripts/playtest/grid-pinch-walk.json` is the walk that reads it. |
| `hover` | `label` or `at`, optional `window` | Rests the pointer on a control until its tooltip shows, and moves the walk's pointer there as `move` does, so whatever reacts to being rested on reacts too: `label` is the text the tooltip starts with ("Arrow", "Measure"); `at` is a point, and one over no control leaves the tooltip behind. The log line says what showed and where, and a `snapshot` taken now includes it. `window` names another of the app's windows to rest in, by its title, the way `snapshot` does: the capture history is a floating panel of its own, so it is the only way to reach its controls. A point inside a named window is in window space, since there is no canvas there to measure from. |
| `click` | `at`, optional `count`, `modifiers` | Mouse down and up on the canvas. The press is handed to the canvas view itself, and the canvas runs under the timeline, the panel and the tool bar, so a point covered by any of them is a click no hand can make: the picture takes it as a click on nothing and drops whatever was picked. A point in `"space": "window"` that something over the picture covers therefore FAILS the step, naming what a real click would reach and pointing at `windowClick`; a document or view point that is covered still runs and its log line says `a real click here goes to ...`. On 2026-10-05 a walk clicked a clip piece on the timeline this way, the clip came out unpicked, and a real click picked it all along (`a-click-on-a-clip-piece-picks-it-walk.json`). The log line also says what the click cost: `handler` is the synchronous mouse-down and mouse-up time, and `mainBusy` is how long the main thread stayed busy afterwards, over how many run-loop passes, and the longest single pass (see "Reading the cost of a step" below). |
| `drag` | `from`, `to`, optional `steps`, `modifiers`, `halfway`, `hold`, `cancel`, `wobble`, `showsBox`, `expectFresh`, `landsAsHeld`, `pause`, `pauseAt` | In the modelling view `cancel` presses Escape before the button comes up. Mouse down, a run of drags, mouse up. `modifiers` are held for the whole gesture (Command drags free of every magnet). `space` is held as the key itself, pressed before the button goes down (or, in `halfway`, at the half way move) and let go after it comes up: the Crop tool carries its box under it, and slides a box being drawn (`crop-draws-the-box-you-drag-walk.json`). `halfway` is the modifiers in force for the SECOND half of the travel, when they differ: `"halfway": ["shift"]` against no modifiers presses the key with the button already down, `"modifiers": ["shift"], "halfway": []` lets it go partway through, and the release carries whatever was in force at the end. It is how a walk tests a LIVE constraint — ⇧ holding a caliper on its line, a 45° annotation — rather than only one that was held from the start; `Scripts/playtest/caliper-held-straight-walk.json` is the walk that uses it. Leave it out and the keys never change, which is every other drag. `hold` names a snapshot taken with the button still down, just before the release: the only way to photograph something that exists only mid-drag, like the yellow snap guide. `wobble` shakes the pointer by that many points as it travels, mostly back and forth along the line it is walking and half as much sideways, which is what a hand actually does. Every drag line reports what the snap guides did across the run: `guides caught 1, let go 1, changed 2, went back on themselves 0`. The last number is the one to read — a walk over a dense screenshot honestly crosses dozens of lines, but a guide that RETURNS to one it just left is the flicker, and it should be zero however hard the hand shakes. `Scripts/playtest/snap-hold-walk.json` and `snap-hold-foot-walk.json` are the walks that measure it. `cancel` presses Escape half way along the travel and then carries on to the end and lets go, which is a hand changing its mind: a walk that passes it has proved both that the drag went back AND that the rest of the gesture did nothing, since the button is still down for all of it. The Escape is handed to the canvas the way AppKit hands a key to whatever holds the keyboard. `Scripts/playtest/motion-pivot-walk.json` is the walk that uses it. `showsBox: true` claims the canvas was outlining the box this drag was MAKING while the button was still down, and that the box outlined is exactly where the thing landed once it came up. It is the claim for a container that arranges itself: a stack does not move its rows when its box changes and has no edge of its own, so a picture taken mid-drag looks the same whether the outline is live, frozen or missing entirely, and only the app can settle it. It takes no numbers on purpose, because the claim is that the outline and the landing AGREE. `showsBox: false` claims the opposite, and is how a screen, a plain group and a copy of a component are held to showing their resize by themselves rather than growing a second edge. Left off, a drag claims nothing either way. `Scripts/playtest/frame-live-other-kinds-walk.json` is the walk that uses both. `expectFresh` is the most of the picture, in percent, that may differ from the same document drawn from scratch: every frame the canvas shows during the drag is kept and, once it has landed, each is compared with a fresh render of the very document and pictures it was drawn from, and the landed frame is too. The canvas patches its picture in place, so anything it forgets to redraw stays painted; a fresh render remembers nothing. The worst frame is written beside the walk's pictures as `-shown.png` and `-fresh.png`. `Scripts/playtest/a-dragged-lens-leaves-no-trail-walk.json` is the walk that uses it. `landsAsHeld: true` fails the drag when 1% or more of the canvas differs between its PICTURE with the button still down (the composite, the crisp tile, the floated sprite and what is floated over it) and the one rendered after the release, and writes both as `<hold>-held-picture.png` and `<hold>-landed-picture.png`: the same claim `spaceHandle` makes for a turn. It is how a walk proves a moved layer that sits under another stays under it for the whole move; `Scripts/playtest/a-moved-layer-stays-under-what-covers-it-walk.json` is the walk that uses it. `through` is a list of points of the model the pointer passes on the way, on a smooth curve (a lasso round part of a sculpt), with `"space": "model"`. `pause` (seconds) stops the pointer part way with the button still down, sending no moves at all for that long, the way a hand holds still; `pauseAt` is where, as a share of the travel (half way unless said). It is how a walk proves an airbrush held over one spot builds up; `Scripts/playtest/marker-and-airbrush-walk.json` is the walk that uses it. |
| `expectFresh` | optional `percent` (0.5) | The same claim for the picture the canvas has now, once the last step's render has landed: for a change that is not a drag, like a lens switched to another kind, resized or turned up. |
| `expectBrushResponsive` | optional `pressUnderMS`, `movesUnderMS`, `longestUnderMS`, `simulatedAtMost` | CLAIMS the brush drag just before it kept up with the hand. Waits until no stroke has been simulated for half a second (eight at most), then reads the drag's press (how long `mouseDown` held the main thread: a smudge, a wash and oil read the paint under them there), its moves at the 95th percentile, the longest main thread pass from the press until it settled (the meter is zeroed at the press of every drag with the Brush in hand), and how many strokes `PaintRasterizer` simulated from the press until then. Each budget left out is only reported, which is how a before number is taken. `Scripts/playtest/smudge-after-paint-keeps-up-walk.json` holds a smudge over ten strokes to 50 ms, one 120 Hz frame, 50 ms and two strokes. |
| `pickBrush` | `medium` (`pencil`, `watercolour`, `oil`...), optional `size` in points | Puts that brush in hand the way picking its tile does, for a walk about painting rather than the chooser. A size it sets is remembered with the shape styles, so a walk that sets one forgets `shapes` in its setup. |
| `filmCanvas` | `name`, optional `scale` (pixels per point, 1 to 3) | Starts filming the canvas's picture (composite, sharp copy, sprite and the brush's live stroke) every frame it changes, for `expectPaintStill`. The next drag's release takes a frame of its own: the stroke as the hand left it, before any render. |
| `expectPaintStill` | `name`, optional `settleSeconds` (1.5), `changedFramesAtMost`, `liveVsLandedPercent`, `settledWithinMS` | CLAIMS what the film saw through the brush drag before it, held against the picture it settled on: frames that changed anything outside the new stroke's reach (where the picture before the press and the settled one agree), the share of the stroke's reach where the picture at the release differs, and how long after the release the canvas settled. Writes every frame, numbered by ms from the release, and `timeline.tsv` into `<name>-film`. Claims left out are only reported. `painting-holds-still-walk` holds six strokes to none changed. |
| `focus` | `field` | Gives the keyboard to a named text field in the inspector, by the label the field shows ("W", "H", "X"). Everything after it — `type`, `key` tab, an arrow key — then goes to that field, the way it would for a person who clicked it. Fails with the list of fields that ARE on screen, which is usually the fastest way to learn why a section is not showing. Needed because `click` goes to the canvas view and can never reach the inspector. |
| `type` | `text` | Inserts text into whatever field has the keyboard. Fails when nothing does. Note this bypasses the keyboard entirely; to prove a field still takes ordinary typing, press the characters with `key`. |
| `pen` | optional `pressure` (0 to 1), `tilt` (`[x, y]`, each -1 to 1) | Puts a pen in the walk's hand instead of a mouse: every `drag` after it reaches the brush as a tablet reading at that pressure and lean, until a `pen` with neither puts the mouse back. A synthesized move carries no tablet reading of its own, so this is how a walk paints a pressed or tilted pencil stroke. Every drag that paints also reports how long the canvas took over each move (`brush moves 28: median 1.2 ms, worst 3.4 ms`), the main-thread time a frame waits on. `Scripts/playtest/pencil-draws-and-shades-walk.json` is the walk that uses it. |
| `tool` | `tool` | Picks a tool directly (`select`, `arrow`, `measure`, and so on), for when its key was not honoured. |
| `measureMode` | `mode` | Presses I until the Measure tool is in `distance`, `size`, `gap` or `alignment`, and logs how many presses it took. |
| `waitFor` | `condition`, optional `value`, `timeout` | Polls until `edgeMap` (element detection done), `captionField` (a caption field has the keyboard), `tool` = `value`, `measureMode` = `value`, `sectionInView` / `sectionHeaderInView` = a panel section's header text, `layerRowInView` = a layer's name (its row is on screen whole in the layers list), `libraryPaneAtMost` = points (the Library's own pane at the foot of the panel is drawn and no taller than that: a video's Library opened by hand is the mock's short shelf, `video-library-short-shelf-walk.json`), `tutorialStep` = a guide step's id, `exportSizeWeighed` (the Export sheet has finished working out what a GIF or a HEIC will weigh, which it does by writing one, so a walk photographs a number rather than a percentage),, `soundSettled` (no cleaned copy of a sound is still being made and no Normalize is still measuring, so a walk reads the gain Normalize set rather than the one before it), `clipsOfOneRecording` = a number (the most timeline clips reading any one recording is exactly that many: how a walk proves an Option drag left a copy behind, and that one undo took it away), `clipCopyBadge` (the timeline put the copy badge on the pointer AND the cursor really is the badge, read after a `move` holding `option` over a clip; `Scripts/playtest/option-drag-copies-a-clip-walk.json` reads both), `zoomControl` = `shown` or `hidden` (the canvas zoom control that comes up on a zoom and fades five seconds later, Next; `Scripts/playtest/canvas-zoom-control-walk.json`), `displayZoom` = a whole percent (what the zoom percent reads), `cropBox` = the Crop tool's pending box as `"x, y, width, height"` in whole document points, or `none` (`crop-draws-the-box-you-drag-walk.json`), `askPicturesSetUp` (the picture model Ask paints with is set up: weights whole, tools installed, no download running), or `dialogUp` / `dialogGone` = a dialog's own words ("Resize Image", "Canvas Size", "Export", "New Frame", "Blank Canvas"). Times out as a failure. A dialog is a sheet the app draws for itself, so nothing in the window list carries its name and the editor is what gets asked; a name the build does not know never reads as "it has gone", it says so in the failure. |
| `toolFlyout` | `tool`, optional `choose`, `ticked` | Reads the list inside a tool's own button — the one a press and hold opens — by the tool's words ("Crop", "Measure"), and with `choose` presses one of its rows by the row's words. The list is drawn by SwiftUI end to end, so there is no AppKit button a synthetic click could land on: what the step fires is the row's OWN closure, the very one a click runs. The log prints every row and what kind it is: `(ticked)` for the live mode, `(command)` for a row at the foot that does something and leaves the tool in your hand alone (Crop carries Resize Image), `(greyed)` for one with nothing to act on. Choosing a greyed row fails rather than firing it. `ticked` claims which mode is live BEFORE anything is picked. A row that trails off ("Resize Image…") answers to its words without the ellipsis. `Scripts/playtest/tool-flyout-picks-tool-walk.json` walks the modes; `crop-resize-command-walk.json` walks the command. |
| `dragRuler` | `from`, `to` (seconds), optional `hold` | A drag along the timeline's ruler through the ruler's own press, drag and release (`RulerRange.swift`, `EditorState+RulerRange`): pressed away from the playhead it draws a range (the In and the Out set together), pressed on an end of the marked stretch it moves that end, pressed on the playhead it scrubs, with the snap a hand gets at the timeline's zoom. The log line names what the press took hold of and the marks it left. `hold` names a picture taken before letting go, the only moment the band being drawn is on screen. `clickRuler` goes through the same gesture without moving. A real pointer's drag on the ruler is `windowDrag`, which needs the Mac to itself; `Scripts/playtest/draw-a-range-by-hand-walk.json` is that proof and `draw-a-range-on-the-ruler-walk.json` uses this step. |
| `dragTracks` | `fromTrack` (a track name), `from`, `to` (seconds), optional `toTrack` (defaults to `fromTrack`), `option`, `hold` | A drag on empty track space through the tracks' own press, drag and release (`TrackRange.swift`, `EditorState+TrackRange`): without `option` it draws a box that picks the clips and pieces it touches on the tracks it crosses; with `option`, or with the Range tool (R) in hand, it picks a stretch of time on those tracks alone. The same moment on the same track is a click, which moves the playhead and lets go of what was picked. The log line names what was picked. `hold` names a picture taken before letting go. A track name may also be `Zoom <clip>` or `Zoom <track>`, the Zoom lane that clip's track shares among its zoomed clips, or `Under the tracks`, the empty strip under the last track where a box starts on a timeline full end to end, or `Keys <layer>`, all of that layer's key lanes together. `modifiers` are held for the whole drag: `shift` adds what the box touches to the pick, `command` flips each thing in or out. The box picks zoom bars and keys it touches too, and `expectTimelinePick` reads them as `<clip> zoom <n>` (counting from one along the clip) and `<layer> key at <ms> ms`; `expectClip` takes `<clip> zoom <n>` as a clip name to claim where that zoom bar sits. `Scripts/playtest/box-picks-everything-it-touches-walk.json` uses all of it. |
| `boxToEdge` | `fromTrack`, `from` (seconds), `edge` (`left`, `right`, `top` or `bottom`), `holdSeconds`, optional `toTrack` (defaults to `fromTrack`), `inset` (points inside the edge, negative for past it), `hold` | A box pressed on `fromTrack` at `from` and carried through the tracks' own press and drag to that edge of the tracks' view, level with `toTrack` for left and right, then held still while the timeline scrolls under it on its own (`TimelineEdgeScroll`), and let go. The log line says how far the window went along time and the tracks went down, the time between display frames while it scrolled (p50, p95, max), and what the box picked. `Scripts/playtest/box-scrolls-at-the-edge-walk.json` uses it. |
| `expectTimelinePick` | `clips` and/or `rangeOn` (lists of names), optional `from`, `to` (seconds) | FAILS unless the timeline has exactly these picked: `clips` by name, a piece of a cut clip as `<name> piece <n>` counting from one, `[]` for nothing; `rangeOn` the tracks a range on some tracks covers, `[]` for none, its ends within 40 ms of `from` and `to`. |
| `expectSoundLine` | `clip`, then at least one of `curves` (titles), `pickedPoints`, `pickedSegments` (counting from one), `followsLineAt` (seconds) | FAILS unless the volume line of the clip named `clip` stands as said: `curves` is each segment's curve in order as its right-click names it ("Linear", "Ease out", "Hold"); `pickedPoints` and `pickedSegments` are what is picked on the line, a segment named by the point it starts at, an empty list for none; `followsLineAt` holds the mix the player and the export are both handed to within half a decibel of what the line draws at each moment. Reads the editor, never a name off the screen, so it survives a lock. `Scripts/playtest/a-sound-s-volume-line-picks-and-shapes-walk.json`. |
| `expectRowSpan` | `row`, `sameAs` and/or `startsAt`, `endsAt` (seconds), optional `within` (default 0.05) | CLAIMS where a row's bar is DRAWN on the timeline, by the name the row shows: alongside the bar of the row `sameAs`, or between the two moments given. A part opened under a title has no times of its own and is drawn across the title it is in, which `expectClip` cannot see because it reads a layer's own times. Fails with every row the timeline draws and where. `Scripts/playtest/a-part-in-a-title-rows-across-the-title-walk.json` reads it. |
| `dragComponent` | `at` | Holds the component picked on the Library shelf over a point WITHOUT letting go, so a `snapshot` taken next photographs the landing box and the dashed frame it would join. The log line says what the canvas answered: whether it would place a copy or refuse, how big the box is, and whether it is joining a frame. A synthesized mouse drag cannot start a real drag session, so this is the only way to see a component drag in flight. |
| `dropComponent` | `at` | Lets go of the component picked on the Library shelf at a point, the way dropping its tile on the canvas does, through the same pasteboard the real drag writes. |
| `dragFile` | `file`, `at`, optional `space` `hold` `release` `leave` | Holds a file over a point WITHOUT letting go (path relative to the script or absolute). The log line says what answered: that it would place a copy, or that it refuses the file and the pointer shows the no-entry sign, which is the only way a walk can record a refusal, since letting go of a refused file does nothing to see. It names every destination the drag was offered to, innermost first, and the one that took it, so a walk can tell the picture's answer from the window's. With `"space": "window"` the point can be anywhere in the window, not just on the picture. `hold` names a picture taken while it is in the air. `release` lets go on the view that answered, so a step can prove a file the pointer promised actually lands rather than only that it was promised. `leave` does the opposite: it walks away from the drag without telling anything under it that it ended, which is what escape, a release outside the window and a target rebuilt under the pointer all look like from inside, and is how a walk proves a mark the panel put up clears itself rather than sticking. |
| `dropImage` | `file`, `at`, `hold` | Lets go of a file over the canvas at a point, the way one arrives from the Finder (path relative to the script or absolute). The picture lands where you let go, fitted to the frame under the pointer or to the canvas. `hold` names a picture taken while the file is still in the air, which is the only moment the landing outline exists. |
| `dropOnLibrary` | `file`, `hold`, `release` | Carries a file from the Finder onto the Library shelf through the section's own drop target and lets go unless `release` is false. A recording or a sound lands on the shelf and nowhere else. `hold` names a picture taken while it is in the air, the shelf's ring and all. Not yet watched under a lock. |
| `dropOnTimeline` | `track`, `seconds`, one of `file` or `tile`, optional `insert` `hold` `release` `says` `fromAnotherApp` | Carries a file from disk, or a tile off the Library shelf or out of the panel's Transitions group, onto a track at a moment through the timeline's own drop target, and lets go unless `release` is false. A file or a clip tile lands as a clip where the ghost says. A TRANSITION tile lands on the cut nearest that moment on that track, within 16 points on the lane, as one undo step: the lane draws a dashed band on the cut the length the transition will be, the bar over the tracks says which one and where (`says` reads it), and the log line lists every cut and what it now carries. `hold` names a picture taken while it is in the air. `track` may be `below` (the empty space under the last track) or `top` (the New track row the tracks make room for while a file is in the air). Fails if the strip's seconds on screen move more than 35% in one frame, from carrying the file over to settling after letting go (`TimelineZoomGlide`), and the note says what it showed before and after. `Scripts/playtest/transitions-group-walk.json` drops a transition tile. `fromAnotherApp: true` (a tile only) carries a History tile the way it arrives when ANOTHER Photonz began the drag (⇧⌘H opens the History of whichever copy holds the shortcut): nothing is remembered about the tile on this side, and the board holds SwiftUI's cache copy as its file link and the History file as its plain link, as a real drag between two copies did on 2026-11-13. The walk's board stands in for the drag pasteboard (`FileDrop.playtestPasteboard`), and with `fromAnotherApp` the step fails unless the drop was read as the History file itself. `a-history-tile-from-another-photonz-lands-walk.json` is the proof. |
| `importPicks` | `files` | The files the next File > Import Media… (or the Library plus's Import Media…) hands back, standing in for the Open panel a walk cannot click inside. Under a walk with no picks armed, Import shows no panel and imports nothing. Not yet watched under a lock. |
| `snapshot` | `name`, optional `window` | Renders the window's content offscreen to `<name>.png`. While a sheet is up the SHEET is what gets photographed, since that is what a person is looking at. When the probe holds Screen Recording it also writes `<name>-sc.png`, the window as the screen shows it; read that one for anything judged by color or weight (see below). `window` names another of the app's windows to photograph instead, by its title ("Capture History"), which is the only way to picture a floating panel. |
| `render` | `name` | Composites the document itself to `<name>.png`. |
| `agentTool` | `tool`, optional `arguments` | Calls an agent tool in the window the way the MCP channel does. `arguments` is a JSON object in a string, and `$picked` in it is the picked layer's id. A refusal fails the step; the answer goes in the walk's output. Survives a lock. |
| `expectPictureMoves` | optional `seconds` | Fails unless the canvas's own picture differs across that long (0.25 when left out), read from what it draws, not from the chrome. Put it in any walk that claims something plays. Survives a lock. |
| `expectLapSeam` | optional `within` (degrees, 1 when left out), optional `steady` | Fails unless every keyed turn on a picture whose lap repeats draws the same angle a millisecond either side of where the lap starts over. `steady` also fails a turn whose pace varies across the lap by more than a tenth (a spin). Reads the document's keys, so it survives a lock. |
| `writeSVG` | `name`, optional `background`, `frame`, `lacks`, `carries` | Writes the document out as `<name>.svg`, exactly as Export's SVG answer writes it (Next, `next-export-svg`). A save panel cannot be driven from a walk, so this is how a walk proves what LEAVES the app is a real vector file; the log line says how big the file is and names any layer that had to go out as an embedded picture. `background` is the sheet's Include the background checkbox: `drop` (the default) leaves the canvas the drawing was made on out, `keep` paints it in. `dropChosen` is the same box unticked on a frame somebody coloured. `frame` names a frame to write on its own, the way the sheet writes a frame picked in its Export menu. `lacks` and `carries` are CLAIMS about the file: a run of text it must not hold, and one it must, so a walk can fail on a rectangle behind an icon rather than print that there is none. |
| `writePicture` | `name`, `format`, optional `quality`, `scale`, `background`, `behind` | Writes the document out as a picture to `<name>.<ext>`, at the format, quality and scale Export would use, through the very encoder the sheet weighs with, and logs the byte count. `background` works as it does for `writeSVG`; a format that cannot hold transparency writes the canvas either way. `behind` is the CLAIM about the file that landed, read off its four corners: `empty` (every corner see-through) or `painted` (every corner solid). A corner that disagrees FAILS the walk, which is the only way to catch a white box round an icon: it is invisible in a screenshot of a white sheet. |
| `writeRecording` | `name`, optional `format` (`mp4`/`gif`/`heic`, default `mp4`), `quality` (`high`/`standard`/`small`, default `standard`), `seconds`, `within`, `width`, `height`, `copied` | Writes the OPEN RECORDING out to `<name>.<ext>` exactly as pressing Export… on its sheet and picking a place would (Next, `next-recording-export-sheet`), then opens the file that landed and reads it back: how long it runs, how big its picture is, what it weighs, and what the sheet said it would weigh. `seconds`, `width` and `height` are CLAIMS about that file, so a trim or a crop that never reached the disk fails the walk instead of being taken on the app's word. `copied` claims the fast path: an untouched recording going out as MP4 is a verbatim file copy, so `true` fails if the bytes differ from the recording's own and `false` fails if they do not. |
| `describe` | `stage`, optional `note` | Logs the editor's state under `stage`. |
| `clearClipboard` | | Empties the clipboard. A probe's clipboard is private: in a probe build the general pasteboard IS a named one (`PlaytestPrivateClipboard`, a swap at `+generalPasteboard` so AppKit's own ⌘C and ⌘V go there too), emptied at each launch. Nothing a walk copies reaches the person's clipboard or, through Universal Clipboard, their other Macs. Only `Scripts/clipboard-timing/run.sh`, which measures the real one on purpose, sets `PHOTONZ_PROBE_REAL_CLIPBOARD=1`. |
| `readClipboard` | `stage`, optional `behind`, `movie`, `svg`, `svgSameAs`, `svgAsText`, `textHas` | Logs the clipboard's types and text. `behind` claims the copied picture's corners (`empty` or `painted`). `svg: true` claims the copy carries the drawing as SVG (`public.svg-image`) with every place in whole units, `svg: false` that it carries none, and `svgSameAs: "<name>"` that it is byte for byte the file an earlier `writeSVG` step of that name wrote. `svgAsText: true` holds those SVG claims to the plain text slot instead, which is where Copy SVG puts the code, and `textHas: "<words>"` claims the plain text holds those words (a redline's spec list). `Scripts/playtest/copy-an-icon-as-svg-walk.json` and `copy-svg-into-a-code-editor-walk.json` read it. |
| `selectRow` | `row`, optional `modifiers` | Clicks a row in the layers list by the name it shows, the way a person picks a layer out of the list instead of off the picture. Modifiers read as they do under a pointer: shift ranges from the anchor row, command adds or removes. This is the only way to select a LOCKED layer, since a click on the picture falls straight through one. Fails with the list of rows that ARE there. |
| `setLensAmount` | `to` | Puts the PICKED lens's own slider on an exact number, in the unit its adjustment states (points for Blur and Pixelate), the way a finger that landed precisely would: live previews on the way, one undo step at the end. The `pullLensAmount` action takes it to the far end, which is enough for a walk that only wants the lens strong; a walk about a THRESHOLD needs one point under the line and one point over, and neither end of the slider is either of those. Fails when nothing is picked, or when the number is outside what that adjustment offers. |
| `expect` | one of `field` `menu` `control` `row` `tile`, plus `reads` or `present`, optional `in` | CLAIMS something about the right hand panel and fails the run when it is not so. Every other step proves a press happened; none of them proves the app answered, so a walk could place a copy and type into a knob that never arrived and still pass. Name one thing in the panel — a labelled field, a menu, something a `press` can land on, a layer row, a shelf tile — and say either the words it must be showing (`reads`) or whether it must be there at all (`present`). A field reads the text in its box, a menu reads the value it wears, and a control reads what it is saying right now ("Outline, off"); a row and a tile show their own names, so those two take `present` only. `present: false` earns its keep as much as `true` — a walk claims there is no way-back arrow beside a knob nobody has answered yet, then that there is one the moment a copy answers. The failure names what it found instead, and lists what IS on screen. `Scripts/playtest/component-whole-path-walk.json` is written this way from end to end. `in` narrows a CONTROL to the row it sits on, exactly as it does on a press: every effect in the list wears a Switch and so do Fill and Outline above them, so `{"control": "Switch", "in": "Blur", "reads": "Blur, off"}` is the only way to ask about the blur's tick rather than whichever tick comes first. |
| `expectPicked` | `layers` | CLAIMS which layers are PICKED right now, by name and in draw order, and fails the run when the app is holding anything else. `expect` asks the panel what it is showing; this asks what the app is holding, which is the thing a snapshot cannot photograph: a pick that has gone missing looks exactly like a row nobody highlighted. It is what proves an undo handed the picking back along with the drawing, and an empty list is as much of the point as a full one — `{"layers": []}` claims nothing is picked. `Scripts/playtest/undo-hands-back-the-pick-walk.json` is the walk that reads it. An optional `outline` claims the chrome too: `"drawn"` (a box is drawn), `"none"` (nothing on the canvas), or `"frame"` (a ring on the edge of the frame and no handles, which is how a clip pushed in past the frame is picked; `framing-a-zoom-keys-its-centre-walk`). |
| `expectShows` | `drawing` | CLAIMS which drawing every picked copy of a component is SHOWING, by the name the copy's own menu gives it ("Secondary · Large"), and fails naming what each copy shows instead. The panel cannot answer this: on a component asking two questions its rows read what a copy ASKED for, and a combination nobody drew shows the nearest drawing under those same rows, so "the copy moved onto the drawing once somebody drew it" is invisible to `expect`. `Scripts/playtest/variant-follows-and-goes-walk.json` is the walk that reads it. |
| `expectRecording` | any of `pieces` `picked` `keeps` `seconds` | CLAIMS what the recording in front of the walk is made of, and fails the run when it is not so. `pieces` is how many pieces it has been cut into, `picked` is which one is picked counted from 1 (`0` claims none is), `keeps` is how many of those pieces the live trim window still keeps, and `seconds` is how long that window is, within a twentieth of a second. At least one has to be claimed. Every video walk before this one was written as describe-and-snapshot, so a run on a Mac that could not photograph anything proved nothing at all, and three video features in a row shipped unseen (2026-09-14 to 2026-09-17). This is the step that fails: a Delete that quietly threw the trim window away, or a pick that went missing on the way into trim mode, both read as a green walk under a snapshot. The failure says what the recording actually reads. `Scripts/playtest/trim-keeps-the-piece-you-picked-walk.json` is the walk that reads it. `starts` claims where the start handle is sitting, to a thousandth of a second, which is tighter than `seconds` on purpose: a handle that caught on a cut is ON it, and landing a twentieth of a second away is the miss that claim exists to catch. `caught` claims whether a handle is standing on a cut at all (`true`) or is simply where the hand put it (`false`), which is what makes a magnet testable rather than a thing somebody looked at. `Scripts/playtest/trim-catches-on-a-cut-walk.json` reads both. **On a recording opened in the editor** (every recording in Next since 2026-09-26) the claims are read off the editor: `pieces` is the clip in hand's pieces, `picked` its picked piece, `seconds` what the trim keeps while one is running and how long the document runs otherwise, `starts` where the in handle stands in the clip's own seconds, and `playhead` the document's clock; `keeps` and `caught` were the old window's strip and fail the step there. |
| `expectStoredRecording` | any of `seconds` `original`, optional `within` | CLAIMS what the recording's FILE on disk says, which is the only thing that settles whether a save saved. The app is not asked: the media is opened with AVFoundation and measured, and the hidden original beside it is looked for by hand. `seconds` is how long the stored recording must now be (`within` how close, a third of a second by default), and `original` is whether the untouched original is preserved beside it, which is what makes the edit reversible. The whole of the 2026-09-18 report "I trim it, I save, nothing happens" comes down to this one reading. `Scripts/playtest/trim-save-send-walk.json` takes it four times over: 8.00s before the save, 4.00s after, 2.00s after a second trim, and 8.00s again after Revert to Original. |
| `expectToast` | `says` or `absent` | CLAIMS what the TOASTS in the bottom-right corner are saying, and fails the run when the corner does not say it. That corner is where the app reports work that outlives the window that asked for it: a capture landing, a clip reaching the clipboard, a recording being written. Each toast is its own borderless panel, so nothing that walks a window's views can see one, and before this a walk could watch a recording save correctly and have no way at all to ask whether the app ever SAID so. `says` matches a substring of any toast on screen, progress bars included, so a walk claims the promise rather than the punctuation; `absent: true` on its own claims an empty corner, and with `says` it claims that nothing there is saying that particular thing, which is how a walk proves a quick save never flashed a progress bar. A lock cannot stop it: it reads the app's own list of what it is saying, and no name is looked up. `Scripts/playtest/saving-a-recording-says-so-walk.json` reads it. A toast panel also carries the title `Toast`, so `{ "do": "snapshot", "window": "Toast" }` photographs one. |
| `expectCaption` | any of `aligned` `caret` `caretHeight` `outline` `look` | CLAIMS what the arrow caption field that is open right now is doing, and fails the run when it is not so. `aligned` is `left` or `centred`: how the draft is laid out across its bubble. `caret` is `centred` or `left`: where the insertion point is waiting, measured in from the bubble's left edge, with half a character of slack because a centred line straddles the middle. `caret` can also be `at the next letter`: the insertion point is within a point of where the committed chip draws the letter typed next (`CaptionMetrics.nextLetterX`: the end of the last line, the start of the words for an empty field, the words' start for a selected label on a re-edit), and never inside the chip's front marker (`CaptionMetrics.markerBox`). Until 2026-12-05 an empty field's hint and caret sat on a warning icon; `Scripts/playtest/caption-caret-clears-the-marker-walk.json` reads it on every marker, three chip styles and two zooms. `outline` is `hugs the bubble` (the blue selection outline is drawn round the bubble ON SCREEN, together with the arrow's own ink) or `none` (no outline at all, which is the right answer with a tool other than Select in hand). At least one of the three has to be named: a step that claims nothing passes whatever the app does. It exists because neither thing can be settled from a picture — the caret blinks and a walk's window is never active, so half the snapshots of a caret are of nothing, and the outline is a dashed line somebody has to eyeball against a bubble. Both went wrong at once on 2026-09-12 (Return left the caret at the bubble's left edge while the next letter landed in the middle; the outline kept the shape it had when the field opened) and `caption-two-lines-walk` had been photographing both for a week without noticing. `Scripts/playtest/caption-caret-outline-walk.json` is the walk that reads it. `look` is `matches the arrow`: the open bubble's picture is byte for byte the chip drawn afresh from the arrow as the document holds it NOW, and the words' colour, face and size and the bubble's size are the arrow's. Until 2026-11-21 the field copied the arrow's look once, when it opened, so a colour, chip style or size picked while typing showed only once it closed; `Scripts/playtest/caption-look-follows-the-arrow-walk.json` reads it after every change. |
| `expectPreview` | any of `on`, `at` with `shows`, `note`, `unchanged` | CLAIMS what Preview is doing (`ComponentPreview`). `on` says whether it is up; `at` is a document point and `shows` the look the canvas was last HANDED for the copy there, so it fails when the rules are right and the picture never changed; `note` is what the pill adds (`""` for nothing); `unchanged` holds the document against the one Preview began on, and Undo too once Preview has ended, since Undo reads off while it is up. It says nothing about the window around the page: a walk claiming the chrome folded says so with `expect`, `control` `"Preview pill"` and `"Layers section"`, before and after going in. Without those, on 2026-11-06 a walk stayed green over a window that had kept its panel and tool bar. Survives a lock. |
| `expectMeasures` | `count` | CLAIMS how many measurements are on the canvas right now, and fails the run when it is any other number. A walk that draws a caliper and photographs the canvas proves the gesture happened, not that anything landed: `distance-lands-on-release.json` ran green for days while every stage measured nothing, because no step ever asked (2026-09-08). The failure names what a half-placed caliper is still waiting for ("the caliper is both feet are down, waiting for a click to park the number"), so a walk that stops one click short reads as a walk that stopped one click short. `{"count": 0}` claims nothing has landed, which is how a walk proves that two clicks are NOT enough. `Scripts/playtest/distance-three-clicks.json` is the walk that reads it. Optional `reads` (`["32 px", ...]`) claims what each one reads and `inks` (`["#FF3B30", ...]`) the colour each caliper is drawn in, one per measurement in the order they landed (calipers inside a Size group included); `measurements-named-for-their-mode-walk` recolours a caliper of each mode and reads it back. |
| `expectCorners` | `radius`, `rounded`, `corner`, `layer`, `within` | CLAIMS how round a path's sharp corners are DRAWN, asked of the document: `radius` is what every corner comes out at (within `within`, default 0.5), `rounded` how many are rounded at all, and `corner` narrows the radius claim to one corner (how a walk proves ⌥ rounded only the one it pulled). A rounded path keeps exactly the points it had, so `expectPath` cannot see a corner knob do anything. `Scripts/playtest/round-a-path-s-corners-walk.json` reads it. |
| `expectTilt` | `atLeast` or `flat`, optional `layer` | CLAIMS how tilted a layer is DRAWN at the playhead, asked of the document: the longer of each pair of opposite edges of the quad the camera sees it as, over the shorter (`PhotonzDocument.drawnTilt`). `atLeast` claims it is turned at least that much (1.1 is a near edge a tenth taller than its far one); `flat: true` claims it faces the camera (a layer only pushed straight back reads 1). `layer` names it; left off it is the picked layer. A picture cannot say a swing between two keys is still turned half way through, and a panel number cannot say the picture follows it. `Scripts/playtest/tilt-keys-like-a-move-walk.json` reads it. |
| `expectCallout` | any of `keepsShape` `magnification` `unstretched` `band`, optional `layer` `within` (0.5) | CLAIMS how a zoom callout's magnified box sits against its source, asked of the document; left off `layer` it is the picked layer. `keepsShape: true` claims the box is the source's shape to `within` percent; `magnification` claims box width over source width to a hundredth; `unstretched: true` draws the source blown up by ONE number on both axes, centred on the box, and compares it with the middle of the box as rendered, failing when they differ by more than 4 out of 255 on average (an honest picture reads about 1, a stretched one read 11 on a mostly flat screenshot). The log line gives both shapes, how far apart they are and the pixel distance. The user found a callout box resizing into any shape and stretching its picture on 2026-10-13; `Scripts/playtest/a-zoom-callout-keeps-its-shape-walk.json` reads it. `band` (0 to 1) claims the tint between the two leader lines: the callout's Fill opacity is that number, and a pixel in the middle of the band, as RENDERED, is the picture under it (the same render with the band off) blended with the line colour by that much, within 4 out of 255 per channel; `band: 0` claims the picture there is untouched. The log line gives the point, both colours and the expected blend. `Scripts/playtest/a-zoom-callout-band-walk.json` reads it. |
| `expectSizeMeasure` | any of `count` `name` `boxOpacity` `boxInSizeInk` `at`, optional `within` (0.5) | CLAIMS what the newest Size measurement is, asked of the document: ONE group holding a Box, a Width and a Height, in that order and nothing else, which it always checks. `count` claims how many Size groups the document holds (`0` claims none); `name` the group's name ("Size 274 × 62"); `boxOpacity` the Box's Opacity, 0 to 1; `boxInSizeInk: true` that the Box is filled in its calipers' ink; `at` where the Box's top left sits, in document points. The user asked on 2026-10-13 for a size to be one group with a faint red box; `Scripts/playtest/a-size-measurement-is-one-group-walk.json` reads it. |
| `expectGrips` | `mode` (`size`, `reshape` or `space`), `tag`, `count`, `dots` | CLAIMS the reworked selection (`next-transform-modes`): the chip's mode, what the tag under the frame says at rest, how many grips are drawn, and which chip buttons wear the dot of a mode with something to reset (`dots`, exactly those modes, `[]` for none), read with the pointer moved off to a bare corner first. One has to be said. A `rightClick` whose `on` is `grip:` and a grip's name (`grip:chip-size`) right clicks that grip where it is drawn, which is how a walk opens the chip's reset menu (`reset-each-transform-mode-walk.json`). `Scripts/playtest/selection-grips-walk.json` reads it. |
| `expectReshape` | `corners` (four `[x, y]`, top left first) or `none: true`, optional `within` (1), optional `layer` | CLAIMS how a layer's picture is skewed or distorted, asked of the document: its four reshaped corners in canvas points before any turn (`LayerReshape.corners(of:)`), each within `within` points, or that it is not reshaped. `layer` names it; left off it is the picked layer. `Scripts/playtest/skew-and-distort-walk.json` reads it. |
| `grip` | `grip` (`topLeft` ... `bottomLeft`, `top` ... `left`, `knob`, `depth`, `chip-size`, `chip-reshape`, `chip-space`, `perspective`), optional `by` [x, y], `steps`, `modifiers`, `clicks` (1 or 2), `readout`, `hold` | Takes one of the reworked selection's grips where it is drawn, as a hand does: rests the pointer on it, claims a press there takes it, presses (twice for `clicks: 2`) and with `by` drags it that far in view points. `readout` is what the pill under the drag must say with the button down. `hold` names a picture taken with the button still down, before the release: the only moment the dashed lines to the vanishing point exist (`perspective-pill-walk.json`). `perspective` is the pill beside the chip in 3D: a click opens its popover, a sideways drag scrubs the camera's perspective. Survives a lock. |
| `expectCamera` | `perspective`, optional `within` (degrees, 0.5) | CLAIMS the camera's perspective (its angle of view) at the playhead, asked of the document: what the perspective pill, its popover and the Info popover's Perspective presets and slider change. Survives a lock. |
| `hoverGrips` | `name`, optional `minArea` | Rests the pointer on every grip of the picked layer in turn: claims it alone lights, a press there takes it and the tag says what it does; measures each grip's own target in square points (`minArea` the least allowed) and photographs each as `<name>-<n>-<grip>`. |
| `expectSpaceHandles` | `arcs` and/or `depth` (true or false) | CLAIMS which 3D handles the picked layer wears on the canvas, read after the pointer is moved off to a bare corner of the canvas, so nothing a hover brings out counts: `arcs` the two on the turn knob, `depth` the arrow off the pivot. The user took the arcs for gone on 2026-10-13, when they came out only while the pointer rested on the knob. `Scripts/playtest/3d-grippers-on-a-picked-layer-walk.json` reads it. |
| `expectTransformBar` | `present`, optional `withinFrames` (1), `fields`, `live` | CLAIMS the transform values popover the tool bar's Info button opens (`TransformBar`, `TransformValuesPopover`): whether it is open, and that it opened or closed within `withinFrames` screen refreshes of the editor asking (counted with a display link). While it is open it must sit inside the canvas less 12 points, no lower than the top of the tool bar or the tool settings over it, and cover none of the picked layer's handles, knob, 3D arcs or depth arrow (`TransformBar.handleKeepOut`). `fields` is the list of row names in order; `live` the rows outlined while the hand changes them. `side` is refused: the values no longer sit beside the layer. |
| `expectFeet` | `start`, `end`, `reads`, `layer`, `within` | CLAIMS where a measurement's two ends are right now, in the same document coordinates the walk's own clicks are written in, and what the measurement reads. A picture cannot settle this: a foot is a dot a few points across, and "the end went six points right" and "the end went two points left" are the same screenshot to anything but a pixel count. That is exactly the bug it was written for, where a foot grabbed off its dot jumped under the pointer and travelled the opposite way from the hand (`Scripts/playtest/caliper-foot-keeps-its-grip-walk.json`). Either end can be claimed on its own, `within` is document points of slack (half a point by default, because a drag is synthesized as a run of moves), and `layer` picks one when several measurements are on the canvas. |
| `expectInk` | `at`, `thickness`, optional `within` | CLAIMS how thick the ink is through the document point `at`, read off the document rendered at 1x and counted straight up and down from that point: `thickness` pixels, give or take `within` (1 unless said otherwise). The panel number and the model can both be right while the picture is wrong: on 2026-10-19 a line pulled to 26 read 26 everywhere and was still drawn 4 pixels thick, cut down to the box it was drawn in. The failure says what the picture holds instead ("the ink through (760, 420) is 4px thick, in #FF3B30, where it should be 26px"). `Scripts/playtest/outline-width-walk.json` and `line-thickness-typed-walk.json` read it. |
| `expectChipContrast` | optional `min` | CLAIMS the words on every captioned arrow's chip stand off the plate behind them at `min`:1 or better (WCAG, 4.5 unless said), read off the document rendered at 1x by `ChipContrastReader` (PhotonzRender): the plate at two points of the chip's trailing padding, the words as the pixel in their band furthest from it. Passing says each chip ("Glass in #3A2E8F: words #FFFFFF on #2E2573, 7.44:1"). `Scripts/playtest/any-colour-chip-reads-walk.json` reads it. |
| `expectNamesClearOfWords` | none | CLAIMS no name chip the canvas draws over a component drawing prints over the picture's own words (a sheet's header naming the state): a chip that would is left off at rest and is up only while its drawing is pointed at or picked. Passing counts the chips at rest and the word boxes. `Scripts/playtest/component-sheet-chips-clear-walk.json` reads it. |
| `expectRegion` | one of `reads` `present` | CLAIMS where the marquee is right now, and fails the run when it is somewhere else or gone. `reads` is the outline's box spelled exactly as a `describe` line spells it, `"400,300 200x100"`; `present` claims only whether there is an outline at all, and `"present": false` is the half that earns its keep. It exists because the ants are four dashed lines in a picture and the region a `describe` writes into the log was never read back by anything: a marquee thrown away by a stray tool key sat in `undo-puts-back-the-marquee-walk` for a week with nobody noticing (2026-09-08). The failure says what it found instead ("the marquee reads 405,300 200x100, not the 400,300 200x100 claimed"). `Scripts/playtest/marquee-survives-a-tool-swap-walk.json` is the walk that reads it. |
| `measureColor` | `name`, optional `against` `warmerBy` `same` | The canvas's mean colour now (each channel over the whole frame, laid over black, nought to 255), the playhead held still and the picture let settle, remembered under `name` and written to `<name>.json` (`FrameColor`). With `against` naming an earlier reading: `warmerBy` fails the step unless red over blue rose by at least that much over it, and `same: true` fails it unless the two pictures are identical pixel for pixel. How a colour grade is judged: `Scripts/playtest/color-grade-warms-a-clip-walk.json` reads the sample recording untouched, warmed to the end of Temperature, and with every value back at its middle. |
| `expectCue` | `says` | CLAIMS what the canvas says a press at the pointer would take hold of, right now, and fails the run when it says anything else. One of `none`, `grab`, `rotate`, `name-grab`, `drag-copy`, `screen-sweep`, `screen-move`, `screen-copy`, or `resize-<axis>` (`up-down`, `left-right`, `up-left-down-right`, `up-right-down-left`); a name outside that list is refused when the walk is read rather than passing against nothing. Put it after a `move` step: it reads the app's own answer for the point the walk moved to, which is exact and repeatable, where the real OS cursor in the log is somewhere else on the screen entirely and is corroboration only. It exists because the pointer is the ONLY invitation canvas chrome has — a crosshair a few points across sitting on a corner square looks like the corner square until the cursor says otherwise — and because that answer and the press have to agree; when they drifted apart over a path's points nothing could say so (`docs/design/canvas-hit-order.md`). `Scripts/playtest/motion-pivot-in-a-corner-walk.json` is the walk that reads it. |
| `expectClickReaches` | `at`, optional `space` and `what` | CLAIMS who a REAL click at a point would go to: the picture (`"what": "canvas"`, and that is what it claims when the field is left off) or something the app floats over it (`"what": "chrome"`). It fails naming the view that took the click. A walk's own `click` step cannot answer this and never could: the press is handed to the canvas view itself, so it lands whether or not anything is covering the spot. This one goes to the WINDOW and is hit tested exactly as AppKit does it for a pointer, so what comes back is what a hand would get. It exists because the notice pill under the canvas took every click across its whole capsule for six seconds after each separation, and no walk in the set could see it (2026-09-17). Use it on any chrome that floats over the picture: the words of a pill reach the canvas, its button does not. `Scripts/playtest/a-notice-lets-a-click-through-walk.json` is the walk that reads it. |
| `expectChrome` | optional `within` | CLAIMS that the points and levers drawn on the picked path stayed ON the shape the canvas was drawing, for every frame of the drag that just ran, and fails the run naming how far off they got. This is the one claim that can only be made while the button is down: on 2026-09-14 a lever drag bent the shape under a set of points that never moved until the release, and the document, the render and the picture taken after the drag were all correct. The app takes its own reading on every frame of a path drag and keeps the worst of it, so the step is a walk asking for that number. `within` is a distance on screen in points, so the same claim holds at every zoom; left off it is 1, which means on the shape rather than near it. Put it straight after the `drag` step it is about. `Scripts/playtest/path-chrome-follows-walk.json` is the walk that reads it. |
| `expectPenMarks` | `marks` | CLAIMS the mark the Pen is drawing on every point of the path it is laying down, first placed first: `square` for a hard corner, `round` for a smooth bend, `roundedSquare` for a point curved on one side only. They are the marks reshaping draws (`PathAnchorMark`), so this is a walk saying a point reads as what it is while it is still being drawn. While the button is down the point being placed is in the list as it would land, so a step between a `press` and its release can watch a corner turn into a bend. `Scripts/playtest/pen-points-say-their-kind-walk.json` is the walk that reads it. |
| `expectSharp` | optional `absent`, `within` | CLAIMS that the canvas is showing the part of the document you can see DRAWN AT THE SIZE IT IS SHOWN AT, rather than one document-sized picture blown up. Zoomed past 1:1 the canvas lays a sharp copy over the stretched composite (`refreshCrispTile`); without it, a circle on a 24 point icon frame at 3200% is 1-document-pixel blocks with a stepped fringe, which is exactly what a shape nudged with the pointer used to turn into and stay as until the zoom next changed. A picture alone cannot settle it and nor can a plain `wait`: the sharp copy is asked for about a tenth of a second after whatever changed, so this waits up to `within` seconds (3 unless said otherwise) for it and fails naming what the canvas has instead. `absent: true` is the other claim, for at or below 1:1 where a second copy would buy nothing. `matchesWhole` (a percent) also claims the sharp copy SHOWS what the picture does: it is brought down to the document's own size and compared with the same view of the whole picture drawn from scratch, and more than that share of its pixels differing fails the step, writing both as `-sharp.png` and `-whole.png`. A solid too big for the model renderer at the zoom's pixels used to be missing from the sharp copy alone, so it vanished the moment a zoom settled while every other check passed (`a-solid-stays-drawn-at-every-zoom-walk.json`). `Scripts/playtest/nudge-stays-sharp-walk.json` is the walk that reads it. |
| `expectTransitionPlaysAsExported` | `name`, optional `transition` (default 1, counted from the start) `lead` (seconds before it, default 0.5; 0 starts on its first frame) `rate` (a speed on the menu, default 1) `scrub` (reach it by a hand dragging the playhead from three seconds back, then Space 0.4s after letting go) `tolerance` (0 to 255, default 8) | CLAIMS a transition plays in the editor the way the export draws it. Plays through the transition and keeps every picture the canvas is handed while it runs, then draws the export's picture of each of those moments (reading each clip front to back, as an MP4 is written) and compares. Fails when a picture's mean difference from the export's is over `tolerance`, when the brightness between two pictures in a row jumps by more than the export's does plus `tolerance`, or when more than two pictures were drawn from a frame more than one grid frame away from the one their moment shows (`PlaybackKeepsUp`): a stale picture can sit close to the export on a recording where little moves. Each failure names the picture and, for every frame its moment shows, the frame drawn instead and whether it was in hand. Writes `<name>-sheet.png` (canvas left, export right, failures boxed in red), `<name>-pair-NNN.png` for a reel, and `<name>-looks.json`. `Scripts/playtest/a-cross-fade-plays-as-exported-walk.json` reads it on a dissolve inside one full-screen recording and one between two clips (`a-cross-fade-plays-smoothly-in-the-editor-the-wa`). |
| `expectWordsSteady` | `name`, `from`, `to` (seconds), optional `within` (pixels, default 0.1) | Plays light words on black over the stretch and follows every letter, in the pictures the canvas is handed and in the export's frames: no letter may slip against the rest by more than `within`, and the words may never step backwards (`LetterSteadiness`). The letters must not touch. Leaves the export's frames and `<name>-steady.json`. Runs under a lock. |
| `expectJumpWhilePlaying` | `name`, `to` (seconds), optional `from` (where playing starts, default 2) `playFor` (seconds played before the jump, default 1) `rate` (a speed on the menu, default 1) `how` (`click` on the timeline, the default, or `drag` the playhead there while it plays) `watch` (seconds kept after, default 1) `tolerance` (0 to 255, default 8) `longestHold` (seconds, default 0.5) | CLAIMS that moving the playhead while a video plays shows the new place and plays on from it with no frame from anywhere else in between. Plays, moves the playhead the way a person does, and keeps EVERY picture the canvas is handed after, with the frame each clip on screen was drawn from, then draws the export's picture of each moment and reads them (`JumpPlayReading`). Fails when the picture goes back in time once the new place is on screen or after it had gone forwards (A-B-A), when a picture after that shows a frame from ahead of its moment or falls behind beyond `PlaybackKeepsUp`, when it differs from the export's by more than `tolerance`, or when the picture from before the jump is held longer than `longestHold` on the wall clock. Writes `<name>-sheet.png` (canvas left, export right), `<name>-pair-NNN.png` for a reel, and `<name>-looks.json` (each picture: moment, wall time, frame drawn for frame wanted, the way the playhead was going and the read-ahead passes). `Scripts/playtest/jumping-back-while-playing-walk.json` reads it on a long-GOP recording, a cut, a dissolve and a full-screen Retina recording (`jumping-back-while-a-video-plays-never-flickers`). |
| `expectPlaybackNeverBlank` | `name`, optional `seconds` (default 3) `moments` (default 20) | CLAIMS that playing the document never draws an empty clip. Goes to the start, plays, and looks at the picture the canvas was handed `moments` times over `seconds`, writing each look at a quarter size to `<name>-<n>.png` once the playing stops (encoding a full-size PNG mid-play would stall the clock being watched). Fails when the area of the clips ON at that moment is more than 90% see-through in any look (an edited document plays a piece of one recording, then another clip, so it follows whichever is on; a look that falls in a gap with no clip on is black by design, counted and said, never failed), and says how many looks caught a frame still being read, which ones, and how far back the held frame was. Since 2026-10-07 that lateness FAILS too, past a small allowance for a busy machine (`PlaybackKeepsUp`: more than 2 late looks, or any look more than 2 frames behind): a held frame is not a blank one, but it is a picture that sticks and jumps. A snapshot or two cannot see a frame that is empty for 33ms, which is how a full-screen recording flickered while every walk that played one passed. `Scripts/playtest/playing-a-recording-never-blinks-walk.json` reads it on one full-screen recording, and `Scripts/playtest/an-editing-session-walk.json` reads it across a whole edit, cuts, a dissolve and a second clip included. |
| `filmThumb` | `name`, `rail`, one of `key` (with `modifiers`) or `press` (with `in`), optional `pad` `seconds` (default 0.7) `inside` | FILMS the window while a segmented control's thumb moves: every frame the window server draws, read column by column through the rail for where the lighter glass is. `rail` names the controls whose boxes, joined, are the rail (`["View Mode", "Edit Mode"]`, or a panel picker's first and last segment with `"pad": 2`). The room the thumb may use is where it rests in the first and last frames, because the rail clips what it holds: a flung thumb shows as glass pressed over the padding, or as no glass on the rail at all. `inside: true` fails on either. Writes each frame to `<name>-<n>-sc.png`, all of them stacked to `<name>-strip-sc.png`, and the readings to `<name>.json`. Needs the Screen Recording grant. The user saw View | Edit fling its thumb onto the panel toggle on 2026-09-29 while every walk that pressed it was green; `Scripts/playtest/segmented-thumb-film-walk.json` reads it. |
| `filmHover` | `name`, `control`, optional `seconds` (default 1, 0.2 to 3) `sweeps` | FILMS a control at the display's own rate while the pointer is moved onto it (as `move` does), then reads whether a band of light crossed it (`SheenSweep`): each frame against the lighter of its first frame (at rest, before the pointer arrives) and its last (the hover settled), so the hover's own colour change, a cross fade between the two, never reads as a band. A sweep is a band seen in three or more frames, carried at least 40% of the width, from the leading half to the trailing half. `sweeps: true` fails when none crossed, `false` when one did. Writes each frame to `<name>-<n>-sc.png`, all of them stacked to `<name>-strip-sc.png`, and the readings to `<name>.json`. Needs the Screen Recording grant. The user saw the Ask button's sheen play on the first hover only on 2026-10-24, after a snapshot (which lands after the 0.66s sweep) had passed it; `Scripts/playtest/ask-sheen-every-hover-walk.json` reads it. |
| `filmWindow` | `name`, one of `key` (with `modifiers`) or `press` (with `in`, a panel control pressed by its face as `press` does), optional `seconds` (default 0.8, at most 7: three laps of a two second loop) `withinMS` `longestStillUnderMS` | Presses the key and FILMS the editor window below its title bar (the View \| Edit control there animates without the app, so it is left out) at the display's own rate, then reads when the window drew each new picture: how long after the key the first came, how many came, and the longest it sat still between two. `withinMS` reads only that long after the key, so the editor arriving onto a window that has stopped is not counted as the slide; `longestStillUnderMS` fails the step when the window sat still that long or longer. Writes each frame (half a point to the pixel) to `<name>-<n>-sc.png` and the readings to `<name>.json`. Needs the Screen Recording grant. The main thread's busy time does not say this: on 2026-09-30 the slides into and out of Edit kept it about equally busy while one drew a picture every 8ms and the other every 90. `Scripts/playtest/view-to-edit-on-a-long-recording-walk.json` reads it. |
| `filmStart` | `name`, optional `fps` (30 or 60, default 60) `scale` (pixels a point, 1 to 3; default the display's own, 2 on Retina) `region` ([x, y, width, height] in window points from the top left) `chrome` (default true; false leaves the title bar out) `pointer` (default true) | Rolls a camera on the editor's window, AS THE SCREEN SHOWS IT, through ScreenCaptureKit's capture of that one window, so it films behind the person's own windows, and keeps rolling across every step until the `filmStop` that names it. Frames go straight into `<name>.mp4` (H.264) at the take's own rate, the window's latest picture each frame, so nothing piles up in memory and a minute of footage costs a minute. The window is kept SHOWN for the take (a window at alpha 0 films as nothing); give the walk `"setup": {"shown": true}` too so it is shown from the start. The walk's events never move the real cursor, so `pointer` draws the Mac's own arrow into the footage where the walk's pointer is, with a soft spot while the button is down and a ring that opens and fades on each press. While a take rolls every pointer step travels at a hand's pace (see `seconds` below) and keys go in at a typing rhythm. One take rolls at a time; a walk can hold several in turn. A take still rolling when the walk ends, failed or not, is written out all the same. Needs the Screen Recording grant. `Scripts/playtest/modeler-day-footage-walk.json` is the walk that proves it; `Scripts/playtest/reels/` holds the filmed shot walks a reel was cut from. |
| `filmStop` | optional `name` (the take rolling) | Stops the take, finishes `<name>.mp4` and checks its frames (`FootageCheck`): the step FAILS when the take went more than 100ms without a frame, or holds a blank frame (one flat colour) or a half drawn one (flat on one half where the frames either side are not). The reading goes to `<name>-footage.json`. |
| `expectWaveform` | `clip`, optional `within` (default 1) | CLAIMS that the named clip's bar on the timeline is DRAWING the shape of its sound, waiting up to `within` seconds for it, and fails saying whether the shape had been read at all. It asks the bar what it last drew, not whether the app has read the file, because that was the bug: a recording added at the playhead had its sound read within a moment and still drew a flat line, since nothing told its bar the shape had landed (2026-09-26). A picture of a flat line looks like a quiet clip. `Scripts/playtest/tutorial-add-a-second-clip-walk.json` (Library, Add at Playhead) and `Scripts/playtest/second-clip-on-the-timeline-walk.json` (dropped from the Finder) read it. |
| `expectClipPictures` | `clip`, optional `absent`, optional `within` (default 3) | CLAIMS that the named recording's clip shows pictures of what is in it along its bar on the timeline: every strip on screen drawn in full and every picture it asks for read, waiting up to `within` seconds. With `absent` it claims the clip is its plain coloured bar, which is what it is at Fit. It asks the strips what they are drawing (`DrawnFilmstrips`), not whether frames were decoded somewhere. `Scripts/playtest/clip-pictures-when-zoomed-in-walk.json` reads it. |
| `expectSpeedCurve` | `clip`, optional `bands` `within` (1) | CLAIMS what a clip's speed curve (`SpeedCurveLane`) put down, read off an offscreen picture of the window where the lane says it drew (`DrawnSpeedCurves`): every band the stops make that is at least six points wide carries the mock's legend swatch along the plot's floor (Slow-mo `#12c2e9`, Normal `#9a5cff`, Fast `#ff5d8f`), a freeze both stripes of its amber hatching (`#febc2e`, `#c98f18`), each band named in `bands` (`slow`, `normal`, `fast`, `freeze`) is among them, and the dashed 1x line is within `within` points of where the scale puts 1x. A short timeline shows the clip or its curve, so the step first scrolls the tracks the least that brings the bands and the 1x line into sight, and says so. A plain line, or one colour for every band, fails it. The log line gives every band's stretch and the colour read there. `Scripts/playtest/the-speed-curve-shows-under-a-clip-walk.json` reads it. |
| `expectExpandedCut` | `runsPast` `startsEarly` `hold` (seconds), `both` (the overlap's label), `within` (1); or `closed: true` | CLAIMS what the open cut's two rows (`ExpandedCutRows`, Clip ▸ Expand the Cut ⌥E) drew, measured off an offscreen picture of the window against the ruler: where A's ink stops past the cut and where B's starts before it (or after a hold on black), each within `within` points; that the frames between are hatched and the bars either side are not; and the label over the overlap word for word. It refuses an edge the playhead stands on, since its line is ink too. `closed` claims no rows under any track. `Scripts/playtest/a-cut-opens-into-its-two-clips-walk.json` reads it. |
| `expectLayers` | `count`, or `atLeast` and `atMost` | CLAIMS how many layers the document holds right now, counting the ones inside groups, and fails the run when it holds any other number. The panel cannot answer this: a command that makes a hundred and forty layers renders the dozen rows you can see and keeps the rest until you scroll, so an `expect` asking for "Text 100" is told it is not there when it is (2026-09-13). A range is usually what is worth claiming - `{"atLeast": 100, "atMost": 151}` says a lot came out AND the list did not become a wall, which is both halves of what a limit promises. `Scripts/playtest/separate-whole-screenshot-walk.json` is the walk that reads it. |
| `expectBox` | `layer`, `at`, `size`, `corner`, `onScreen`, `reachable`, `within` | CLAIMS where a named layer's box is right now, in the two spaces that matter. `at` and `size` are the box its own Position and Size panel shows, in the document coordinates a walk's clicks are written in; `corner` (`topLeft`, `topRight`, `bottomRight`, `bottomLeft`) with `onScreen` is one corner where a PERSON sees it, after the layer's own turn and every card's above it. Both exist for pieces inside a card that has been turned, where a picture settles nothing: a drag that followed the hand and one that went off at an angle to it look much the same in a snapshot, and a resize that swung the far corner looks exactly like one that held it. `within` is document points of slack, two by default. `Scripts/playtest/turned-piece-walk.json` is the walk that reads it. `"reachable": true` is the third claim and the plainest: the layer's whole box is inside the canvas, so the camera can be scrolled to look at it. A layer past the canvas edge is painted by nothing and reached by nothing — it shows in the layers list and nowhere else — and a picture cannot tell that apart from a layer that is merely off view right now. It only ever claims true; a walk asking for a layer to be out of reach is a walk asking for the bug to stay. `Scripts/playtest/frame-second-screen-walk.json` is the walk that reads it. |
| `expectField` | any of `onScreen` `degrees`, plus `within` | CLAIMS where the inline typing field that is open right now sits and how far it leans. `onScreen` is the [x, y] its top left corner must be at, in the document coordinates a walk's clicks are already written in, and AFTER every turn: the corner a person sees. `degrees` is how far it leans, clockwise, which is zero for everything that is not on a slant. `within` is the slack, two by default, in points for the corner and degrees for the lean. At least one of the two has to be named. It exists because a picture settles neither: the field is a thin blue outline standing in for the words underneath it, so on a card turned twenty degrees a field sitting on the label and a field sitting sixty points away both read as "a box near the label", and that is exactly what was wrong — the field opened at the spot the words would take if the card were straight, upright over slanted words. `Scripts/playtest/turned-words-walk.json` is the walk that reads it. |
| `expectSectionFits` | `section` | CLAIMS that a section of the right hand panel has room to draw everything down to and including its first OPEN entry, whole, and fails the run when the panel has cut a control across the middle. Named the way the dock names it: `{"section": "Effects"}`. The dock shortens a list when the panel holds more than the window is tall, and a list of small panes cuts badly: on 2026-09-08 a Border opened in a full dock and lost the bottom half of its Width slider. The check reads the RAW pane measurements rather than the floor the panel worked out from them, so a floor that stopped being applied lowers no bar; the failure says by how many points it came up short. A section the dock never shortens passes and says so. `Scripts/playtest/effects-fit-one-open-walk.json` is the walk that reads it. |
| `expectPaneGap` | `atMost` (points, default 0.5) | CLAIMS there is no empty panel between the last section of the pick's part and the pane of lists under it: the pane's top sits no more than `atMost` below where those sections end, past the padding and the grip's hairline. A part that scrolls because it holds more than it has passes (the gap is below zero). Fails naming the gap in points, and when there is no pane at all. The user, 2026-10-18: a recording with every section folded left 310 points of empty panel above the Library. `describe` prints the same numbers as `dockListsPane` and `dockPaneGap`. `Scripts/playtest/lists-pane-fills-the-room-walk.json` is the walk that reads it. |
| `expectSections` | `leading`, `layers`, `absent`, `lists` | CLAIMS that the right hand panel's sections, top to bottom and with Layers and the pane of lists aside, START with these titles in this order, and fails listing the order the dock really has. It is how a walk reads back the rule about what a layer in a document with time leads with (`TimePanelOrder`): a clip's Time, Sound, Animating; a title's Time, Text, Animating; a sound's Sound. `Scripts/playtest/video-panel-order-walk.json` is the walk that reads it. `absent` names sections that must NOT be in the dock. Every claim, whatever it names, also fails when a tool's settings section (Measure Tool, Magic Wand, Crop...) is showing with a different tool in hand (`PanelToolSettings`); `Scripts/playtest/panel-shows-what-is-picked-walk.json` reads it in every state. `lists` names exactly the sections in the pane at the bottom of the panel, in order (`PanelListsPane`); `[]` says there is no pane. The line over that pane is a `dragHandle` area called `Lists`, and a positive `by` pulls it UP, growing the pane. |
| `expectInView` | `field`, optional `whole` or `out` | CLAIMS that one named thing in the right hand panel is really on screen — all of it, or as much of it as there is room for, starting at its top — and fails the run saying how much is cut off. Two edges can hide something and a walk has to answer for both: the window, and whatever is scrolling it. An effect opened at the foot of a squeezed Effects list is inside the window and still invisible, because the list's own scroller ends above it, which is exactly what happened on 2026-09-08: you pressed a chevron and the settings appeared somewhere you could not see. Nothing may be cut off the TOP, ever, and something may only be cut off the bottom when it is taller than the room it is in — a shadow with 255pt of settings in a list drawn 153pt tall can never be shown whole, and the right answer is its heading at the top with its settings running down from there. Name it the way `panel` lists it: `{"field": "Shadow"}`. `"whole": true` takes the allowance away and demands the ROOM as well, which is the claim to make about a pane the dock promised to keep room for: on 2026-09-09 opening the second of two effects showed 175 points of its 277 and the plain step passed, because 175 was all the room the panel had kept. `Scripts/playtest/effects-open-into-view-walk.json` and `effects-room-for-the-one-you-opened-walk.json` are the walks that read it. `"out": true` claims the opposite: the thing is in the panel and none of it is on screen. A lazy list keeps building rows it has scrolled past, so `expect` with `present: false` no longer means a person cannot see a row; `find-what-stayed-a-picture-walk` reads it. |
| `expectApart` | `controls`, optional `gap` (4), optional `whole` | CLAIMS that the named controls stand at least `gap` points apart side to side, measured off their boxes in the window, and fails naming the pair that comes closer (or overlaps). The log line prints every box and every gap, so "nothing overlaps" is numbers, not a picture of two buttons a point apart. `whole` names controls whose words must not be shortened; a control says it is by putting "shortened" in its detail, as a track header's name does. Survives a lock. Built for the track headers (`track-column-resizes-walk`). |
| `expectTitleBarClear` | optional `gap` (1) | CLAIMS that the right hand panel draws nothing under the title bar's own controls (Ask, Preview, View \| Edit, the panel toggle): every control in the panel's column, cut to what its scrollers show and to the panel's top edge (`PanelTopEdgeProbe`, the frame of each scroller wearing `PanelTopEdge`), stays at least `gap` points clear of every one of their boxes. A row scrolled up past the edge is masked away and does not count; a row that is drawn does. Fails naming each control that meets one, with both boxes, and the log line prints the title bar's boxes and where the panel's top is. Survives a lock. `panel-stays-under-the-title-bar-walk` (a video), `picture-panel-stays-under-the-title-bar-walk` and `ask-adds-a-title-page-walk` read it. |
| `expectOneUnit` | nothing | CLAIMS that every readout in the right hand panel spells the unit the same way, and fails naming the row that does not. The panel measures ONE space — where a layer sits, how wide it is, how round its corners are, how thick its outline is, how far apart the grid's lines are, how big its type is — so it says one word for it, and that word is `px`. It did not always: on 2026-09-08 a capture caught Corner Radius reading "18 pt" and a border "4 pt" two rows above Position and Size saying "px from the top left", and a person redlining a screenshot had to work out which of two units their number was in. The step takes no arguments ON PURPOSE: it asks the panel what it is showing rather than making a walk list the rows it knows about, so a row added next month is checked the day it arrives, and it fails if the panel is showing no length at all rather than passing an empty check. Slider numbers are SwiftUI `Text` and publish nothing to accessibility, so they are read through the invisible markers `panelReadout` plants (`PanelReadoutProbe.swift`), the same trick `panelHelp` uses for tooltips: a readout added without that modifier is invisible here. `Scripts/playtest/one-unit-word-walk.json` is the walk that reads it. |
| `expectTutorialTracks` | `with`, `without` | CLAIMS which tutorial shelves are on offer right now, by the name a person reads (`{"with": ["Basics"], "without": ["Redlining"]}`), and fails naming the ones in the wrong place. Asked of BOTH places a shelf shows: Help ▸ Tutorials, and the Tutorials window, which has to be open, so run `showTutorials` first. They are built from the same catalogue at different moments — the menu bar once at launch, the window every time it is drawn — so a feature switched off that reaches one and not the other is exactly what goes unnoticed. The window half is read the way somebody listening to it would hear it: the shelf's own heading, or any guide on it saying its title. Pairs with `setup.flags` above; `Scripts/playtest/tutorial-shelf-measure-off-walk.json` and its `-on-` twin are the walks that read it. |
| `expectTutorialStep` | `step`, `offers`?, `says`? | CLAIMS which step of a guide is up RIGHT NOW, by the step's id, and fails saying which one it is really on. `offers` is the card's button word for word and `says` is words its body must contain, which is how a walk tells a step that came up already done (Next, its already-done wording) from one that asks. The other half of `waitFor tutorialStep`, and the half that can prove a guide DID NOT move on: waiting proves a step arrived, only asking on the spot proves a step stayed. A guide that advances on a change far short of what it asked for passes every waiting step in its walk, because the step it wrongly moved to is the step the walk was waiting for. `tutorial-blur-what-is-underneath-walk.json` uses it either side of a threshold. |
| `expectOneNumberPerName` | nothing | CLAIMS that no two rows in the right hand panel wear the same name over different numbers, and fails naming both rows and what each one says. One name, one number. It did not always hold: on 2026-09-09 a capture caught a picked copy of a button showing Corner Radius 0 px in Appearance, slider at the far left, and Corner radius 18 in the Component section under it, over a button that was plainly round; both numbers were true of different layers and nothing on screen said which was which (`InstanceRounding.swift`). A row INSIDE another row keeps its owner's name in front of its own, so a shadow's Opacity is "Shadow ▸ Opacity" and the layer's own is "Opacity": two names, free to differ, which is exactly what the bracket round a part's settings says on screen. Readouts that say a word rather than a number (Mixed, Pill, Square) are skipped, and a unit word is ignored, so "18" and "18 px" are the same claim. Like its neighbour above it takes no arguments on purpose. `Scripts/playtest/component-whole-path-walk.json` reads it twice: over a fresh copy and again over a copy whose rounding knob has been turned down. |
| `panel` | `stage` | Writes what the RIGHT HAND PANEL, and any popover open on top of it, are showing to the log and to `panel-<stage>.json`: every tile on the Library shelf, every row in the layers list, every control a `press` can land on (with the row it is on and whether it is far enough up the dock to be reached where it is), and every menu in the dock, by the names the steps below use for them. The `menus` step for the panel, and the first step to write when a walk cannot find something. |
| `press` | `control`, optional `in` `count` `modifiers` `across` | Presses something in the RIGHT HAND PANEL, or in a popover open on top of it, by the words on it: a button ("Each side"), one segment of a picker ("Row", "Fixed"), a row that goes somewhere. `in` names the row it sits on, for when the same word appears twice — the Layout section holds a Hug and a Fixed for Width and another pair for Height, so `{"control": "Fixed", "in": "Width"}`. The press is real mouse events posted to the app's queue, never the control's action called behind its back, so a control that is covered or wired to nothing fails the walk. Fails with the list of controls that ARE there; a `panel` step prints the same list. |
| `panelMenu` | `menu`, optional `in` `shot` `choose` `clicking` `at` | Opens a menu INSIDE the window by the row it sits on ("Size", "Vertical") or, for a menu on no named row, by the words on its button ("Add"). `in` names the row it sits inside, exactly as a `press` step's does, and is how two menus on one row are told apart: an effect in the Effects list carries a Color menu and a Position menu, so `{"menu": "Color", "in": "Border 2"}` is the way to say which. Name it by its row wherever there is one: a menu wears its own value, so a walk that called it "24 pt" is naming something the very next field changes. A `panel` step reads them "Size (24 pt)": the name first, then what it is showing. writes its rows to the log, and closes it. `shot` names a real screen capture of the menu in place over the panel, written to `<shot>-sc.png` — the only kind of picture of a menu there is, since a menu is drawn outside this process and renders blank offscreen. `choose` picks one of its rows by title instead of closing with nothing chosen. `at` opens it the way a person does, once per entry: `centre`, `start` and `end` are pointer clicks on the dropdown's drawn FACE (its middle, and 8pt in from either end), `space` and `return` are that key pressed with the dropdown focused; every one has to open the menu or the step fails naming what the click landed on, and `choose` is made on the last. A press by name proves a menu exists, not that a hand can open it: on 2026-09-28 every panel dropdown was dead to the pointer while every walk that pressed them was green. A walk that proves a click (`*-on-a-click-walk`) must use it, and every panel dropdown must be opened this way by some walk (`EveryDropdownIsClickedByAWalkTests`). It puts the menu on screen, so the walk needs the Mac to itself and is refused under a lock. Needs the Screen Recording grant for the picture; the rows reach the log either way. |
| `rightClick` | `on` OR `at`, optional `shot` `choose` `ticked` `unticked` `keys` `across` `first` `lacks` `dimmed` `rows` `more` | Opens the menu you get by RIGHT CLICKING a row in the right hand panel — a layer row, a measurement row — or a spot on the picture itself, and reads it. This is the third kind of menu and the only one that hangs off nothing: a menu bar menu is on the bar and a `panelMenu` is on a button, but a context menu does not exist until the pointer asks for it, which is why every audit that wanted to show the layer row menu had to write its rows out in prose. `on` is the row's name, exactly as `panel` lists it; `at` is a point on the picture instead, written in the same coordinates every other canvas step uses (document pixels unless `space` says otherwise), which is how a walk right clicks a layer where it is drawn rather than where it is listed. Exactly one of the two. The log line carries every row, every dimmed row and every checkmark. `shot` names a real screen capture of the menu over the window, written to `<shot>-sc.png`. `choose` picks one of its rows by title. `ticked` and `unticked` name the rows that must, and must not, be wearing a checkmark, so the step is a test and not only a picture. `keys` holds rows to the key each one prints, as a person reads it (`{"Duplicate": "⌘J"}`), and fails when a row prints another key or none; the log line lists every printed key, so a walk can read a row's key and then press it (`menu-keys-do-what-they-say-walk.json`). The row is held to the same reach rule a `press` is: one the dock has scrolled out of sight fails the walk rather than opening a menu nobody could have opened. Needs the Screen Recording grant for the picture; the rows reach the log either way. A row of the Effects list is named too, by its title ("Blur", "Shadow 2"), and its menu is the only way a walk can REORDER the list, since a synthesized press cannot start the grip's drag. `across` lands a right click on a named row that far along its width (nought to one) rather than in its middle, the way `press` takes it. On the timeline that matters: a right click on the tracks puts the playhead where it lands before the menu is built, so a walk that right clicks a clip and chooses an "at Playhead" row says WHERE on the clip with `across` (or an `at` point). The walk offers the click to the timeline by hand first, as the dock's mouse monitor does for a person (`EditorState+TimelinePointing`). `Scripts/playtest/row-menu-walk.json`, `measure-row-menu-walk.json` and `effects-remembered-walk.json` are the walks that read it; `clicking-a-timeline-item-moves-the-playhead-walk.json` reads the timeline's. `rows` holds the menu to its whole top level, top to bottom, a separator written "—", and `more` to the rows of its More (or Track) submenu the same way, which the log line also carries: a timeline menu is laid out by `TimelineMenuTable` (`docs/design/timeline-right-click.md`) and `timeline-right-click-menus-walk.json` holds every kind to it. |
| `reveal` | `control`, optional `in` | Scrolls whatever the control is sitting in until a press could land on it, and says how far that turned out to be. This is the step to reach for, and `scrollPanel` is for the walk that wants a particular DISTANCE scrolled. `control` and `in` are read exactly as `press` reads them. It turns the wheel over the innermost thing holding the control that can actually bring it into the window, so a control inside a section that scrolls on its own is reached by name and not by a measured distance; when that inner section is itself off the window, or has no more to give, or already holds the control in its own viewport with only the section around it cutting it off, the section around it takes the turn. A control already in reach costs nothing and the log says so. A control that no amount of scrolling can reach fails the step and says which of three things is in the way, with the number of points: a scrolling area that would not go any further, the window being too short for the section, or something that does not scroll covering it. |
| `scrollPanel` | `by`, optional `row` | Scrolls the panel list `by` points, negative going DOWN the list. The log says how many rows were on screen before and after, which rows arrived, how many row bodies were built, and what it cost the main thread. Name a `row` to pick which list, by a row in the layers list or by anything else the panel is showing — naming a dock section ("Text section") scrolls the dock's own column, which is the only way to reach a control that has gone below its fold, as the alignment buttons do the moment a second layer is picked and an Arrange section arrives. Leave it out for the layers list wherever it is sitting, which is what a walk crawling down a long list wants, since the row it started from scrolls away and stops being built. The layers list builds only the rows you can see, so this is the only way to reach the rest. A synthesised wheel is usually swallowed by a SwiftUI scroll area, so the step falls back to scrolling directly and SAYS which of the two happened. |
| `dragTile` | `tile`, one of `to` or `onto`, optional `space` `hold` `expect` `says` | Picks a tile up off the Library shelf by its name and lets it go: `to` a point on the picture, through the canvas's own drag destination — the same calls a drop from the Finder makes, carrying the very payload the tile's own drag hands over. A capture tile can be named by the caption it shows ("10 hours ago") or, better for a walk that has to keep working, by its file name. It reaches a saved TEXT STYLE's tile too, which lands on a piece of text rather than adding anything. `hold` names a picture taken while it is still in the air, which is the only moment the landing outline exists. `expect` is `takes` (the default) or `refuses`, so a walk can prove a refusal is a refusal rather than reading one as a broken step: bare canvas and a box both refuse a text style. `says` is words the picture must be saying while the tile is held, checked without regard for case, which is the whole of what a refusal owes somebody. `Scripts/playtest/text-style-drag-walk.json` is the walk that reads both. `onto` names a ROW in the layers list instead of a point, which is the other place a saved text style can be put down: the row rings in accent or in red dashes and the list says one line about it, which is what `says` reads. `Scripts/playtest/text-style-row-drop-walk.json` is that walk. |
| `dragHandle` | `area`, optional `by` `expect` `hold` | Drags the grab bar under a resizable area of the right hand panel — `Layers`, `Library` — `by` points down, negative being up, and CHECKS what it did. The log line says how tall the area was, how tall it is now, how tall its content wants to be, and the ceiling that got remembered for the next launch. `expect` says what the walk is claiming: `moves` (the default) needs a bar that is there and an area that lands exactly where the drag left it, and `absent` needs no bar at all, which is the right answer for a list too short for any ceiling to change. `hold` names a picture taken with the bar still held. It drives the bar's own handlers rather than posting mouse events, the same wall `dragSection` hits. `Scripts/playtest/panel-grip-walk.json` is the walk that reads it. |
| `spaceHandle` | (With `next-transform-modes` on, the same turn is taken on the reworked selection's grips: the knob, the right edge pill for a swing, the top one for a tip, the grip below for a push, with the chip switched to 3D by a click.) `handle` (`knob`, `swing`, `tip`, `depth`), `by`, optional `steps` `modifiers` `readout` `seconds` `hold` `followsHand` `landsAsHeld` | Rests the pointer on the picked layer's turn knob so its 3D handles come out, then drags the knob itself (`knob`, the flat turn) or one of the arcs or the depth arrow `by` view points, real pointer events throughout. After every move it reads the canvas's PICTURE (the composite, the crisp tile and any floated sprite, never the outline or handles) and the step always says how many moves changed it and how many new pictures a second that made. `seconds` spreads the moves over that long, so a 120 step, 2 second drag is a hand at 60 moves a second. `hold` photographs the window with the button still down. `followsHand` (0 to 1) fails the step when the picture changed on fewer than that share of moves; `landsAsHeld: true` fails it when 1% or more of the canvas differs between the last picture with the button down and the one rendered after the release, and writes both as `<hold>-held-picture.png` and `<hold>-landed-picture.png`. The user saw a tilted layer stand still under a turning knob on 2026-10-12, and the outline turning is no proof the picture did: `Scripts/playtest/rotate-a-tilted-layer-live-walk.json` reads it on a plain, a tilted, a keyed and a grouped layer. |
| `dragSection` | `section`, `past`, optional `stop` `hold` `cancel` | Picks a SECTION of the right hand panel up by its title and carries it up or down the column, then lets go. `past` names the section it is carried past; `stop` says how far — `middle` (the default), just beyond that section's middle, which is the line it moves aside on, or `touching`, only far enough to touch its near edge, where nothing should happen yet. `hold` names a picture taken with the section still in the air, the only moment there is anything lifted off the panel to photograph. `cancel` presses Escape instead of letting go. The log line says what is in hand, what the panel is promising while it is carried (a reorder is not a drop, so the honest answer is nothing), and the section order before and after. It drives the dock's own carry rather than posting mouse events, because SwiftUI gestures do not answer synthesized ones — the same wall `dragComponent` hits. |
| `dragColor` | `from`, `onto`, optional `hold` `expect` `says` | Picks the colour up off one swatch in the right hand panel and lets go of it on another, naming each by the row it sits on: `Fill`, `Outline`, `Text`, and an effect by the effect's own name, `Shadow` or `Border`. `hold` names a picture taken with the colour still over the second swatch, which is the only moment the ring and the line beside it are on screen. `expect` is `takes` (the default) or `refuses`, so the step is a test: a swatch already wearing the colour, and the swatch the colour came from, must stay dark. `says` pins the sentence the target is saying while the colour is in the air, matched anywhere in the line and ignoring case: a ring says yes and a dark swatch says no, but neither says why it is dark or how many layers a bright one would paint. |
| `dragPanel` | `control`, `onto`, optional `zone` `hold` | Presses a control in the right hand panel by its name (a model part's row: `Window 3`) and drags it onto another (`Ground Floor`) with real mouse events posted to the app's queue, a down, twelve drags and an up: `inside` it (the default), or a little `above` or `below` its middle. It is how a walk regroups a model's parts in Layers the way a hand does (`modeler-parts-house-walk.json`). `hold` names a picture taken with the button still down, while the line or ring that says where it lands is up. It finds its controls by name, so a locked screen refuses it. |
| `dragOver` | `carry`, `at`, optional `space` `hold` `leave` | Picks up one of the app's OWN things by name — a layer row, a shelf tile, a colour swatch — and holds it over a point WITHOUT ever letting go. It is there for the half of a drag nothing else can photograph: what the right hand panel says about a drag that is not a file. Carrying a colour up over the layers list used to mark the whole panel refused, because the row under the pointer answers for plain text (that is how a row being reordered travels) and answered for it as if it were a file. `leave` abandons the drag in the air the way `dragFile` does. |
| `dragRow` | `row`, `onto`, optional `zone` `hold` | Picks a row up in the layers list by its name and lets go of it on another row: `above` it (the default), `below` it, or `inside` it when that row is a group. `hold` names a picture taken before letting go, which is the only moment the line that says what will happen is on screen. |
| `menuShot` | `menu`, `name`, optional `ticked` `unticked` | Opens one of the app's OWN menu-bar menus ("View"), or a submenu by its path ("Model > Surfaces"), over the probe window and photographs it, to `<name>-sc.png`. A `menus` step reads the words and the checkmarks exactly, but it is not a picture, and a menu draws outside this process so an offscreen render of it comes back blank: this is the only way an audit can SHOW what a menu looks like. `ticked` and `unticked` name the rows that must, and must not, be wearing a checkmark, so the step is a test and not only a picture. A row with nothing behind it is refused rather than asserted, because its state is the default it would wear with no document at all. To read window scoped rows live, open the Capture History first (`shortcut` on ⇧⌘H) and leave it up: it takes key, and that is enough for SwiftUI to fill in the focused window. Needs the Screen Recording grant for the picture; the rows reach the log either way. |
| `menus` | `stage`, optional `menu` `oneKeyEach` `bar` `choose` | Writes the app's own menu bar to the log and to `menus-<stage>.json` (plus a `.txt` you can read): every menu, item, shortcut, submenu and enabled state, plus the windows that are open, and a last line naming any shortcut two rows print. `menu` narrows it to one top-level menu by title ("File"). `oneKeyEach: true` fails the walk when two LIVE rows print the same shortcut (a key does one thing, so the other row lies). `bar` lists the top-level menus after the app's own, in order, and fails the walk when the bar reads otherwise. Rows are only live with the probe in front (`"front": true`). This is how a runner names a real menu item instead of one guessed from the source, and it needs no privacy grant of any kind. See below for what the dimming is worth. `choose` picks one row by its path after the reading (`"Sequence > Track > Add Audio Track"`), the way a click on it does, and fails when the row is missing or dimmed: the proof that a row with no key acts (`every-command-in-the-menu-bar-walk`). |
| `panelEdge` | `stage` | Writes every icon parked on the RIGHT HAND PANEL'S TRAILING EDGE to the log and to `panel-edge-<stage>.json`: the eye and the lock on each layer row, the grip on each section header, the grip and the cross on each effect row, each one's centre given as points in from the panel's own right edge. "They sit on one line" is a claim about numbers, and the icons are drawn by different views in different files, so this is how a walk proves the column rather than photographing it and hoping. `Scripts/playtest/panel-edge-column-walk.json` is the walk that reads it. |
| `panelStart` | `stage` | The mirror of `panelEdge`. Writes the LEADING edge of every section heading, every row and every folded subsection in the right hand panel to the log and to `panel-start-<stage>.json`, each one given as points in from the panel's own left edge. "Everything inside a section begins on one margin, and only a subsection steps in" is a claim about numbers, and the rows are drawn by different views in different files, so this is how a walk proves the margin rather than photographing it and hoping. `Scripts/playtest/panel-start-margin-walk.json` is the walk that reads it. |
| `panelMargins` | `stage`, optional `report` | Measures every labelled row and control the right hand panel registers for walks, and every word and control accessibility can see there (by FRAME only, never by name), against the panel's 14pt side margin (`PanelMarginRule`), and checks the panel is no wider than the dock it was given: SwiftUI centres a section too wide to fit, so one row that cannot shrink slides every section past both edges. Writes `panel-margins-<stage>.json` and FAILS the walk on any breach; `"report": true` writes the numbers and passes, for surveying a panel nobody has fixed yet. `Scripts/playtest/every-panel-keeps-its-margins-walk.json` and `captions-panel-keeps-its-margins-walk.json` read it. Not yet watched under a lock, so a walk carrying it is refused on a locked screen. |
| `labelsWhole` | `stage`, optional `words`, optional `report` | Reads every word on the window off an offscreen picture of it with Vision, on this Mac, and FAILS on any label cut short with an ellipsis ("Write Ag…", "Ease In and...") anywhere but the picture being edited and the clips on the timeline's lanes, where a name cut to the clip is normal (`CutLabelRule`). The panel is read as one piece and the window in overlapping 560pt columns, because Vision misreads 10pt labels across a whole window. `words` names labels that must each be read whole somewhere, and when it is given only those are the claim, for a narrowed dock where other labels may give way. Writes `labels-<stage>.json` (every reading, the zones left out, the cut ones). `"report": true` passes and says what it found. `captions-panel-keeps-its-margins-walk`, `timeline-bar-labels-only-walk` and `an-editing-session-walk` read it. Not yet watched under a lock. |
| `action` | `action` | Calls the editor directly: `copySpecList`, `copyImage`, `hideAllMeasurements`, `showAllMeasurements`, `hideInspector`, `showInspector`, `showGrid`, `hideGrid` (which SET the grid rather than flipping it, so a walk's starting point does not depend on what the last walk left behind), `zoomIn`, `zoomOut`, `zoomToFit`, `zoomActualSize`, `zoomDouble` (the picture at exactly 200%), `windowLaptop` (sizes the editor window to 1200 by 720, the smallest the app supports, for walks that open the sample recording and so have no `width` and `height` to ask for), `dockNarrowest` (the right hand panel at the narrowest the dock allows, 260pt (`EditorChromeLayout.sidePaneMinimumWidth`), put back when the walk ends however it ends), `toggleFullScreen` (full screen is where a Mac takes the title bar away, so anything living up there is checked here rather than assumed; the probe launches as a menu-bar accessory, whose windows AppKit stamps `fullScreenNone`, so the step first puts the window back to what a regular app's window is born with), `undo`, `redo`, `newCanvasDialog`, `selectCanvas`, `saveLayers` (keeps the layers beside the picture the window was opened from), `closeDocument` (shuts the window this walk is driving, so the next `open` builds one from scratch — the pair is how ONE walk proves what comes back when a document is opened afresh), `videoSave` (what ⌘S and File ▸ Save run on a recording, WAITED for, so the step only returns once the commit has landed on disk), `videoCloseAndSave` (what pressing Save in the close confirmation runs: the same commit, then the window closes), `videoRevertToOriginal`, `videoExportSheet` / `videoExportSheetAsGIF` / `videoExportSheetAsHEIC` (the recording's Export sheet, already showing one of the three formats, so a walk can photograph GIF without naming a control), `videoExportSheetCancel`, `videoExportWeighed` (exports the GIF the sheet has just weighed, straight past the save box, so a walk can check that the file which lands is the file that was weighed and that it lands at once), `videoCropMiddle` (crops to the middle half of the frame, which a walk can then check reached the written file), `hotkeyEditLastCapture` (⇧⌘6 through the dispatcher the global hotkey calls; the walk moves into the window it opens, a recording's or, since 2026-10-09, a picture's, so a walk can go from a lent capture to its canvas the way a person does: `Scripts/playtest/capture-to-redline-steps-walk.json`), and more (`PlaytestAction` is the full list). The inspector toggle is a button, the zoom commands are menu chords, and the Canvas row is in the dock where a walk cannot click, so this is how a walk gets a wide canvas or a big picture. An action always goes in the `action` field: `{ "do": "frameSelection" }` is refused, and the error says the line to write instead. |

## Reaching into the right hand panel

The canvas is one AppKit view, so a point in it means something and `click` and
`drag` work. The dock is not: it is SwiftUI, a walk has no way to say which tile
or which row it means, and AppKit will not start a real drag from a synthesized
press at all. That is why five audits written on one day in September 2026 each
had to admit the same hole — a menu in the dock covered by a test instead of a
picture, a drop line photographed from a one-off build, a tile drag taken on
trust.

Four steps close it, and one more makes them writable:

- `panel` lists what is there. Start here: it prints the tiles, the rows and the
  menus by the exact names the other three take, so a walk is written from what
  the app is actually showing rather than from the source.
  It lists what is BUILT, which since 2026-09-04 is what is on screen: the
  layers list makes a row the first time you scroll to it, so a row further
  down a long list is not in the inventory and cannot be named by `dragRow`
  until a `scrollPanel` has brought it into view. In a document short enough to
  fit the panel, which is most walks, nothing changes.
- `panelMenu` opens a menu and photographs it. A menu takes the app hostage
  while it is up — the click that opens one does not return until it closes, and
  nothing on the main queue runs meanwhile, which is why a walk that clicked one
  simply stopped. The driver arranges its way out first, from a thread that
  reaches the main one in the tracking run loop mode by hand.
- `rightClick` opens the menu a row keeps for the pointer. It finds the row by
  name, then asks whatever view is really under that point for its menu, which
  is the search AppKit itself runs on a right click — so a row scrolled under
  the dock's edge comes back with no menu, exactly as it would for a person.
  Everything about the hostage-taking above applies here too. With `at` it skips
  the name and asks that point directly, which is the only way to reach a menu
  about a thing on the PICTURE: the picture has no rows to name.
- `press` presses a control. Both halves of the panel are covered: a button or
  a link drawn by SwiftUI says who it is through a marker behind it, and a
  segmented picker — Free / Stack / Grid, Row / Column, Hug / Fixed, which is
  most of the Layout section — is a real AppKit control underneath, so its
  segments name themselves and need no marker. A segment that is a PICTURE
  rather than words is named by its picture's accessibility description, which
  is also what a screen reader reads out. Where the symbol carries one of its
  own the row takes it — the Across alignment row comes out as `align left`,
  `align center`, `align right` — and where it does not, the app supplies one,
  so the Down row is `Top`, `Middle`, `Bottom` and the arrow's Ending row is
  `Triangle`, `Open`, `Dot` and so on. The two alignment rows therefore answer
  to different-looking names; run a `panel` step and read the listing rather
  than guessing. A symbol with no description at all has no name and is
  SKIPPED, which is what the Down row did before it was given one. (A SwiftUI
  `.accessibilityLabel` on the Image does not reach the segment; build the
  picture through `NSImage(systemSymbolName:accessibilityDescription:)`
  instead.) A style slider takes a press too — it is called `Slider` and
  named by its row, so `{"control": "Slider", "in": "Corner Radius"}` puts the
  knob in the middle of that track, which is how a walk makes two layers differ
  in something only a slider can set. `across` presses a fraction of the way
  along the control's own width instead of in its middle — `"across": 0` is its
  left edge, `1` its right — which is the only way to put a slider on a value
  that is not halfway. It reads as a percentage in the log line.
  `longestUnderMS` fails the step when one pass of main thread work in the
  press's own window (the click until what it changed is laid out, 0.3s) took
  that long or longer; unlike a guarded `wait`, nothing that happens after that
  window counts against it. The click's own work is in that reading because
  the meter counts the time between two runs of the run loop as a pass:
  AppKit hands the release to the app there, and until 2026-10-03 that time
  counted for nothing, so a history filter switch that held the thread for
  58ms read 5.6ms (`MainThreadPassClock`). `stallMS` holds the main thread
  that long inside the release on purpose and fails the step when the meter
  reads less, which is how `press-meter-sees-the-click-walk` proves the guard
  can see a click. Either way the press is real
  mouse events POSTED to the app's queue. That last word is the whole trick:
  SwiftUI answers a press from inside its own tracking loop, which pulls the
  release out of that queue, so a walk that called `mouseDown` on the view
  directly left the release nowhere to be found and stopped for good.
- `dragTile`, `dragRow` and `dragColor` carry out a real drop. They build the pasteboard from
  the very closure the view's own `onDrag` uses and hand it to the destination
  as a dragging info, so `draggingEntered`, `draggingUpdated` and
  `performDragOperation` run exactly as they do under a pointer. Everything
  drawn while the drag is in the air is real and can be photographed with
  `hold`.

What they do NOT do is start the drag. They begin with the payload already in
the air, which proves everything that happens from there and nothing about the
tile ever leaving the shelf.

### The timing strip's bars

`dragTiming` drags one bar on the timing strip across the bottom of the window
(`next-motion-strip`). It names a bar the way the strip labels it, layer then
property, and moves it in MILLISECONDS rather than in points, because that is
what the strip is measured in and it is what the walk actually means.

```json
{ "do": "dragTiming", "bar": "Knob Rotation", "grab": "body", "byMS": 90,
  "hold": "3-the-gap-while-you-drag" }
{ "do": "dragTiming", "bar": "Knob Rotation", "grab": "end", "byMS": -300 }
{ "do": "dragTiming", "bar": "Knob Rotation", "grab": "body", "byMS": 400, "cancel": true }
{ "do": "dragTiming", "bar": "Knob Rotation", "grab": "body", "byMS": 400, "cancel": true,
  "cancelBy": "escape" }
```

`grab` is `body` (the bar moves, keeping its length), `start` or `end` (that
end moves and the other stays put); it defaults to `body`. `hold` photographs
the window with the bar still in hand, which is the only moment the gap bracket
is on screen. `cancel` lets go without committing and FAILS the walk if the bar
did not go back exactly where it started, or if anything is still in hand
afterwards.

`cancelBy` says HOW, and the two are not the same claim. `strip` (the default)
calls the strip's own call-off straight, the way every other probe reaches a
SwiftUI gesture: it proves the bar goes back and says nothing about what a
person would press to make that happen. `escape` posts a REAL Escape press into
the app, so everything watching for a key sees it exactly as it sees one off a
keyboard, and that is the only form that proves the key is wired to anything at
all. A drag on the strip is called off by a key watch armed for the length of
the drag (`EditorState+MotionStrip`), and a key handed straight to a window
would walk right past it.

It drives the strip's own drag rather than posting mouse events, for the reason
written on `PanelAreaHandleProbe`: SwiftUI gestures do not answer synthesized
ones. Everything the drag DECIDES is real and is in the log line — where the bar
landed, what it caught on, what the gap read, and whether the lap held its
length so the bar could overrun the restart. What it does not prove is the
pointer that would have started it.

Whether the whole drag is ONE step to undo is not checked here on purpose: a
walk says that better itself, with an `undo` and a `redo` either side of a
`panel` listing, the way `motion-timing-strip-walk` does.

### How long does a click on a Library tile take to show?

A picture of a picked tile looks the same whether it took one frame or a third
of a second, so `timeTileClicks` times the click instead:

| Step | Arguments | What it does |
| --- | --- | --- |
| `timeTileClicks` | `tiles`, optional `times` (10), `switching`, `highlightUnderMS`, `settledUnderMS` | Clicks each named Library tile `times` times with real mouse events, the way `press` clicks, and times every click from letting go: to the first refresh of the display after the pass that picked the tile was committed (`highlight`, read off the display link's own clock so a handler running late does not count against the app), and on until two refreshes in a row are handled on time (`settled`: the dock's section for the tile is open and nothing the click started is still holding the main thread). Each click starts from nothing picked, layers included, and the next waits out the double-click window so two clicks never read as a double click. `switching: true` clicks the tiles in turn without letting go in between, which is someone looking through the titles. The log line gives the median and the worst of both, every click is in `tile-clicks-<step>.json` (when the pick landed, when its pass was committed, the main thread meter, which views rebuilt), and the two budgets fail the walk on the worst click over either. Refused under a locked screen until somebody watches it run there. `Scripts/playtest/library-tile-click-latency-walk.json` (titles and a name card) and `library-tile-click-latency-picture-walk.json` (a colour and two components) read it. |

### Does a tile really come away in your hand? Yes, and here is the proof

This was the open question behind three audits on 2026-09-09, each of which
asked the person trying the feature to check the pick up by hand. It is
settled, and `pickUpTile` is the step that settles it:

| Step | Arguments | What it does |
| --- | --- | --- |
| `windowDrag` | `from`, `to` (window points, top left, unless `space` says other), or `fromLane` with `from` and `to` in seconds, optional `toLane`, `steps`, `hold`, `holdSeconds` | **Aim at a lane, not a window point, for anything on the timeline:** `fromLane` names the lane the press lands on, read as `dragTracks` reads a track (a track's name, `Zoom <clip>`, `Keys <layer>`, `Under the tracks`), `from` and `to` are moments on the ruler in seconds, `toLane` is where it lets go (the same lane unless it says), and `to` may be `"right edge"` or `"left edge"`, a few points inside that end of the lanes, where a held drag scrolls the timeline. Each is worked out where the lane is drawn when the step runs, scroll and zoom included, so a layout change never leaves the walk clicking the lane next door: on 2026-10-15 the timeline stopped growing on a pick and five walks aimed at fixed points went on dragging the clip under the Zoom lane, or a box from a strip now scrolled out of sight. A lane scrolled out of the timeline's view fails the step. A press, a pull and a let go posted to the WINDOW's event queue rather than handed to the canvas, so it reaches whatever SwiftUI view is under the pointer: a clip on the timeline, the level line on a sound, a fade handle. `drag` cannot do this, because it talks to the canvas view directly. `holdSeconds` keeps the button down and the pointer still at `to` that long before letting go, which is how a walk holds a drag at an edge of the timeline while it scrolls (`TimelineEdgeScroll`); the log line then says how far it scrolled. Refused under a locked screen until somebody watches it run there. |
| `windowClick` | `at` (window points, top left, unless `space` says other), or `lane` and `seconds` (a lane by name at a moment, as `windowDrag`'s `fromLane` reads it), optional `count` `modifiers` | A click posted to the WINDOW's event queue, `count` presses in a row with AppKit's click count on each (2 is a double-click), so it reaches whatever SwiftUI view is under the point the way `windowDrag`'s press does: the timeline's top edge, a clip. `click` cannot, because it talks to the canvas view directly. Takes the front for the click, like `windowDrag`, so it needs the Mac to itself. `Scripts/playtest/timeline-dock-resizes-walk.json` double-clicks the timeline's edge with it. `modifiers` (`shift`, `command`, `option`, `control`) ride on the press and the release, the way a person holds ⇧ while clicking; `Scripts/playtest/pick-several-zooms-walk.json` Shift clicks zoom bars with it. `Scripts/playtest/a-click-on-a-clip-piece-picks-it-walk.json` picks the pieces of a cut clip with it, the proof a click on a piece takes that piece. Refused under a locked screen until somebody watches it run there. |
| `dragGrip` | `control`, `by`, optional `steps` `within` `hold` `modifiers` `cancel` `rise` | Finds a grip on the timeline by its name in the app's own register (`Rectangle clip end`, `Tutorial Sample join 1`), or a whole bar by the field it is named by (`Rectangle clip`), presses its middle with a real mouse event posted to the window, pulls it `by` points sideways in `steps` moves, and reads where the grip was DRAWN after every one (`GripTrace`). The log line says the worst distance from under the pointer, how many moves the grip went the other way from the hand (the flicker, counted), and how many it was caught on an edge; every step is written to `grip-trace-<step>.json`. `within` fails the walk if the grip was ever further than that from the hand at a step it was not caught, or went back on itself even once. `modifiers` are on every event (⌘ frees an edge of every magnet), and `hold` names a picture taken with the button still down. A still picture cannot see this fault: on 2026-09-26 a bar end landed under the pointer and jumped back on alternate moves, and every picture of it was a bar. `Scripts/playtest/bar-end-follows-the-pointer-walk.json` is the walk that reads it. A transition's band end held back by the spare media or the shortest length counts as caught, and every step of its trace carries the words the length bubble was showing. `cancel` presses Escape half way along and carries on to the end before letting go, so a walk proves the drag went back AND the rest of the gesture did nothing (`transition-edge-follows-the-pointer-walk.json`). Refused under a locked screen until somebody watches it run there. | `rise` lifts the pointer that many points over the pull as well (downward for a negative number), for a grip that moves both ways at once: a speed stop dragged along and up its curve (`the-speed-curve-shows-under-a-clip-walk.json`). The trace still reads along.
| `pickUpTile` | `tile`, `to`, optional `space` | Presses a tile on the Library shelf with the mouse and pulls it towards a point on the picture, and FAILS if no drag came of it. The press and the pull are real mouse events posted to the app's queue, so what is being proved is the tile's own handle: that pulling on THIS view starts a drag carrying the right payload. The log line says what came away and what it was carrying. |

Two walks read it, and they answer the question for both kinds of tile:

- `Scripts/playtest/tile-comes-away-walk.json` — a saved COLOUR tile comes away
  carrying `com.photonz.paint`.
- `Scripts/playtest/text-style-comes-away-walk.json` — a saved TEXT STYLE tile
  comes away carrying `com.photonz.text-style`.

Two things the step deliberately does not do. It never lets go, so it cannot
change the document: the drag session is caught on its way to AppKit, written
down, and refused. And it does not synthesize the picture that follows the
pointer, which lives in the window server and belongs to a session only a real
device can start. That picture remains the one part of a panel drag a walk
cannot see, and it is AppKit's to draw rather than this app's.

**One pick up per run of the app.** After the first, SwiftUI starts no further
drag, so a second `pickUpTile` in the same walk always looks like a tile with no
handle whatever the tile is — which is exactly how a perfectly good text style
tile nearly got written up as broken on 2026-09-12. A walk that needs to prove
two tiles is two walks. The step knows the difference and says so.

Tiles and rows say their own names: each hangs an invisible marker behind itself
(`PanelTarget.swift`) carrying the name a person reads and the same drag closure
the pointer uses, so a walk can never pick up something a person could not.

A control does the same with `playtestControl("Each side")`, and the row it
sits on is named with `playtestField("Width")` — put that on the whole row, word
and control together. A row is never pressed itself, since the middle of a row
is its empty space; it only lends its word to whatever it holds, so two rows
wearing the same answer can be told apart. Adding either to a new control is one
line and is how a feature that lives in the panel becomes playtestable rather
than merely photographable.

### A control's name holds still; what changes about it goes in its detail

An eye is called `Visibility` whether the layer is showing or hidden, and the
detail says which: `Visibility (Layers, Label, shown)`. That is the same
promise a picker segment already makes when it says `already on Fixed`, and it
is what lets a walk press the same thing twice to toggle it. A name that read
"Hide Layer" one moment and "Show Layer" the next would make the second press
a different step from the first.

The names, as of September 2026:

| In | Called | Told apart by |
| --- | --- | --- |
| A layer row | `Visibility`, `Lock`, `Twist` | `in: "<the row's name>"` |
| A color row | `Color`, `Switch`, `Save` | `in: "Fill"`, `in: "Background"`, … |
| A well anywhere else | `Color` | `in: "Shadow"`, `in: "Backdrop"`, … |
| The Position and Size numbers | `X`, `Y`, `W`, `H`, `A` | there is one of each; open them first with `{ "do": "action", "action": "positionAndSize" }`, since they are a popover rather than a section |
| A copy's own look | `Revert Blur`, `Revert Shadow`, … | the name says which |
| Shadow | `Enable Shadow` | there is one |
| Frame | `Clip contents` | there is one (a screen's own switch) |
| Layout | `Each side`, `Clip contents`, the pickers | `in: "Width"`, `in: "Height"` |
| The colour picker | see below | `in: "Paint type"`, `in: "Swatches"`, … |

`Twist` is the triangle that opens a group. It matters more than it looks: the
layers list builds a row only once it is on screen, so every row inside a shut
group is invisible to `panel`, `press` and `dragRow` until a walk has pressed
the twist on the group above it.

### A row of the panel has a second name that a rename cannot touch

`in: "Border"` is the natural way to write a step, because Border is what the
row says. It is also why one word change breaks walks by the dozen. In a single
day of September 2026 the queue carried "Thirteen scripted walks still look for
an Outline row that is now a Border", "Five stale walks still ask for the
outline that moved into Effects" and "Four walks cannot find the Shadow entry
in the Effects list": five repair tasks, one cause, and every one of them took a
slot from whatever feature was in focus, because building panel UI means editing
that copy.

So a row in **Appearance** and a row in the **Effects list** each carry a second
name that the words on it cannot reach, and a walk may use either:

```json
{ "do": "press",  "control": "Switch", "in": "@border" }
{ "do": "press",  "control": "Slider", "in": "@border, Width", "across": 0.35 }
{ "do": "expect", "control": "Switch", "in": "@shadow.2", "reads": "off" }
{ "do": "panelMenu", "menu": "Add Effect", "choose": "@border" }
{ "do": "panelMenu", "menu": "@border", "choose": "Outside" }
{ "do": "dragColor", "from": "@fill", "onto": "@border", "expect": "takes" }
```

The `@` is what tells the two apart. A plain word only ever matches words and a
marked name only ever matches steady names, so nothing is made ambiguous by the
two namespaces meeting.

**The names.** They come off the model, never off the copy, so an edit to what a
row SAYS physically cannot reach what it IS:

| Row | Steady name |
| --- | --- |
| An effect in the Effects list | `@shadow`, `@border`, `@glow`, `@blur` |
| The second of a kind | `@shadow.2`, `@border.2` — the bare name is always the top one |
| A part in Appearance | `@fill`, `@arrowHead`, `@captionFill`, `@chipBorder`, … |
| A colour row that is not a part | `@color.stroke`, `@color.captionText`, … |
| The plus menu's row that ADDS one | the same name the row will wear: `choose: "@border"` |

**You do not have to look them up.** A `panel` step prints them beside every
control it lists — `Switch (Border, on, @border @border.1)` — and a step that
names a row that is not there says which ones are:

```
no row called "@glow" is in the panel, so there is nothing on it to press;
the steady names on screen: @border, @border.1, @fill, @fill.1
```

**What it does not do.** A steady name for a row that has genuinely GONE matches
nothing and fails the walk, which is the whole reason it is not an alias scheme:
keeping an old word alive would let a retired row's name drift onto a neighbour
and turn a real break into a pass.

**Two things to remember when you write one.**

- It names the ROW, never the control on it. `Switch`, `Color` and `Slider` are
  structural words that no copy edit touches, so they stay words: write
  `{ "control": "Switch", "in": "@border" }`. A steady name in `control` is
  rejected with that advice rather than quietly pressing something.
- With an `in`, a `reads` claim may be the control's own words alone —
  `"reads": "off"` rather than `"reads": "Border, off"`. Prefer it: the row is
  already said by `in`, and the half you would be repeating is the copy.

Everything else in the panel still goes by its word. A row whose name is
structural — Width, Height, Layout — has nothing steadier to
be, and the rows of an ordinary menu are read off a list rather than addressed,
so `choose` takes the words on them (the plus menu's effect rows being the one
exception above).

### The colour picker is a window of its own, and a walk can use it

A popover does not live inside the window it appears to grow out of: it is a
separate window sitting on top. So a search that started at the editor's
content view walked straight past the colour picker, and every audit that
touched colour had to hand back a picture of it. `panel` and `press` now read
the editor window AND anything attached to it, and a press is addressed to the
window the control is actually in.

Open it the way a person does — `{"do": "press", "control": "Color", "in":
"Fill"}` — and everything inside is then in the same list as the panel's own:

| In the picker | Called | Told apart by |
| --- | --- | --- |
| The type tiles | `Solid`, `Linear`, `Radial`, `Angular` | `in: "Paint type"` |
| The numbers switch | `HSL`, `RGB`, `HEX` | `in: "Color format"` |
| The HEX box | `Hex value` | it is not called HEX, which is the tab above it |
| The swatch rows | `Shades`, `Related`, `Document`, `Recent` | `in: "Swatches"` |
| One swatch | `Shades 1` … `Shades 9`, `Related 4`, … | the row and the place in it |
| A gradient's ramp | `Add a stop`, `Remove this stop`, `Reverse the ramp` | `in: "Stops"` |
| Keeping the colour | `Save style`, then `Style name` and `Save` | `in: "Style name"` |
| Shutting it | `Close` | `in: "the picker"` |

A swatch is named by its PLACE in the row, not by its colour: the shades are
worked out from whatever colour you opened on, so a walk that said `#7C4DFF`
would stop working the first time the colour before it changed. The hex it
holds today is in its detail, so the log still says which colour landed, and a
walk that genuinely knows the hex may name that instead as long as only one
thing on screen is wearing it.

Two things to know before writing one. The swatch row REMEMBERS which scope it
was left on between launches, so a walk that wants the shades presses `Shades`
first rather than assuming. And the eyedropper is deliberately unnamed: it
raises the system screen sampler, which would take the app hostage with nothing
left running to dismiss it.

What is still only photographable in the picker is the saturation square and
the channel sliders, for the same reason as the panel's sliders: a press is not
a drag.

The SLIDERS — Opacity, Blur, Corner Radius, Border and the five shadow rows —
are pressed, not dragged. Each is called `Slider` and named by its row, so
`{"control": "Slider", "in": "Corner Radius"}` puts the knob where the press
lands, which for the middle of the track is the middle of the range. That is a
real click on the real control, so it is the way to make two layers differ in
something only a slider can set. What a press still is not is a DRAG, so a walk
that needs the live preview frames between mouse-down and release uses the
`action` steps (`dragOpacity`, `dragCornerRadius`, `addShadow`, …) instead. The
Frame's Size menu is a menu, so it is opened with `panelMenu` rather than
pressed.

Two things a press cannot tell you. It cannot say whether a SwiftUI control is
DIMMED — `disabled` leaves no mark on the view tree — so a press on a dead
button reports a pass, and the walk has to judge it by what changed; a picker
segment is a real AppKit control and does know. And a control scrolled out of
the dock is still built and still listed, but a press refuses it and asks for a
`scrollPanel` first, rather than clicking a spot that is not on screen.

The second of those means the WHOLE control, not the one point a press aims at.
A row scrolled until only its last two points show still has those two points
inside the window, and a press at its middle lands just off the panel's edge and
changes nothing: mixed-one-look-walk pressed Corner Radius that way twice and
was told it worked both times while the radius stayed at zero. So a press now
asks for the control's whole box, inside the window and inside what is left of
it after the dock's scrolling area has cut it off, and the `inWindow` flag a
`panel` step prints answers the same question. A walk that starts failing with
"is not where a person could click it" is being told the truth for the first
time: put a `reveal` in front of the press.

**One geometry decides, and it says which of three things is in the way.** The
verdict used to come from AppKit's own `visibleRect` while the distance a
`reveal` had to scroll came from the scrolling areas around the control, and the
two could disagree: on 2026-09-21 a reveal of the Time section scrolled nothing,
announced that "something other than a scroll is covering or cutting it", and
failed on a control that the photograph taken one step earlier shows sitting in
the open a third of the way down the panel. The judgement is now made once, in
the same rectangle the distance is measured against — the window narrowed by
every scrolling area the control really sits inside — so it cannot contradict
the step that acts on it. `PlaytestReach` (in `PhotonzCore`, so the arithmetic is
tested without a window) turns a failed reach into one of three sentences, and
they mean different things to whoever reads the walk:

* **a scroller has it past its edge** — "is 83pt above the top of the part of
  its own scrolling area that is on screen". This is the ordinary one and a
  `reveal` fixes it.
* **the window itself is too short**, and nothing around the control scrolls.
  No step will reach it: the window has to be taller, or a section above it
  collapsed.
* **something in the window is cutting it off** — it is inside the window, and
  inside everything that scrolls around it, and still not wholly showing. This
  one is a bug in the app, and it is now only ever said when it is measurably
  true. It reads the view tree, so a control covered by another WINDOW (a
  popover over the panel) is not what it means.

A `panel` step prints the same sentence in `whyNot` beside every control it
cannot reach, so an author writing a step can tell the three apart without
running into them. Sub-point overhang does not count: a row can land a third of
a point past the list it is in because heights divide, and judging that strictly
failed walks on controls that were entirely on screen.

Reach for `reveal`, not a `scrollPanel` with a number in it. A number is a
measurement of a dock that has since grown: `clip-contents`, `out-of-view-mark`,
`size-limits` and `contents-for-several` all went red together on 2026-09-07
when an Effects section and a Component section pushed Layout below the fold,
and two of them were already carrying a hand-tuned `-260` that had quietly
stopped being far enough. Nobody scrolls by 260 points either; they scroll until
they can see the thing. `reveal` works the distance out at the moment it runs,
so the same walk keeps passing as the dock changes shape.

What `reveal` must never be is the first thing you try. A control that used to
be in reach and is not anymore may be telling you the dock got worse, and a
`reveal` dropped in front of the press hides that for good. Read the walk's own
claim before adding one: `clip-contents` never said Layout was on screen, it
said Clip contents cuts the words off, so scrolling to the switch is exactly
what a person does. `dock-picked-first` DOES claim a section is on screen
without scrolling, which is why it is still red rather than revealed, and why
picking-a-text-layer-leaves-its-settings-below-the-fold owns it.

## What resting the pointer on something proves

A lot of this app answers a pointer that is only resting. The line at the foot
of the canvas stops its own clock while you are reaching for its button, a
capture tile shows what you can do with it, a row lights up, a control raises
its tip. None of it was reachable from a walk until 2026-09-17, and a walk
written to prove a hover worked reported nothing at all: it rested the pointer,
the app noticed nothing, and every step after it passed.

**Why a mouse event cannot do it.** AppKit does not learn where the pointer is
from an event. It watches the REAL cursor and turns crossings of it into
`mouseEntered` and `mouseExited`, and SwiftUI's `.onHover` sits at the end of
that chain. A walk has no real cursor, and it may not take the user's. Five
ways of faking it were measured on the notice pill's own button and all five
left `.onHover` silent: delivering `mouseEntered` and `mouseMoved` by hand to
the SwiftUI hosting view's own tracking area, `window.sendEvent`,
`NSApp.sendEvent`, a real `CGEvent` posted back to our own process, and warping
the actual cursor onto the button with the app activated.

**What a walk does instead.** Every hover in the app is written
`.playtestHover { … }` rather than `.onHover { … }`. That is the same
`.onHover` plus, in a probe build only, an invisible marker carrying the very
same closure and sitting on exactly the view the hover is attached to. A walk's
pointer finds the markers under its point and runs their closures, which is the
path `toolFlyout` already takes for a SwiftUI list no synthetic click can
reach. So what a walk proves is everything that happens BECAUSE of a hover, at
the place a hover really happens, measured against the live layout; what it
cannot prove is SwiftUI's own delivery of the crossing. A bare `.onHover`
anywhere in `Sources/Photonz` fails `Scripts/test.sh`
(`PlaytestHoverIsReachableTests`), because one that creeps back in is a
reaction no walk can see break.

Nested regions both count, which is what a real pointer does too: a hand over a
button inside a row hovers the button and the row.

**Which steps move the pointer:**

| Step | Moves the pointer | Raises a tooltip |
| --- | --- | --- |
| `move` | yes, to a point or onto a named control | no |
| `hover` | yes | yes |
| `click`, `drag`, `press`, `selectRow`, everything else | no | no |

A press does not move the pointer on purpose: it is one event at a position,
and a walk that wants the app to believe the pointer travelled there first says
so with a `move`. To let go of a hover, move the pointer somewhere else; there
is no step for lifting it off, because there is no such thing for a hand
either.

`Scripts/playtest/notice-waits-under-the-pointer-walk.json` is the walk that
reads all of this: it rests on the pill's button, proves the pill outlives its
own six seconds, walks away, and proves the pill then leaves by itself.

## What a wait waits for

A `wait` step means "let the editor finish", and until 2026-09-07 it spent the
whole number the walk wrote down whether the editor needed it or not. Across
the 247 walks in `Scripts/playtest` those numbers add up to **31 minutes of
sleeping**, half the entire run, so the run took an hour and nobody ran it
before landing a change.

A wait now watches instead of counting. It ends as soon as both of these have
held for about a tenth of a second:

- the main run loop has had all but nothing to do, and
- nothing on the walk's window, or on a window hung off it, is part way through
  an animation that is going to end.

Both signals are needed. An animation the render server runs on its own leaves
the main thread idle the whole way through, and a window with nothing queued
may still be mid-crossfade. An animation that repeats FOR EVER is not waited
out: the selection marquee's marching ants crawl the whole time a layer is
picked, and taking them for unfinished work kept every wait in the suite
running its full length.

A wait never comes back before one turn of the run loop and never runs past the
seconds the walk asked for, so **no walk waits longer than it used to** and a
walk on a slow machine still gets everything it asked for. The rule itself is
`PlaytestSettle` in PhotonzCore, tested there without an app around it.

A slice the main run loop never came back in counts as **busy, not quiet**. An
idle thread and a blocked one both do no work, and only the number of run-loop
passes tells them apart: the harness's own sleeping wakes the loop every slice,
so zero passes means the thread never got that far. Until 2026-09-13 the meter
behind that signal was installed by the first `press` or `drag` in a walk, so
every wait before that one read `mainBusy 0.0ms over 0 passes` and went quiet
after a tenth of a second no matter what the app was doing. That is a walk
reading the dock while it is still being built, and it was half of the flake
this section and the next one exist to answer.

The log says which happened, and `done.json` carries `secondsSaved` for the
walk:

```
[12 wait] 0.5s asked, quiet after 0.09s; mainBusy 40.1ms over 22 passes...
[19 wait] 0.4s, never went quiet (12 of 13 slices busy, 7 restless, busiest 27.0ms)
```

If a walk turns flaky and you suspect the pacing, put every wait back on the
clock and see whether it comes back:

```bash
PHOTONZ_PLAYTEST_PACE=full Scripts/playtest.sh <walk.json> --no-build
```

### When the walk is about a clock, not about work

Watching is the right default because a wait almost always means "let the
editor finish". It is exactly wrong for the handful of walks about something
that leaves **by itself**. The line at the foot of the canvas goes six seconds
after it arrives whether the app is busy or not, and an app with nothing left to
do is quiet in a tenth of a second, so an ordinary `wait` of eight seconds comes
back having proved nothing about the six. That is a walk that reads green while
the thing it was written to check never happened.

`onTheClock` spends the whole number instead:

```json
{ "do": "wait", "seconds": 7, "onTheClock": true }
```

**Box the clock in from both sides.** One wait plus one claim only ever catches
half of what can go wrong. A notice that stopped fading fails "it has gone by
seven"; a notice cut from six seconds to one passes it comfortably, because by
seven seconds it is indeed gone. Both halves need a step:

```json
{ "do": "wait", "seconds": 4, "onTheClock": true },
{ "do": "expectNotice", "says": "Separated" },

{ "do": "wait", "seconds": 3, "onTheClock": true },
{ "do": "expectNotice", "absent": true }
```

Still there at four, gone by seven. `notice-waits-under-the-pointer-walk.json`
is the worked example, and it does the same either side of a pointer resting on
the pill.

Two things to keep in mind when you write one. The seconds are real, so they
come straight off the sweep: use the smallest pair that still brackets the
number, and only in the walk that is genuinely about the clock. And count from
the step, not from the moment the thing appeared — a `snapshot` between the two
can eat a second of the budget, so leave slack rather than picking a bound that
sits right on the edge.

## A step waits for the panel instead of racing it

The dock builds its rows lazily and re-lays them out whenever a section opens
or an effect arrives, so "the control is not there" and "the control is not
there **yet**" used to come back as the same sentence. Six walks failed that
way in the 2026-09-13 sweeps and every one of them passed on its own straight
afterwards. The cure an author had was to write a longer `wait` and hope, which
is a number that is right on one machine on one day.

Three things happen now before any `press`, `expect` or `panelMenu` step gives
up:

- **It keeps looking, for up to two seconds.** Far longer than the dock has
  ever taken to lay itself out, far shorter than a walk's own timeout. The
  failure a walk reports is the LAST one, word for word the message it used to
  fail with, so **a control that has genuinely gone away still fails the walk**
  — two seconds later, naming the same neighbours.
- **A press scrolls to its target.** If the control is in the panel but below
  the fold, the press scrolls until it is where a press can land, exactly as a
  person does. A walk no longer has to say `reveal` first, which is what went
  stale every time the dock grew a section: four walks were failing on that
  alone when this was written. The log says the distance, so a panel that has
  started needing a scroll where it did not before is visible rather than
  quietly absorbed.
- **A press waits for the control to settle.** A press is real mouse events
  posted to the app's queue, and AppKit works out what they landed on when it
  DELIVERS them. A control measured mid-relayout is a control the press misses:
  the event arrives, the panel has slid, and the click lands on whatever moved
  into that spot. Settled means two things at once — the box has read the same
  two looks a frame apart, AND the app was quiet over that same stretch. Either
  alone lets a press through that changes nothing: a box can sit perfectly
  still while SwiftUI is part way through replacing the view behind it, which
  is how the walk that folds an effect and opens it again pressed a chevron,
  watched nothing happen, and read the same chevron back unchanged one run in
  six. A control that never settles is pressed anyway, at its last known place,
  with the log saying `never settled` — a busy machine should not read as a
  broken walk.

All three show up in the press's own log line when they cost anything:

```
[30 press] "Slider" in Border 2, Width at window (1079, 218), one click at 12%
across it; scrolled 46pt to reach it; mainBusy 68.9ms over 288 passes...
```

`reveal` is still a step, and still worth writing when the POINT of the walk is
that something needed scrolling to. It is no longer something a walk has to
remember.

A `scrollPanel` keeps looking for the row it scrolls FROM the same way, and it
now scrolls in rounds rather than in one turn. A lazily built list only has as
much length as it has built, so one big turn stops at a content size that is
still growing: scrolling a hundred and twenty layers by -4000 landed about a
third of the way down roughly one run in three.

### Why the Add Effect plus went nameless

The plus on the Effects header has no words on it, so a walk opens it by the
name SwiftUI hands the underlying `NSPopUpButton` through `.accessibilityLabel`
— which is what `PlaytestPanelMenu.title(of:)` reads. SwiftUI pushes that label
onto the AppKit control as part of reconciling the representation, and the
control exists before that happens. So for the first frames of a relayout the
plus is genuinely there, right size, right tooltip, and answering to no name at
all, which is how a walk came to be told there was no such menu in a window the
menu was plainly in. Nothing is wrong with the button: the step just has to
look again, which it now does.

Looking again only works if the relayout ever finishes, and on a locked screen
it does not: nothing is reconciled because nothing is drawn, so the plus stays
nameless for as long as the walk is willing to wait. That is why a locked screen
is now refused outright rather than waited out — see below.

## Answering a question the app asks

The app stops and asks before it does something it cannot take back: *Turn
“Rectangle” into a path?*, *Turn “Rectangle” into a picture?* A walk answers
with ⏎, the way a person does:

```json
{ "do": "key", "key": "return" }
```

For a year that press did nothing at all, and said nothing about it. The reason
is small and worth writing down, because nothing about it is visible from the
walk. **A question sheet's default button carries no key equivalent of its
own.** Cancel gets a real Escape, but Return is wired through
`NSWindow.defaultButtonCell`, and AppKit presses that only for the KEY window.
The probe is hardly ever the active app: it runs with its window offscreen, and
on a locked Mac it cannot be active at all. No key window, no match, and the
press evaporated.

Printing the sheet's buttons mid-walk on 2026-09-16 settled it:

```
Turn Into Path|ke="" ; Cancel|ke="␛" ; DEFAULTCELL=Turn Into Path|ke=""
key=false appActive=false
```

The sweeps agree about when it started. `turn-into-a-path-walk` came back `ok`
on every run up to 2026-09-14 16:19 and FAILED at 00:09 the next morning — the
first sweep after the Mac locked at 20:46. Nothing in the app changed. The app
stopped being frontmost.

Two things come out of that:

- **⏎ now presses the default button itself** when AppKit will not, so a walk's
  answer means the same thing whether or not anyone is looking at the screen.
  The log names what took it: `return taken by the default button "Turn Into
  Path"`.
- **A ⏎ or ⎋ that leaves the sheet standing FAILS the step.** Silence here was
  worse than a failure: `turn-into-a-picture-walk` answered its question with
  ⏎, the sheet stayed up, every `describe` after it was false, two renders
  taken either side of the "turn" came back byte-identical, and the walk went
  green. The step now says so and names the button to press instead:

  ```
  return did not answer the sheet: it is still up, so nothing after this step
  is evidence about the app. The press was taken by window; the sheet's default
  button is "Turn Into Path" and it is live. Press the button by name instead —
  { "do": "press", "control": "Turn Into Path", "in": "Sheet" }
  ```

Pressing the button by name still works and is the right thing when the walk
means to prove the button's WORDING, or to choose the button that is not the
default:

```json
{ "do": "press", "control": "Turn Into Path", "in": "Sheet" }
```

## Where a walk starts from

The probe keeps its settings between runs on purpose: that is what a person's
app does. A walk says what it needs forgotten in its `setup` block, and
whatever it changes is put back when the run ends, pass or fail, so the ORDER
of the walks in a sweep does not change their answers.

Two things make that guarantee thinner than it looks, and both are worth
knowing before writing a walk:

- **A walk only forgets what it names**, and 225 of the 405 walks name nothing.
  Those inherit whatever the machine was last left in — the shape style, the
  open sections, the dock's width. Write `"forget": ["all"]` to start from a
  machine that has never run Photonz, which is what most walks want and what
  none of them could say in one word before:

  ```json
  { "setup": { "forget": ["all"] }, "steps": [ ... ] }
  ```

  Naming areas one by one still works and is right when a walk is ABOUT
  something being remembered.

- **Which release the probe runs is a setting too**, and no walk declares it. A
  probe left on Current ran every walk afterwards against an app with a
  different right hand panel, reporting pass and fail as confidently as ever.
  `Scripts/probe-app.sh` now pins `experiments.release` to `next` before every
  launch, because every walk is written against Next. The first line of every
  `log.json` says which release the run was on; believe it over any assumption.

## Reading the cost of a step

A `click` resets a meter on the main run loop; the click's own log line and
every `wait` after it report `mainBusy <total>ms over <n> passes, longest
<ms>`: how long the main thread has been busy since the click, in how many
run-loop passes, and the longest single pass. The harness's own work
(describing the editor, rewriting the log) is subtracted, so the numbers are
the app's. The one to watch is **longest**: a pass over 16ms is a frame the
app did not draw, which is what "sluggish" means to a person clicking. Read
the `wait` line that follows the click, since the click line stops counting
50ms in. `Scripts/playtest/select-click-perf-walk.json` builds a scene with
nested groups and component copies and clicks through it; it is the guard on
selection latency (numbers from 2026-09-03 in its commit).

## Things to know

- **The probe remembers its settings between runs** (the last Measure mode,
  the style popover, flags). Say what you want (`measureMode`) instead of
  assuming a fresh state, or the walk changes with whoever ran last. When the
  walk itself CHANGES one of those settings, or reads one it never set, name it
  in the walk's `setup` block (above) so it starts from the same place every
  time.
- **The Library shelf remembers its tab, so a walk says which shelf it wants.**
  `showLibrary` opens the Library on whatever scope it was last left on, which
  is what a person wants and what a walk cannot rely on: the search box is
  labelled per scope ("Search media", "Search components"), so a walk that
  opens the Library and then focuses one of those passes or fails depending on
  what ran before it. Use `showMediaShelf` or `showComponentShelf` instead,
  which open the Library AND put it on that shelf. `PlaytestWalkShelfTests`
  reads every walk in this folder and fails the suite when one reaches for a
  scope's search box without asking for that shelf first, so this cannot come
  back. Keep `showLibrary` for walks that only care that the shelf is on
  screen, or that make a component or save a style first (both move the shelf
  to their own scope on their own).
- **Which shortcuts a walk can press, and why the rest cannot.** Two kinds,
  and the line between them is sharp:

  - **App-level shortcuts really work.** Capture, New Window, Open — anything
    that acts on the app rather than on a focused window. A `shortcut` step
    presses one for real and the walk can watch what it did: ⇧⌘N opens a
    second window and the next `menus` step lists it.
  - **Window-scoped shortcuts cannot be pressed at all.** ⌘Z, ⌘C, ⌘N, the
    align chords: everything in `EditorCommands` that targets the focused
    editor. A `shortcut` step FAILS on one and says so; use an `action` step
    for the outcome.

  The reason is one fact with a long shadow: **macOS will not let a
  script-launched background process take focus.**
  `NSApp.activate(ignoringOtherApps:)`, `makeKeyAndOrderFront` and
  `becomeKey()` were each tried on 2026-09-03, with the window visible and
  with it hidden, and every one left `isActive` and `keyWindow` untouched. No
  focus event ever arrives, so SwiftUI never re-evaluates the `Commands` body,
  so the menu bar stays frozen at the state it was built in at launch — when
  no editor existed. Every window-scoped item is dimmed for the whole walk
  with a **nil target and a nil action**, and forcing `isEnabled` back on does
  not help: there is nothing behind the item to run. (Proven by printing the
  live values into the Undo item's own title mid-walk, which came back reading
  the launch-time values.)

  So a `key` step's old "taken by menu" was never a pass. It names the item
  and says outright when nothing is behind it, **however the press was
  routed** — which is the whole point, because a dead item does not take the
  press at all: `performKeyEquivalent` returns false for it and the press
  falls through, so the line used to read a bare "command+z taken by responder
  chain". It now reads:

  ```
  command+z taken by responder chain (Edit ▸ Undo carries this chord, but that
  item is dimmed and empty, so the MENU did not run: … use an `action` step.)
  ```

  Use `shortcut` when you want that to be a failure rather than a log line.

  What this means for undo: a walk proves undo WORKS with `action` (draw, then
  `{ "do": "action", "action": "undo" }`, and watch `layers` and `canRedo` in
  the log). It cannot prove ⌘Z is wired to it. `Scripts/playtest/undo-shortcut-walk.json`
  walks the whole story end to end.

  **⌘Z after clicking something in the right hand panel is not a bug, and it
  has now been chased twice.** A walk presses a panel switch, presses ⌘Z,
  reads the switch unchanged, and it looks as though the panel broke undo. It
  did not: the identical walk with NO panel press anywhere does the identical
  nothing, because no walk can press ⌘Z at all. What a walk CAN check is that
  the panel change is undoable, and it is: `canUndo` stays true across the
  press and an `action` undo puts the switch back.
  `Scripts/playtest/panel-change-can-be-taken-back-walk.json` holds exactly
  that, with the dead ⌘Z in the middle so the log says why.
- **A letter typed into a panel field is typing, and a walk sees that now.**
  A plain letter pressed while one of the right hand panel's boxes has the
  keyboard goes into the box. It does not fire the tool letter that character
  also carries: T does not pick up the Text tool and X does not swap the fill
  colours. `Scripts/playtest/typing-in-a-field-walk.json` is the walk that
  holds it, and it ends by letting the field go and pressing T again, so it
  also proves the shortcut still works where it should.

  Holding shift changes nothing: ⇧M puts a capital M in the box and leaves the
  selection tool alone, even though ⇧M cycles it everywhere else.

  A walk used to report the opposite, and that was the walk being wrong, not
  the app. Fixed on 2026-09-08. AppKit decides "typing, not a shortcut" before
  any key equivalent is offered, and a `key` step was offering them by hand and
  skipping that rule. It now applies the same rule: a field editor holding the
  keyboard, nothing but shift held, and a press that would put a character in
  the box means the press is typing, and the log line says `taken by the field
  being typed in`.

  Three conditions, and the last two are the ones a walk trips over. A press
  carrying command, option or control is untouched, because ⌘C over a field
  really is the shortcut. Shift is not one of those: shift is how a capital
  letter gets into a name field, so it counts as typing. ⏎ and ⎋ are shortcuts
  even mid-edit: a sheet with a text field in it answers Return with its
  default button while the caret is still in the box, so Return, Tab, Escape,
  the arrows, delete and the function keys all go on being offered to the key
  equivalents. Only a letter, a digit or a mark is typing.

  This was settled on the real app rather than argued: `--shortcut-diag` (below)
  ran it in a probe that was active with its window key, and the same presses
  that fired the Text tool, the fill swap and the selection cycle with nothing
  focused went into the W box and fired none of them once the box had the
  keyboard.
- **`--shortcut-diag` answers "is this a shortcut or is this typing" on the real
  app.** A walk cannot: it never gets the front, and it offers key equivalents
  by hand. This launches normally instead, brings the app forward, puts the
  keyboard in the panel's W box and presses the key three ways — through
  `NSApplication.sendEvent` the way the run loop hands over a real press,
  through CoreGraphics into our own process, and the way the harness does it —
  then says for each one whether the letter landed in the box and whether the
  shortcut ran. It presses each key with nothing focused first, as the control
  that proves the press can fire the shortcut at all. It covers T, X and ⇧M, so
  it answers for a plain letter and for a shifted one.

  ```bash
  Scripts/build-app.sh --probe
  open -a "$PWD/dist/Photonz Probe.app" \
    "$PWD/Tests/PhotonzRenderTests/Fixtures/settings-pane-2x.png" --args --shortcut-diag
  cat /tmp/photonz-shortcut-diag.txt
  ```

  It quits the probe when it is done, and its first line says whether the app
  actually got the front: if it did not, throw the reading away. The
  CoreGraphics press has never arrived in any run so far, so read that line as
  "no answer", not as "no shortcut". Lives in
  `Sources/Photonz/Playtest/ShortcutDiag.swift`, probe only.
  **It takes the front, so it is the one thing here a person sitting at the
  machine will notice.**
- **A `menus` step reads titles exactly and dimming only loosely.** Reading
  our OWN menu bar needs no permission, so titles, order, shortcuts and
  submenus are exact and an audit can quote them. What is greyed out is a
  different matter, and so is the checkmark on any window-scoped setting: the
  probe's menu bar is frozen at its launch state for the whole walk, for the
  reason above, so both read as they did before any document existed. So the
  log says the bar is frozen and stops marking things dimmed. App-level items
  ARE live, so a checkmark on one of those (Capture ▸ Show History) can be
  asserted with `checked` and is exact. Reading ANOTHER app's menus is the
  thing that needs an Accessibility grant; nothing in a walk does.
- **The capture overlay has its own check, not a walk.** ⇧⌘4's overlay covers
  every display and owns the pointer, so no walk can reach it.
  `Scripts/probe-app.sh --no-build` then
  `open -a "dist/Photonz Probe.app" --args --capture-diag` runs it once and
  writes `/tmp/photonz-capture-diag.txt`: how long from starting a capture to
  the screen being dim (in another tool's pixels and in the window server's own
  sharing state), whether the frozen picture underneath is the true screen or a
  photograph of our own dim, whether a window's drop shadow survives the capture
  API the freeze uses, and a real screenshot of a drag in flight at
  `/tmp/photonz-capture-diag-drag.png`. It quits the probe when it is done.
  **A locked screen invalidates the whole run** — every capture comes back as
  the desktop picture — and the first line of the report says so.

  The shadow line puts two windows of its own on screen (a grey backdrop with a
  white card floating over it) and reads the band of backdrop just under the
  card against a band far enough below to be clean, through the old capture path
  and the freeze's new one. It has to supply its own window because a shot of an
  empty screen cannot tell "the shadow is missing" from "there is nothing to
  cast one", which is how an earlier run left the question open. When the old
  path finds no shadow either the line says INCONCLUSIVE rather than guessing,
  which is what a locked screen produces.
- **Glass and vibrancy do not render offscreen**: a snapshot shows the
  window's content, not the system's translucency. A toast comes out as its
  words with no pill behind them, and the tinted band a material would lay over
  the window is missing. The capture overlay is not covered either; the walk
  starts at the editor.
- **The properties dock renders offscreen** (fixed 2026-09-07). It did not
  until then: `<name>.png` drew the canvas and the tool bar and left the dock's
  whole column empty, so two snapshots either side of a `scrollPanel` came back
  byte for byte identical. AppKit's recursive draw does not reach the content of
  a SwiftUI `ScrollView`, which is the dock and every list inside it, so
  `snapshot` now draws each scroll view's clip view on its own and composites it
  where it sits, plus the title bar (a sibling of the content view, so the
  traffic lights and the panel toggle were missing too) and the window's own
  background underneath. Anything judged by colour still reads `<name>-sc.png`;
  see the next point. One artifact survives: at a section boundary the panel can
  show a clipped sliver of the helper line belonging to the section below, which
  the screen never shows. That is SwiftUI's own direct draw, not the compositing
  — it lands outside every scrolling region the harness paints.
- **The offscreen render gets some colors wrong.** It resolves each layer's
  colors on its own, and a plain tool button has come out pure black on the
  dark bar while its neighbour came out pure white. Never judge brightness,
  weight or a disabled look from `<name>.png`; use `<name>-sc.png`, which is
  the real picture. It is only written when the probe holds Screen Recording
  (the harness preflights and never prompts), and the log's `capture` line
  says whether it was. You do not have to guess before a walk:
  `Scripts/probe-app.sh` prints a `Grants:` line on every launch saying whether
  the probe may record the screen, from the file the probe writes about itself
  at launch (`Sources/Photonz/Playtest/ProbeGrants.swift`).
- **A capture that could have been taken and was not FAILS the walk.** Until
  2026-09-15 a refused capture was a log line and nothing else: the walk stayed
  green, the offscreen drawing was written under the name an audit copies, and
  two mornings of audits shipped drawings of the window in place of the window
  with nothing in the run to say so. Now every attempt is on the ledger
  (`PlaytestCaptureLedger`, unit tested in PhotonzCore), and a refusal with no
  excuse ends the walk `failed` naming the steps that went unphotographed. The
  two excuses are the ones the app did not cause: the screen was locked, so
  macOS refuses every capture there is, or the probe holds no Screen Recording
  grant, which only a person can give. A refusal also DELETES any `<name>-sc.png`
  an earlier run left, because the output folder is overwritten rather than
  emptied and a stale photograph is worse than none.
- **A window nobody can see cannot be photographed, so it is shown for the
  shot.** A walk holds its window at zero alpha so a person at the machine sees
  nothing, and the compositor keeps nothing for a window at zero alpha: asked
  for one, ScreenCaptureKit hands back a blank rectangle. Nearly every walk is
  unaffected, because opening a document reveals the window again after the
  walk hid it and it is at alpha 1 by the time any picture is asked for. The
  one that was not is the EMPTY editor — the only window a guide about getting
  a picture in can point at — which is hidden before anything reveals it, and
  whose `-sc.png` was a blank rectangle until 2026-09-17. Showing it, drawing
  it and hiding it again does not help; what is photographed is what the window
  is worth right now. So `screenCapture` shows a still-invisible window for the
  length of one photograph and puts it straight back, and says so on its log
  line ("the window was still invisible, so it was shown for the one shot").
- **`done.json` says what got photographed.** `captures` lists the `-sc.png`
  files by name and `capturesSaid` puts it in one sentence, which is what
  `Scripts/playtest.sh` prints as its `Window captures:` line. Read that line
  before writing an audit: it is the difference between shipping the app and
  shipping a drawing of it.
- Keep the probe quit when you finish. `Scripts/playtest.sh` does that unless
  you pass `--keep`.
- Never point this at `dist/Photonz Dev.app`. It would not act on a script
  anyway, and rebuilding it ends someone's session.


## Reading how a modelling gesture feels: `modelerGesture` with `measureFrames`

`measureFrames: true` moves the pointer once per display refresh for `seconds`
and logs what the view delivered: the time from frame to frame (middle, 95%,
99%, worst, dropped), the longest gap between two moves reaching the app, and
how long each move held the main thread. Two gestures exist only for this:

- `leftDrag`, the tool in hand's own drag. With a sculpting brush in hand the
  line goes on: how long picking up and letting go took, how long after letting
  go the stroke landed and the longest gap between refreshes meanwhile, how
  long dabs took to lay and to draw, how far the mark ran behind the hand, and
  how long landing held the main thread.
- `hover`, the pointer moved with no button down.

Take such numbers on a release build with nothing else running. A rare single
frame of 30 to 50 ms is the Mac's: a model of 6,240 triangles shows it as often
as one of two million when the two are measured in turn, with every thread
waiting for the window server. So measure a small model in turn with yours
before chasing one. `Scripts/perf/pass-profile.sh <walk>` says what a long pass
in a gesture did or waited for (its `--waits`). The speed of
the brushes alone, with limits, is `Scripts/perf/sculpt-bench.sh`.

### Whether what is over the model moves with it: `glued`

```json
{ "do": "modelerGesture", "gesture": "scroll", "at": [640, 430], "by": [110, 40],
  "seconds": 0.8, "glued": ["picks", "cube"], "withinPoints": 1 }
```

films the window while the model is turned, then holds the camera at 61 places
along the same way and films those at rest. Each moving frame is matched to the
rest twice, once by the model and once by each mark, and the distance between
the two answers is how far the mark was off the model on the glass, in points.
The log says the worst, the middle and how many frames were a point or more
off; `withinPoints` fails the step over that, saying DRIFT FROM THE MODEL.

- `picks` is anything blue (picked, hovered), `measure` anything red (the
  size being drawn, the snap hint, what the eraser would take), `dots` anything white (corners, cage
  points), `cube` the view cube. The model is told by its GREEN, so give it
  `"color": "#22A83C"`, in dark, with the axes and the grid put away.
- Keep it under a second (the window server films a longer one thinly), `by`
  about 110 points, and what is watched on screen all the way round.
- `atHz: 60` moves the hand on every other refresh. The display still runs at
  its own rate.
- It needs the probe's Screen Recording grant. On a locked screen nothing can
  be filmed: the gesture runs and the log says the marks were not filmed.
- It reads to about 0.4 points. Fine dashes read worse at a single place; what
  is late is off one way going and the other way coming back, what is misread
  is off the same way both times. `/tmp/photonz-glue.json` has every frame.

What is drawn over the model belongs in the scene (`ModelerMarkLayer`,
`ModelerStageOver.swift`), never in a view over it: `ModelerOverlayGlueTests`
says so of the source, and `modeler-surfaces-by-hand-walk` films it.

## A hand's pace: `seconds` on pointer steps

`drag`, `move`, `click`, `pinch` and `modelerGesture` take `seconds`: how long
the hand takes over the step. The pointer then glides to where the step starts
and travels along `HandGlide` (PhotonzCore): one move a frame at 60 a second,
easing out of rest and into the landing along a slight bow, and never more than
40 points between two frames (a glide too fast for that is given more frames).
A drag's own travel takes `seconds`; the trip to its start goes at a hand's own
pace for the distance (`HandGlide.travelSeconds`, a quarter second for a short
hop, about a second for the width of a screen). A two finger gesture eases its
fingers over `seconds`.

While a take rolls (`filmStart`), every pointer step travels this way whether
it says `seconds` or not, `press` and `windowClick` included (the drawn pointer
goes to the control and presses it), because a viewer sees a jump. Outside a
take, a step with no `seconds` lands at once, as every walk always has.
