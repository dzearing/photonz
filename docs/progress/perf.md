# Render performance baselines

Product target (CLAUDE.md): **<16ms** re-render for a 12-megapixel document with 10 layers.

Benchmark: `RenderPerfTests.renders12MPTenLayerDocumentWithinBudget` — 4000×3000 base
plus 9 layers covering every content type and the expensive style paths (corner radius +
shadow, rotation + border, gaussian blur, screen blend, two text layers, arrow, rectangle,
multiply highlight). One warm-up render, then median of 10 timed runs. Re-run with
`Scripts/test.sh` and look for the `[perf]` line.

| Date | Commit/state | Median | Min | Max | Machine | Notes |
| --- | --- | --- | --- | --- | --- | --- |
| 2026-06-12 | End of phase 1 (tasks 1.1–1.6 in place) | 45.5ms | 40.4ms | 48.0ms | arm64 mac, CommandLineTools build | First baseline. ~3× over the 16ms target; optimization deferred to the phase 7 perf pass. Suspects: per-render CGImage→CIImage re-wrapping, no caching of rasterized text/annotation layers, full-canvas annotation rasterization on the CPU. |
| 2026-06-12 | Phase 7.4: content cache (text/annotation rasters + CIImage wraps) | 35.7ms | 35.2ms | 39.8ms | same machine | Full cold-graph render. Probe decomposition: a base-only 12MP GPU pass + readback costs ~15ms on this machine, so the full-render path can never hit 16ms — interactive re-renders needed dirty-rect patching. |
| 2026-06-12 | Phase 7.4: dirty-rect incremental path (`renderInteractive`) | **6.7ms** | 6.0ms | 8.2ms | same machine | `interactiveEditReRenderMeetsBudget`: drag-tick re-render of an 800×600 layer in the 12MP/10-layer doc. **Meets the <16ms budget.** RenderScheduler now uses this path; full `render()` (export, first open) stays ~35ms. Unchanged documents return the previous frame for free. |

| 2026-09-03 | Groups draw as one thing (`A group draws as one thing`) | **5.7ms** | 5.3ms | 6.4ms | same machine | `interactiveEditInsideAGroupMeetsBudget`, plain group: dragging a layer that lives inside a group of five in the 12MP/10-layer doc. A plain group passes through, so only the dragged layer repaints and the cost matches the same layers loose (5.4ms). **Meets the <16ms budget.** |
| 2026-09-03 | same | 35.0ms | 34.3ms | 37.1ms | same machine | Same drag with the group STYLED (opacity + shadow). A styled group is one object: its fade and shadow are computed from all of it, so any edit inside repaints the whole group, and in this benchmark the group covers most of a 4000×3000 canvas — i.e. a full render. The budget still holds for edits outside it, and a styled group over a small area repaints only its own area. |
| 2026-09-03 | same | 27.0ms | 26.0ms | 28.3ms | same machine | `renders12MPDocumentWithAGroupOfFiveWithinBudget`: cold full render of the same document with five layers in one styled group, versus 36.3ms ungrouped on the same run. Grouping does not cost extra on the full-render path. |

| 2026-09-04 | Crisp tile at zoom (`renderTile`) | **9.2 / 9.5 / 10.2ms** | 7.5ms | 11.3ms | same machine | `crispTileWhileZoomedInMeetsBudget` at 200% / 400% / 800% zoom on the 12MP/10-layer doc, in a 1600×1000-point window on a 2x display. The tile covers only what is on screen, so its cost is tied to the size of the WINDOW, not the picture: zooming from 200% to 800% costs a flat ~1ms more, because you can see sixteen times less of the document. Added on top of the interactive composite (5.4ms), and only after a 90ms settle, so a drag or a burst of typing never pays for it. **Meets the <16ms budget.** |

| 2026-09-20 | A frame of video (`compositesAFrameOfVideoWithinBudget`) | **17.2ms** composite, **0.02ms** to pick the moment | — | — | same machine | The 12MP/10-layer doc given a six second duration and its nine upper layers cut into one-second clips, composited at a moment of the document's own clock (`PhotonzDocument.drawn(atTimeMS:)`). Two numbers because they answer different questions. **Picking the moment costs 0.02ms**: working out which layers are on screen is list arithmetic over ten layers and it never touches a pixel, so time in the document adds nothing measurable to a render. **Compositing that frame costs 17.2ms** on the cold full-render path, against 26.7ms for the same document with every layer on screen — a frame of video is cheaper than the whole picture precisely because most of it is not on screen at that moment. It is over the 16ms target by the same margin the full-render path has always been over it, and for the same reason: a cold 12MP full render on this machine has a ~15ms floor in the GPU pass and readback alone (see the 2026-06-12 row). Playback will run on the interactive path, which is 5.6ms here, not on this one. |

## 2026-09-20 — what one frame of a real recording actually costs

The row above measures compositing a frame once the pixels are in hand. Playing
a recording has a cost that benchmark cannot see: **the frame has to be decoded
out of the file first.** This is that number, measured on the two recordings
that matter, with the exact generator settings the app uses
(`MovieFrames.swift`: preferred transform applied, half a frame of tolerance
either side, `maximumSize` clamped to the recording's own size).

| Recording | Decode, playing forward | Decode, scrubbing | Composite one clip layer | One frame, end to end |
| --- | --- | --- | --- | --- |
| Tutorial sample, 1280×800, 8s | 7.2ms median, 9.0ms p90 | 7.1ms median | 1.6ms median | **~9ms** |
| Screen recording, 3456×2234, 3.2s | 34.1ms median, 47.4ms p90 | 31.4ms median | 9.6ms median | **~44ms** |

Read plainly:

- **A recording the size of a window plays.** Nine milliseconds a frame is
  inside the 16ms budget with room to spare, and the playhead advances on its
  own real-time clock, so it plays at the 30fps the frame grid is cut on.
- **A full-Retina screen recording does not hold 30fps.** Forty-four
  milliseconds a frame is about 23 frames a second. It is smooth rather than
  stuttery — the clock is real time, so the playhead never drifts and frames are
  dropped rather than queued — but it is not the rate it was recorded at, and
  saying so is the point of this row.
- **Decoding is the cost, not compositing.** Three quarters of it is
  AVFoundation handing over a 7.7 megapixel frame. That is where any work on
  this goes: an `AVAssetReader` reading forward beats a generator seeking, and a
  preview decoded at the size of the WINDOW rather than the size of the file
  beats both. Neither is built; the generator is what one frame of honest
  playback costs today.
- **Nothing of this lands on the main actor.** Decoding runs on `MovieDecoder`,
  an actor of its own, and the playhead's clock prefetches three frames ahead of
  itself while playing, so a slow decode costs that frame's picture and never
  the window's responsiveness.

Method: `swiftc -O` over AVFoundation and CoreImage directly, 122 sequential
frames and 30 random seeks per recording, median and p90 reported. It measures
the app's own code path rather than standing in for it, because both halves —
the generator settings and the one-layer composite — are what
`MovieFrameFetcher` and `DocumentRenderer` actually do.

The interactive benchmark (`[perf] … interactive edit`) is the budget-bearing
number: it is what every drag tick and slider tweak pays. The full-render
number still matters for document open and export, where ~35ms is fine.

## How a budget is decided (2026-09-12)

Until now each budget was a flat number, with a second flat number picked when
`CI` was set in the environment. That is a guess about hardware wearing the
clothes of a measurement, and on 2026-09-12 it stopped the v0.15.0 release
twice: a shared GitHub runner measured 210.6ms on the styled-group interactive
edit against a flat 200ms bound the same commit cleared at 46.1ms here, and
842.7ms then 984.7ms on the 2x export against a 700ms bound it cleared at
112.9ms here. The suite was identical in both places (5705 tests in 474
suites). Nothing had got slower; the machine was slower — roughly 4.5x on the
composite and 8x on the export.

Every budget in `RenderPerfTests.swift` now reads:

    bound = (recorded baseline x 2.5 + 8ms) x how much slower this machine is

and the last term is **measured in the same process** by
`Tests/PhotonzRenderTests/MachineSpeed.swift`, which runs two fixed reference
workloads made of plain Core Image and no Photonz code at all:

| Yardstick | What it runs | Calibration reading | Which budgets use it |
| --- | --- | --- | --- |
| `filter graph` | Two gaussian blurs, a colour grade and a composite over a textured 2400x1800 image | 8.0ms | full render, grouped render, interactive edits, zoom tiles |
| `pixel push` | Ten layers, every other one turned and each with a soft shadow, stacked onto a 48 megapixel canvas and forced all the way back to bytes, the way an export at 2x is 48 megapixels out | 146.0ms (re-recorded 2026-10-13 when the workload changed; was 61.0ms for a single enlarged picture) | the 2x export |

Two of them because one scalar cannot describe a machine that is 4.5x slower at
one of these and 8x slower at the other. Each ruler has to be shaped like what
it scales, too: a first attempt at the export ruler only read 12 megapixels
back from a trivial graph, measured the shared runner at 3.4x while the real
export on the same run came in at 8.2x, and left the export budget with six
percent of headroom. What is slow on that hardware is producing a big picture,
not copying one. The second shape, one big picture with one blur, read the GitHub VM
at 2.6 to 4.3x while the export on the same runs read 5.4 to 11x, and the
export budget failed CI on about half the runs that reached it until
2026-10-13. Measured side by side on three VMs, what that hardware is slow at
is laying many big layers on top of each other, so the ruler now stacks ten. The yardsticks use their own
`CIContext` with its own fixed options, so a change to how the app builds its
renderer never moves the ruler, and neither of them runs app code, so a
regression in the composite path moves the subject while the reference stays
put and the gate still fires.

The factor is clamped at 1: a quick reading never tightens a budget below what
it was calibrated to allow. Every run prints both yardsticks and every budget
line, so a failure says what it measured, what it was allowed, and how fast the
machine it was on actually is.

**Releases are never gated on a timing.** `.github/workflows/release.yml` sets
`PHOTONZ_PERF_GATE=report`, so the release run collects and prints every number
and asserts none of them. The budgets still gate every push and pull request in
`ci.yml`, which is where a regression belongs — by the time a tag exists, that
code has already been through them.

### Calibration baselines, 2026-09-12

arm64 Mac (the development machine), suite serialized, nothing else running.
"Old bound" is the flat local/CI pair these replaced.

| Measurement | Baseline | New budget here | Old bound (local / CI) | Headroom then | Headroom now |
| --- | --- | --- | --- | --- | --- |
| 12MP/10-layer full render | 36ms | 98ms | 250 / 350 | 7.2x | 2.7x |
| Full render, five in one styled group | 38ms | 103ms | 250 / 350 | 7.0x | 2.7x |
| Interactive edit inside a plain group | 7ms | 26ms | 100 / 175 | 15.4x | 3.8x |
| Interactive edit inside a styled group | 46ms | 123ms | 200 / 350 | 4.5x | 2.7x |
| Crisp tile at 200% / 400% / 800% | 10 / 11 / 11ms | 33 / 36 / 36ms | 100 flat | ~10x | ~3.4x |
| Crisp tile over a redlined capture | 8ms | 28ms | 100 flat | 13.2x | 3.7x |
| 2x export | 125ms | 320ms | 400 / 1400 | 3.1x | 2.6x |
| 12MP/10-layer interactive edit | 7ms | 26ms | 100 flat | 16.1x | 3.8x |

The old flat bounds were so loose that a real regression walked straight
through them: switching the interactive path back to a full repaint (no
dirty-rect patching) took the interactive edit from 6.9ms to 37.3ms and the
edit inside a plain group from 6.3ms to 39.2ms — both comfortably inside the
old 100ms bound, both failing the new one. That is the gate now saying
something true.

## 2026-09-13 — a ring that follows a path

Turn Into Path made every converted shape's Border a ring hugging an outline
rather than a rounded rectangle, which is a new bake on the composite path
(`DocumentRenderer.pathSilhouette`). Measured on the same machine, a 12MP
canvas holding ten bordered shapes:

| Document | Median render |
| --- | --- |
| Ten bordered rectangles (what they were) | 13.2ms |
| Ten bordered paths, outlines unchanged | 13.5ms |
| Ten bordered paths, a fresh outline every frame | 15.4ms |

So a shape that has been turned costs about a third of a millisecond more to
draw once its silhouette is baked, and the worst case — reshaping ten of them
at once, so the silhouette cache misses on every layer on every frame — is
15.4ms, still inside the 16ms target. The silhouettes share the same cache and
the same pixel budget as every other mask, so moving a path is a cache hit and
only reshaping one pays.

## 2026-09-16 — a border costs the band it covers, not the layer

Sharing a pixel out by area is what stopped the hairline seam the user reported
on 2026-09-09 (`DocumentRenderer.laid`, `BorderSeamRenderTests`), and it was
being done across the WHOLE layer: about ten filters over every pixel of a
picture that can be twelve megapixels, to settle the thin band the ring
actually lands on. In the benchmark document that is one ring round a
full-canvas box, and it cost 13ms of every frame.

Outside the band the arithmetic is an identity — no ring there, so the picture
keeps the whole pixel — so the work now runs in the four strips round the hole
and the rest of the picture is passed straight through
(`DocumentRenderer.ringStrips`). Measured by rendering the same document both
ways in one process, alternating, so the machine cannot drift between the two
numbers:

| Path | Whole layer | Band only |
| --- | --- | --- |
| 12MP/10-layer full render | 35.3ms | 25.8ms |
| ...with five layers in one styled group | 37.9ms | 24.6ms |
| Interactive edit inside that styled group | 46.6ms | 33.4ms |
| 2x export | 112.5ms | 116.2ms |

Export is the one path it does not help: it forces every pixel out, so there is
no downstream saving to collect and the extra picture costs about 3%.

Three things make it exact rather than merely close, and each of them was a
seam that came back at 2.75x zoom before it was in:

- The strips TILE the band and are added back together. A layer that lands
  between two pixels of the canvas is sampled rather than copied, so the pixel
  a join runs through arrives as a share of one strip and the rest of the
  other; added, the shares come to the whole pixel. Laid over each other they
  come to less than one and the layer goes see-through along the join.
- The joined picture is drawn out once (`insertingIntermediate`) instead of
  being left as a recipe for the placement to fold into itself, so what follows
  samples one picture rather than four strips. That is also where most of the
  speed came from: 35ms to 26ms.
- The strips reach two pixels past the ring's own rectangle, so the outermost
  join is off the picture rather than along its edge.

One difference survives, and it is the new way round: at a zoom that puts a
shape between two pixels, the row its edge runs through now reads as covered as
it geometrically is (188 of green under a black border on green, dead on half)
where laying the ring over the whole picture read 225, a border covering a
quarter of a row it covers half of.

## 2026-10-14 — Frame budgets read on their own context, beside a frame-shaped ruler

The 1080p frame gates (title set, text flip, text reveal, motion blur, depth
transitions, 2.5D, scrub refresh) failed about one full test run in two, and
never alone. Two causes, both measured:

- Every `DocumentRenderer()` draws through one Core Image context shared by the
  whole process, so a timed frame queued behind every other render suite. Run
  together on a quiet machine, the seven suites read a 2.5D frame at 42.5ms and
  a headline flip at 41.8ms that cost 5.4ms and 7.6ms alone. The gates now time
  `MachineSpeed.timedRenderer()`, the same renderer on a context of its own
  (the icon strip and title backgrounds checks already did this).
- A second process keeping the GPU busy slows a frame far more than the filter
  graph yardstick: 2.77x on the yardstick, up to 12x on the frames. The gates
  now go through `MachineSpeed.checkFrames`, each frame read back to back with
  a new `.frame` yardstick (ten small layers on a 1080p ground, rendered into a
  bitmap). Beside it a headline flip read 1.68 idle and 1.54 to 1.70 loaded;
  beside the filter graph, 1.29 idle and 2.06 loaded.

Calibration machine, 2026-10-14: the `.frame` yardstick reads 3.1 to 3.3ms
beside a frame, recorded as 3.3ms. Budgets unchanged. A renderer drawing every
frame ten times over still fails six of the seven suites, quiet or loaded.

## 2026-10-30 — Speed budgets read last, on their own, beside a ruler

Releases v0.20.0 and v0.21.0 each needed a second full run because a speed
budget failed in the first and passed alone. Five full runs measured first:
three of them missed a budget on unchanged code (the export sizer's "second
weigh quicker than the first" at 113.5 against 113.2 ms, the dearest chart at
71.7 against 52.7 ms, a paint undo at 54.7 against a flat 50 for a lookup that
reads 0.2), and the brush grid's slowest tile and the 1 MP WebP encode came
within a fifth of their flat limits every run. On CI, where timings are only
reported, the paint landing and the punch-in composite failed anyway because
they never asked.

What changed:

- `Scripts/test.sh` holds every `.serialized` suite named `...PerfTests` back
  until the four parallel runs and the checks beside them have finished, then
  runs them three at a time. Four at a time read the brush grid at 2060 ms
  twice running against 1500 alone; three read it as alone. The stage is about
  8 s; green full runs took 123 to 128 s.
- A same-moment ruler alone did not fix it. Inside the full suite every ruler
  tried (arrays let go, plain arithmetic, a pass over a 1 MB buffer, the frame
  and filter graph yardsticks) slowed more than the work beside it, so divided
  readings fell (the brush grid to 938 against 1440, a WebP encode to 492
  against 1220) and twice the work would have passed.
- `PerfClock.calibrated` times CPU work on the thread's CPU clock beside a new
  CPU ruler (`CPUYardstick`'s arrays, 4.5 ms baseline), taking for a long
  subject the fastest of the ruler rounds just before and after it: the
  encoder ran at its alone speed while every one of 60 ruler rounds beside it
  read slow. Brush grid, WebP and the popping caption go through it.
- `MachineSpeed.judgeScaled` judges a short GPU subject on its own clock, the
  frame yardstick from the same rounds only loosening the bound when it reads
  slow. The animated charts and the punch-in go through it: divided by the
  ruler, a punch-in read 4.3 to 5.6 ms for 3.3 ms of work, and twice the work
  passed.
- The export sizer counts its renders; the paint landing is judged as the
  middle of five alternating rounds' ratio of a landing on 300 strokes to one
  on one, and its undo against a tenth of a landing.

Every budget fails twice the work in a full run (each measured call made to
spin for as long as it took, on a scratch branch): brush grid 2092 against
1520, dearest chart 21.0 against 14.2, WebP 2459 against 2000 and 1585
against 1312, popping caption 10.1 against 8, punch-in 6.6 against 5.1, paint
landing 1.91 times against 1.6; the undo and the export sizer fail on the
work they skip. Ten full runs in a row then had no speed-budget failure, the
tightest reading at three quarters of its bound. Calibration machine numbers
are in each test's comment.

## 2026-11-09: a CPU ruler beside the frame ruler

The dearest animated chart read 19.2ms against its 9.5 alone with every core
busy (sixteen bounded spinners), while the 1080p frame ruler taken in the same
rounds read only 1.3 times its own 3.3ms: a chart frame is CPU work (layout,
counting numbers) as well as a GPU render, and the GPU ruler cannot see the CPU
being taken. Its bound, scaled by that ruler alone, failed on unchanged code (1
of 3 such runs). `MachineSpeed` now has a `.cpu` yardstick (text laid out and
shapes filled into a 960x540 bitmap on one thread, three passes, no Core
Image), taken in the same rounds when a gate asks for it (`alsoCPU`), and
`judgeScaled` scales by whichever ruler read the busier machine
(`busiestFactor`). Calibration machine, 2026-11-09: the CPU ruler reads 3.2 to
3.3ms quiet beside the chart, so its baseline is 3.3ms. With sixteen spinners
it read 6.6 to 7.0 (2.0 to 2.1x), the chart 18.6 to 23.1, and five of five runs
passed. The chart and the alignment guide re-measure (pure CPU work, which was
judged against the GPU ruler) take it; every stopwatch suite passed with all
cores busy.

## 2026-12-24: the stopwatch budgets are for optimised code

The engine is compiled optimised in the debug build from this day, so readings
before it are not comparable. The rulers went from 4.5 ms to 1.2
(`CPUYardstick`, `PerfClock`) and the budgets came down with them: the brush
grid 950 ms to 28.4, one megapixel of WebP 1,250 and 820 to 31 and 250, a play
tick 2.6 to 0.5, a hover pick 12 to 0.08. A shipped app was always optimised:
nothing here makes the app itself faster.
