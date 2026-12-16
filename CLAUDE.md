# Photonz — repo rules

Photonz is a native macOS (arm64, macOS 26+) photo/screenshot editor. SwiftUI shell, Core Image/Metal rendering, pure-Swift document model. It must feel like a built-in macOS app: Liquid Glass surfaces, fluid animations, zero jank.

## Session startup — read these first, nothing else

1. `docs/plan/overview.json` — phase list and statuses. Find the phase marked `in_progress`.
2. `docs/plan/phase-N.json` — only the active phase file(s). Do NOT read other phase files unless the task requires it.
3. `docs/design/overview.md` — one-page architecture summary. Deeper design docs exist per area; read only what the task touches.

## Plan maintenance protocol (every iteration)

- When you start a task: set its status to `in_progress` in the phase file.
- When you finish a task: set `done`, fill in `notes` with anything a future session needs (gotchas, decisions, file locations).
- When a phase completes: set it `done` in both the phase file and `overview.json`, and set the next phase `in_progress`.
- Append a dated entry to `docs/progress/log.md` at the end of every working session: what changed, what's next, any open questions.
- If scope changes, edit the plan files — the plan is the source of truth, not chat history.

## Quality bar — non-negotiable

- **TDD**: write or update tests BEFORE implementation for all `PhotonzCore` and `PhotonzRender` work. UI work in `Sources/Photonz` is exempt from test-first but logic must be pushed down into testable core modules.
- `Scripts/test.sh` must pass before every commit. Never commit with failing or skipped tests.
- `PhotonzCore` must stay pure: no AppKit/SwiftUI/CoreImage imports. CoreGraphics types only. Everything Sendable, value-typed, Codable.
- No force unwraps in `Sources/PhotonzCore` or `Sources/PhotonzRender` (tests and scripts are fine).
- Swift 6 strict concurrency must stay clean — no `@preconcurrency` band-aids without a comment explaining why.
- Performance is a feature: renderer changes need a perf note in the PR/commit description if they touch the composite path. Target: <16ms re-render for a 12-megapixel document with 10 layers.

## Build & test commands

| Action | Command |
| --- | --- |
| Run tests | `Scripts/test.sh` (wrapper handles CommandLineTools quirks; plain `swift test` only works with full Xcode). About 2 minutes on this Mac with the build warm (123 to 128 s on 2026-10-30, 14,756 tests): with no arguments on a Mac of eight cores or more it builds once and runs four `swift test` processes side by side (the `.serialized` suites, PhotonzCoreTests, the suites `Scripts/test-weights.tsv` weighs at 10 s or more, and the rest), each with its own thread pool, then the stopwatch suites (every `.serialized` suite named `...PerfTests`) on their own, three at a time, once the rest has finished, so a speed budget is never read while the rest of the suite competes for the cores. A new speed budget goes in such a suite and is judged against a ruler taken beside it (`MachineSpeed.swift`, `PerfClock.swift`), never against a flat millisecond count; any argument of your own, or `PHOTONZ_TEST_ONE_RUN=1`, makes it one run. `--shard K/N` runs one of N slices that together are exactly the whole suite: GitHub's CI and release run three at once on three runners, about 6 to 8 minutes each (`Scripts/test-weights.sh` re-measures the suite weights the slices are dealt by). It runs tests in parallel on three quarters of the cores and no more: from macOS 27 a run with every core busy parks in the Mac's text recogniser and HEIF writer, so do not lift `SWT_EXPERIMENTAL_MAXIMUM_PARALLELIZATION_WIDTH`. A test that takes over ten seconds on its own should share its expensive setup across its suite or use a smaller input. A run that DIES on signal 10 or 11 is almost always a half-rebuilt `.build` rather than a bug: the wrapper says so, throws `.build` away and runs again, and tells you if it dies the same way twice, with the crash report's frames. On GitHub it runs the slice again on the SAME build instead (a cold build there is 19 minutes): green with a warning naming the crash, or red naming it. A run that prints nothing for 3 minutes while its helper uses no CPU is PARKED, not slow: the wrapper samples it, names the tests it sat in, stops it and exits 4 |
| Debug build | `swift build` |
| App bundle | `Scripts/build-app.sh` → `dist/Photonz Dev.app` (dev variant: own bundle id `….photonz.dev`, coexists with the release app; `--release`/`--dmg`/`CODESIGN_IDENTITY` produce release-named `dist/Photonz.app`) |
| App + DMG | `Scripts/build-app.sh --dmg` |
| Run the app | `open "dist/Photonz Dev.app"` |
| Run the app *as an agent* | `Scripts/probe-app.sh [file]` → builds and launches `dist/Photonz Probe.app` (`….photonz.probe`). Unmanned runners use this, never the dev app — see below |
| Full walk sweep | Not yours to run: it is about 1320 walks and about 465 minutes, 46 times the 600s ceiling on an agent's background work. `queue/bin/sweep.sh request "<why>"` puts it on the pile; the loop runs the full set at most once every three days, and a rotating check (at most every four hours) after a task that lands code, asked for or not (`queue/bin/sweep.sh schedule`). `Scripts/playtest-all.sh --no-build <name-fragment>` runs just the walks you touched, in seconds |
| Where the loop's day went | `queue/bin/loop-day.mjs` (add `--hours 48`): the share of wall clock spent building, sweeping and idle |
| Scripted playtest | `Scripts/playtest.sh <walk.json>` → drives the probe editor from a JSON script (keys, clicks, drags), writes offscreen renders + `log.json`. Probe-only, compiled out of release. See `docs/design/playtest-harness.md`; example: `Scripts/playtest/redline-walk.json` |
| Regenerate icon | `swift Scripts/make-icon.swift` (only when intentionally changing it) |

### How often the whole walk set runs

Asking for a sweep does not start one. Runners ask after every task, and while
every ask started a whole-set run the loop spent most of its life re-running
walks: thirteen runs in twenty four hours on 2026-09-21, 835 minutes of a 1440
minute day, 58 per cent of its wall clock against 41 per cent building
(`queue/bin/loop-day.mjs --hours 24`).

The schedule now:

* **The full set runs at most once every seventy two hours**, so every three
  days, and only when code has landed since the last one (once a day until
  2026-11-05, when the user cut it: about five tasks were done a day and a
  whole set had grown to five or six hours). Requests pile up in between and
  the next run serves them all.
* **The loop runs NO walk sets since 2026-12-16**, neither the whole set nor
  rotating checks (the user: "this is the absolute largest waste of time and
  tokens. 7 1/2 hour test run is not acceptable"). `queue/bin/go-loop.sh` skips
  both unless `PHOTONZ_WALK_SWEEPS=1` / `PHOTONZ_ROTATING_CHECKS=1`. A runner
  still runs the walks it touched (`Scripts/playtest-all.sh --no-build
  <name-fragment>`). The task walk-testing-takes-minutes-not-hours-a-lean-set replaces
  the set with a lean one. Everything below describes the old schedule.
* **In between, after a task that lands code, a rotating check**, at most one
  every four hours: about ten
  minutes of walks, made of the end-to-end walks every check runs
  (`an-editing-session-walk`: a whole video edit at Next defaults, failing on
  any blank frame while it plays), every walk whose script changed since the
  last check, and the next chunk of the set, carrying on where it stopped, so
  the rotation works through the whole set in ten minute pieces between runs.
  Each walk is planned at its own recent time, so a check holds about thirty
  quick walks or two or three slow Ask ones, and at six checks a day a lap of
  the set takes about eleven days (measured 2026-11-22; `queue/bin/sweep.sh
  schedule` prints today's number): most walks are answered by the whole set
  first. Changed walks take at most half a check and the rest wait for the
  next one.
* **A check stopped on the clock keeps what it finished.** The rotation moves
  on past the walks it answered, the walk it was in and every one after it run
  first next time, and a changed walk it never reached is carried over. Until
  2026-11-22 a stop moved nothing, so the next check ran the same slow Ask
  walks and was stopped again: the rotation sat at walk 157 for two days.
* **A rotating check is not a sweep.** It never closes the standing walk task,
  and thirty walks passing is never the state of seven hundred. A walk it finds
  broken lands on a task the same day: onto the open task that owns it (it said
  so with `queue.mjs walks`, or its words name the walk), otherwise onto the
  standing walk task, which the check opens if none is open. An owner blocked
  on one of your cards does not count, since no runner claims it until the
  card is answered: the standing task takes that walk as well. At most one new
  task per check, naming only the walks it saw fail
  (`queue/bin/sweep-slice-record.mjs`, drilled by
  `queue/bin/slice-owner-drill.mjs`).
* **A whole-set run that is stopped part way picks up where it stopped, code
  landed or not.** When the person comes back and the run is put down, the next
  one runs only the walks it never answered, the ones it saw fail, any whose
  script changed since and any whose answer is over three days old, as soon as
  the Mac is free again (rotating checks carry on until then), and the parts are
  written down as one run of the set that can close the standing walk task once
  every walk has an answer inside one three day window. Until 2026-11-21 landed
  code threw the stopped run away, and six runs in a row were (5 to 20
  November). `queue/bin/sweep.sh status` says on its `Answers:` line how long
  since every walk last had an answer (`queue/bin/sweep-resume.mjs`,
  `queue/bin/sweep-answers.mjs`, drilled by `queue/bin/sweep-resume-drill.mjs`).
* **A whole-set run takes 90 minute sittings.** It puts itself down after a
  sitting the way it does for a person coming back, a task runs, and the next
  sitting carries on where it stopped; the fourth sitting of one set runs to
  the end so the set is always answered inside its three day window. Until
  2026-11-26 a run took the whole seven hours in one go and the loop built
  nothing from 01:16 to 08:32 (`PHOTONZ_SWEEP_SITTING_MINUTES`, 0 turns it off).
* **A change every walk touches can jump the floor**:
  `queue/bin/sweep.sh request --now "<why the whole set, right now>"`.

**Landed code is the ask: neither check waits for a request.** Code is
anything under `Sources`, `Scripts`, `Resources`, `Vendor` or the package files;
a commit of only the queue's own files, docs or unit tests starts nothing.
Until 2026-10-02 both checks waited for a request, and runners ask only when
they need the whole set, so seven app commits landed with no walk check at all.

`queue/bin/sweep.sh schedule` prints this, out of the code that runs it
(`queue/bin/sweep-schedule.mjs`), and `queue/bin/sweep.sh status` says why
nothing is running right now.

### Walks run while the person works

Walks drive the probe, and on 2026-09-26 the user could not even type while the
loop tested. The fix landed the same day: a walk never activates the probe,
keeps its windows (sheets, the history strip, toasts, the Welcome window
included) one level under every other app's, never lets them take key, and
reads or picks from a menu without opening it on screen.
`queue/bin/focus-drill.sh` proves it: a stand-in for the person holds the front
while walks run and every walk and step that took a key or covered their window
is named. `--all` measured all 630 walks that evening and every one read clean
or showed only the menu it photographs; its standing set runs after every
rotating check.

So walks and the rotating check run while the person is at the Mac. Only these
still wait for them to step away (`queue/bin/person-at-mac.sh`, HIDIdleTime):

* **a walk that needs the Mac to itself** (93 of them,
  `queue/bin/walk-needs-the-mac.mjs` names the steps): one that PHOTOGRAPHS an
  open menu (an open menu takes every key on the Mac while it is up), one that
  makes a real drag (`windowDrag`, `dragGrip`: SwiftUI starts a drag only in the
  active app, so the probe takes the front for the drag and hands it straight
  back), and one whose setup says `"front": true` (the probe is the active app
  for the whole walk: a live menu bar, clicks SwiftUI takes only in the app in
  front; 27 walks, found on 2026-09-26 when the probe stopped coming forward and
  38 walks went red). It waits a minute of no input (inside a rotating check it
  does not wait, it is skipped and comes round in the whole set), and quits the
  probe the moment input arrives: exit 6, `DEFERRED`, never a failure;
* **`Scripts/probe-app.sh` with no walk**: nothing tells the app a walk is
  driving it, so opening a file brings it to the front like any app;
* **the whole set**: fifteen minutes of absence, and it puts itself down when
  they come back, its request going back on the pile. It runs at most once every three days.

`PHOTONZ_IGNORE_PERSON=1` is for a person running a walk by hand while they
watch. Anything new that puts up a window or panel during a walk is run through
`queue/bin/focus-drill.sh <walk>` and must read `clean`.

### A locked screen stops names, not the app

A scripted walk finds every control BY NAME, and a locked screen takes that name
away. With the login window up, each control is still on screen at the right
size and still carries its tooltip, and the name SwiftUI hands to AppKit comes
back empty, so step after step reports a control missing that is plainly there.

Nothing else about the app stops. On a locked Mac the app still drags, still
lays out, still animates, and a snapshot step still photographs the window for
real. So a walk that never looks a control up by name RUNS on a locked screen
and its answer counts: about half the set does nothing but click points, drag,
press keys, photograph the window and reach panel controls through the app's own
register of them. `redline-walk` ran all 70 of its steps and wrote fourteen real
pictures of the window on a Mac that had been locked for three days. Those runs
report `lockSafe: true` and every picture they leave carries a label saying it
was taken under a lock, because one thing about it is not what a person at the
machine would see: colours can read dimmed. A tutorial card was a second cost
until 2026-09-22, and is not any more: a guide a walk is driving keeps its card
up however buried the window is, and a walk that finds the card missing stops
rather than photographing the window without it. Which step kinds survive and
which do not is
`Sources/PhotonzCore/PlaytestLockSafety.swift`, one list, unit tested.

A walk that DOES look a control up by name is a different matter: it **does not
pass and does not fail**. It reports `status: "locked"`, naming the step that
needs a name and how many of its pictures forcing it would still get, and
`Scripts/playtest.sh` exits 3. `Scripts/playtest-all.sh` carries on to the rest
of the walks and counts the refusals separately.

So a sweep on a locked Mac is a **partial sweep**: it runs the walks a lock
cannot touch, records what they found, files any walk that failed in them, and
says in numbers how much of the set that was and how much was refused. It is
never allowed to read as the state of the walk set, and the request for a full
sweep stays pending until the screen is unlocked. While the screen stays locked
the loop runs that partial at most once per commit, so it does not spend forty
minutes between every pair of tasks re-checking code it has already covered. Every launch
prints the state on its `Grants:` line (`· screen locked`).

Nothing tries to unlock the Mac, and nothing can: a Mac already locked stays
locked until a person logs in. What the loop does do is stop the NEXT lock. It
takes one power assertion when it starts and holds it until it stops, gaps
between sweeps included, so a Mac that is unlocked when the loop starts is still
unlocked in the morning. The `Grants:` line says when that hold is on
(`· the loop is holding this Mac awake`). Until 2026-09-21 only a sweep held it,
for the length of that sweep, and the Mac locked itself in a gap between two of
them and cost 163 of 544 walks on every sweep afterwards. See
`queue/bin/go-loop.sh` (hold_awake) and `queue/bin/awake-drill.sh`.

This is not theoretical. The Mac locked at 2026-09-14 20:46:47 and the sweep at
00:09 reported 115 of 400 walks broken, including all 31 tutorial walks, on
source that had passed every one of them that afternoon. Runners were then sent
to hunt bugs that were not in the app. See
`Sources/Photonz/Playtest/PlaytestScreenState.swift`.

### Three bundles, three owners

`dist/Photonz Dev.app` belongs to **the person working in the app**;
`dist/Photonz Probe.app` belongs to **the unmanned task loop**;
`dist/Photonz.app` is the shipping build. They carry different bundle ids so
each holds its own permissions, settings and menu-bar identity.

Rebuilding the dev app quits whoever is using it, so `Scripts/build-app.sh`
refuses to rebuild the dev bundle while `queue/playtest.lock` exists (override
for your own session with `PHOTONZ_ALLOW_DEV_BUILD=1`, or delete the lock).
**A task runner never rebuilds the dev app**: automation that needs a running
app uses `Scripts/probe-app.sh`, which never touches the dev bundle.

The one exception is the loop itself, between tasks: after a task lands code
under `Sources/`, `queue/bin/refresh-dev-app.sh` rebuilds the dev bundle and
puts it back as it found it, so the user is never reviewing a stale build
(asked for on 2026-09-02). That is safe because the dev cert is stable, so the
Screen Recording grant survives a rebuild. `PHOTONZ_AUTO_REFRESH=0` turns it
off.

### Dev signing & Screen Recording permission (grant once per machine)

Dev builds are signed with a stable self-signed **"Photonz Dev"** cert so macOS
TCC grants (Screen Recording, etc.) survive rebuilds — grant once, never again.
`Scripts/build-app.sh` **auto-creates this cert on the first dev build** (needs
Homebrew `openssl@3`: `brew install openssl@3`); it lives in the login keychain,
so every worktree on the machine shares it. NEVER ad-hoc sign a dev build — that
changes the code identity each rebuild and re-breaks the grant (symptom: the app
shows as granted/on in System Settings but still can't capture). Per machine you
grant Screen Recording once; a new machine re-creates the cert on first build and
you grant once there. If a grant ever gets wedged after signing changes:
`tccutil reset ScreenCapture com.dzearing.photonz.dev`, relaunch, re-grant.

## Architecture invariants

- Pixel data NEVER lives in the document model. Documents hold `ImageRef`s; bitmaps live in `ImageStore` (PhotonzRender).
- Document model coordinates are top-left origin. `DocumentRenderer` owns the flip to Core Image's bottom-left.
- All document mutation goes through `History.perform` so undo/redo stays correct.
- Layer styling (blur, shadow, border, corner radius, opacity) is non-destructive — applied at render time, never baked into pixels.

## Experiments: releases in one binary

Photonz ships `current` (the default, what everyone gets) and `next` (the
next-generation experience) **in the same app**. The user picks one in the
Experiments window and tunes per-release feature flags there. `legacy` is
reserved for the day Next is promoted. Full design:
`docs/design/experiments.md`.

- A release's own code lives in `Sources/Photonz/Releases/<Release>/`, reached
  through `ReleaseExperience` — the ONE switch over `Release` in the app. Never
  branch on the release anywhere else.
- Everything outside `Releases/` is **shared**. A file only moves into a release
  folder when that release genuinely needs it different: copy it in, prefix the
  type with the release name (`NextEditorView`, since it's one module), and
  point that release's `…Experience` at the copy. See
  `Sources/Photonz/Releases/README.md`.
- Smaller differences belong behind a feature flag
  (`Experiments.shared.isEnabled(…)`), not a forked file.
- **Porting rule, one way only.** EVERY change to Current must reach Next. While
  a file is shared that happens by itself; once Next has forked that file,
  carrying the change across by hand is part of the work, and **a Current change
  is not finished until Next has it**. Nothing in `Next/` is ever back-ported to
  Current — Next reaches users by being promoted (Next becomes Current, today's
  Current becomes Legacy), not by leaking.
- Each release owns its own settings namespace (`experiments.<release>.flags`),
  so editing one never disturbs the other.
- The app names itself after its release: Photonz, Photonz Next, and dev builds
  keep their `(Dev)` on the end.
- Model + flag store live in `PhotonzCore` (pure, Codable, tested). The app layer
  owns `Experiments`, the release folders, the dialog, and the window.

## Task queue & go loop (unmanned progress)

`queue/` at the repo root drives an unmanned build loop: tasks by priority
folder, one-click UX decisions, daily digest + triage, all rendered live on the
design dashboard (http://127.0.0.1:8791, Project section). Start or restore
everything with the `go` skill (`/go`). Full design: `docs/design/dashboard.md`
and `queue/README.md`. Queue mutations go through `queue/bin/queue.mjs`, never
hand-edited status files. Queue-driven app work targets the **next** release
unless a task explicitly says otherwise.

## The intake window

The session the user reviews the app from is an INTAKE window, not a place to
write app code: they say what is wrong, you file one queue task per thing and
answer their question in a few sentences. The whole contract is
`.claude/skills/intake/SKILL.md` (`/intake`); the short version is that every
task the user asks for is `p1-high` with `source: user` and a low `seq`, and the
go loop does the building. Infrastructure the loop runs on (`queue/`,
`.claude/skills/`, this file, the loop's scripts and prompts) is still yours to
change directly.

## Releases

Use the `release` skill (`.claude/skills/release/SKILL.md`). Never hand-roll a release: the skill keeps VERSION, CHANGELOG, `site/version.json`, the git tag, and the GitHub release in lockstep.
