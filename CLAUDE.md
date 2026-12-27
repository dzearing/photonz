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
| Run tests | `Scripts/test.sh` (wrapper handles CommandLineTools quirks; plain `swift test` only works with full Xcode). About 3 minutes 40 s on this Mac with the build warm (216 to 224 s in three runs on 2026-12-24, 20,612 tests). It cannot get back to 2 minutes without checking less: the graphics chip draws at full tilt for about 155 s of it, spread over some hundred suites, and the stopwatch suites need 51 s with the Mac to themselves. The engine and the tests are compiled optimised even in the debug build (`Package.swift`), because unoptimised they took 16 minutes. With no arguments on a Mac of eight cores or more it builds once and runs six `swift test` processes side by side (the `.serialized` suites in three, PhotonzCoreTests, the suites `Scripts/test-weights.tsv` weighs at 10 s or more, and the rest), each with its own thread pool, then the stopwatch suites (every `.serialized` suite named `...PerfTests`) on their own, one test at a time, once the rest has finished, so a speed budget is never read while the rest of the suite competes for the cores or the chip. A new speed budget goes in such a suite and is judged against a ruler taken beside it (`MachineSpeed.swift`, `PerfClock.swift`), never against a flat millisecond count; any argument of your own, or `PHOTONZ_TEST_ONE_RUN=1`, makes it one run. `--shard K/N` runs one of N slices that together are exactly the whole suite: GitHub's CI and release run four at once on four runners, dealt by GitHub's own weights (`Scripts/test-weights-github.tsv`: the chip there traces light some 27 times slower than this Mac's), and each CI slice ends by naming its slowest tests (`Scripts/test-weights.sh` re-measures the suite weights the slices are dealt by, in six and a half minutes; `--check` takes 40 s and names any suite over ten seconds that has none). A push that changes only `queue/` or `docs/` runs just the tests that read them (`.github/workflows/records.yml`) and leaves the checks on the last code change alone. It runs tests in parallel on three quarters of the cores and no more: from macOS 27 a run with every core busy parks in the Mac's text recogniser and HEIF writer, so do not lift `SWT_EXPERIMENTAL_MAXIMUM_PARALLELIZATION_WIDTH`. A test that takes over ten seconds on its own should share its expensive setup across its suite or use a smaller input, and one that measures a real light picture's light or colour, never its grain, wears `.filmFrameLight` (a quarter of the samples). A run that DIES on signal 10 or 11 is almost always a half-rebuilt `.build` rather than a bug: the wrapper says so, throws `.build` away and runs again, and tells you if it dies the same way twice, with the crash report's frames. On GitHub it runs the slice again on the SAME build instead (a cold build there was 19 minutes before the code was optimised, and is longer now): green with a warning naming the crash, or red naming it. A run that prints nothing for 3 minutes while its helper uses no CPU is PARKED, not slow: the wrapper samples it, names the tests it sat in, stops it and exits 4 |
| Debug build | `swift build` |
| App bundle | `Scripts/build-app.sh` → `dist/Photonz Dev.app` (dev variant: own bundle id `….photonz.dev`, coexists with the release app; `--release`/`--dmg`/`CODESIGN_IDENTITY` produce release-named `dist/Photonz.app`) |
| App + DMG | `Scripts/build-app.sh --dmg` |
| Run the app | `open "dist/Photonz Dev.app"` |
| Run the app *as an agent* | `Scripts/probe-app.sh [file]` → builds and launches `dist/Photonz Probe.app` (`….photonz.probe`). Unmanned runners use this, never the dev app — see below |
| Probe, quickly | `PHOTONZ_QUICK_PROBE=1 Scripts/build-app.sh --probe` → the same probe from a debug build kept in `.build/quick`: about 45 s after a change where the release build takes 12 minutes or more. For looking at your own change; build the real one before a film, a speed reading or a fresh try |
| Walk check | `Scripts/playtest-all.sh --no-build`: the lean set in `Scripts/walk-check.json`, at most 60 end-to-end walks, minutes long. Since 2026-12-16 the loop does NOT run it between tasks (the user: "can we stop the walk like after every check, just go"; `PHOTONZ_WALK_CHECK=1` turns it back on); run it by hand with `queue/bin/walk-check.sh run`; `queue/bin/walk-check.sh status` says what the last one found. `Scripts/playtest-all.sh --no-build <name-fragment>` runs just the walks you touched, in seconds |
| Where the loop's day went | `queue/bin/loop-day.mjs` (add `--hours 48`): the share of wall clock spent building, walking and idle |
| Scripted playtest | `Scripts/playtest.sh <walk.json>` → drives the probe editor from a JSON script (keys, clicks, drags), writes offscreen renders + `log.json`. Probe-only, compiled out of release. See `docs/design/playtest-harness.md`; example: `Scripts/playtest/redline-walk.json` |
| Regenerate icon | `swift Scripts/make-icon.swift` (only when intentionally changing it) |

### The walk check: a lean set, not a whole set

Walks are for JOURNEYS: a person going through one surface of the app end to
end (editing a picture, redlining, capturing, cutting and exporting a video,
modelling, Ask, tutorials, menus and windows), which no unit test can follow.
Everything else a walk could check (a layout number, a label, a count, the
document after a command, a picture) is a unit or render test in
`Scripts/test.sh`, which runs about 20,000 of them in under four minutes.

The set (run by hand since 2026-12-16, not by the loop) is `Scripts/walk-check.json`: at most 60 walks, each with
the surface it covers and why it is there, and it runs in minutes. The loop runs
it between tasks after any task that lands code (code is anything under
`Sources`, `Scripts`, `Resources`, `Vendor` or the package files), with window
photographs off to save their time, and puts every walk that fails onto the
open task that owns it or onto one standing walk task, the same day
(`queue/bin/walk-check.sh`, `queue/bin/walk-check-record.mjs`, drilled by
`queue/bin/walk-check-drill.mjs`). Committing is the request; there is nothing
to ask for.

Why: until 2026-12-16 the loop ran every walk ever written, 1,337 of them in
about 7.5 hours, every three days in sittings, plus a rotating check in
between. In the 30 days before that it spent about 92 hours of wall clock on
walks and they found about seven real bugs; most failures were walks expecting
an old label, count or order. The user: "this is the absolute largest waste of
time and tokens. 7 1/2 hour test run is not acceptable". The numbers and the
sort of every walk are in `queue/audits/2026-12-16-walk-testing-takes-minutes-not-hours-a-lean-set.json`.

The rules that keep it lean, held by `WalkCheckSetTests` in `Scripts/test.sh`:

* **A new walk only for a new journey**, and it goes into the set in place of
  one, under the ceiling of 60. A walk that checks your own change is a unit or
  render test instead.
* **The walk folder only shrinks** (`folderCeiling` in `Scripts/walk-check.json`).
  The walks not in the set are retired: nothing runs them, they still run by
  name, and to add a journey walk you delete a retired one.
* **Run the walks you touched while you build**:
  `Scripts/playtest-all.sh --no-build <name-fragment>`, seconds each. When you
  change a label, count or order a walk in the set reads, update that walk in
  the same commit.

### Walks run while the person works

Walks drive the probe, and on 2026-09-26 the user could not even type while the
loop tested. The fix landed the same day: a walk never activates the probe,
keeps its windows (sheets, the history strip, toasts, the Welcome window
included) one level under every other app's, never lets them take key, and
reads or picks from a menu without opening it on screen.
`queue/bin/focus-drill.sh` proves it: a stand-in for the person holds the front
while walks run and every walk and step that took a key or covered their window
is named. `--all` measured all 630 walks that evening and every one read clean
or showed only the menu it photographs.

So walks and the walk check run while the person is at the Mac. Only these
still wait for them to step away (`queue/bin/person-at-mac.sh`, HIDIdleTime):

* **a walk that needs the Mac to itself** (93 of them,
  `queue/bin/walk-needs-the-mac.mjs` names the steps): one that PHOTOGRAPHS an
  open menu (an open menu takes every key on the Mac while it is up), one that
  makes a real drag (`windowDrag`, `dragGrip`: SwiftUI starts a drag only in the
  active app, so the probe takes the front for the drag and hands it straight
  back), and one whose setup says `"front": true` (the probe is the active app
  for the whole walk: a live menu bar, clicks SwiftUI takes only in the app in
  front; 27 walks, found on 2026-09-26 when the probe stopped coming forward and
  38 walks went red). It waits a minute of no input (inside the walk check it
  does not wait, it is skipped and tried again at the next check), and quits the
  probe the moment input arrives: exit 6, `DEFERRED`, never a failure;
* **`Scripts/probe-app.sh` with no walk**: nothing tells the app a walk is
  driving it, so opening a file brings it to the front like any app;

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

So a walk check on a locked Mac is a **partial check**: it runs the walks a
lock cannot touch, records what they found, files any walk that failed in them,
and says how many were refused. Every launch prints the state on its `Grants:`
line (`· screen locked`).

Nothing tries to unlock the Mac, and nothing can: a Mac already locked stays
locked until a person logs in. What the loop does do is stop the NEXT lock. It
takes one power assertion when it starts and holds it until it stops, gaps
between tasks included, so a Mac that is unlocked when the loop starts is still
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
