# Transitions at a cut, and effects over time

**Status: built, behind `next-transitions-at-a-cut` (on by default in Next).**
It needs `next-a-recording-is-a-document`, because a cut is something that
exists on the timeline in the ordinary editor, and `next-cut-a-recording` to
have made a cut in the first place.

The clickthroughs this was drawn against: `video-transitions.html` and
`video-transition-wt.html`. They are ideas, not specs, and §6 says where this
went further or differently and why.

---

## 0. The whole thing in four sentences

A cut is hard: one shot stops and the next starts on the same frame. A
transition is a relationship between the two pieces either side of that cut, so
it lives at the cut and costs spare media rather than position. Some of them put
both shots on screen at once, which has to be paid for; the dips do not. And an
effect a layer already has can change over a shot through the motion machinery
that was already there, not through a second one.

---

## 1. What a cut IS in this app

The study draws three separate clips butting against each other on a V1 track,
and picks the seam between two of them. **That does not exist here.** A Photonz
document holds ONE clip layer per recording, cut into pieces (`ClipPieces`, "a
split adds a piece to a clip, never a second clip"), and there is no way to put
a second recording into a document at all yet.

So the cut that a person can actually make is **the join between two pieces of
one clip**, and that is where a transition goes. Building it between two layers
would have been building for a situation nobody can create.

Everything else about the study's thesis survives intact, and it is the part
worth keeping: a transition is a relationship between two pieces at a cut, it is
drawn over the join rather than wedged between them, and it opens in the panel
like any other selection.

## 2. The model, in three types

| Type | Where | What it says |
| --- | --- | --- |
| `ClipTransitionKind` | `ClipTransitions.swift` | What happens: a cross dissolve, a dip to black, a dip to white. |
| `ClipTransition` | same | What is written down: the kind and how long it takes. Nothing about WHERE, because where is the cut it is on. |
| `ClipCut` | same | A cut and everything it can afford: which pieces, where it is, what spare media each side has, and what is on it. Handed out, never stored, so a piece that was just trimmed cannot leave a stale bill on screen. |

### Where it is written down, and why that is not a compromise

A transition is stored on the piece that **arrives** at the cut
(`ClipPiece.transitionIn`).

A cut has no object of its own in this model — it is the moment one piece stops
and the next starts — so the choice was between a list keyed by join number and
a property of the incoming piece. Keyed by number, every reorder, split and
delete has to renumber a second list, and the day one of them forgets, a
dissolve appears at a cut nobody put it at. Stored on the piece, a piece carried
somewhere else in the order takes its arrival with it and nothing has to be kept
in step.

It is **read, drawn, selected and paid for as a property of the CUT**. The piece
is only where it lives.

One consequence worth knowing: **the first piece arrives at no cut**, so
carrying a piece to the front of the order drops what it arrived with.
`ClipPieces.settleFirstArrival()` enforces that after every edit, so an inert
transition can never come back to life the moment a piece is carried back.

## 3. What it costs, and what it never costs

**An overlap is paid for with spare media, never with position.** Putting a
dissolve on a cut moves no piece, changes no length, and shifts nothing after
it. What it spends is frames the recording already has and the clip is not
playing — exactly what a trim puts out of play, answered by exactly the same
arithmetic (`trimStartRange`, `trimEndRange`).

- **Cross dissolve** needs an overlap. The outgoing piece plays on past its out
  point for half the length, the incoming piece starts early by the other half,
  and for that interval both are on screen.
- **Dip to black** and **dip to white** need none. Each piece plays the frames it
  already had, and the picture goes through a colour between them.

**Where the spare runs out, the edge frame holds** (the user, 2026-10-29: "pause
the frame on one ... pause the frame on the other and rotate the view"). The
outgoing piece holds its last frame for whatever of its share its recording
cannot pay for, and the incoming piece its first, side by side and separately:
Premiere's repeated frames. `readingOn` already clamps to the recording, so
the renderer needed nothing new. `ClipCut.heldFromOutgoingMS` and
`heldFromIncomingMS` say how much; the Paid with row says "0.8s of held frames".

One limit (`ClipCut.longestMS(of:aligned:)`): **it may not reach past the middle
of either piece it joins**, so two cuts on one piece can never fight over the
same frames, which is what makes "at most one transition is running at any
moment" true by construction. `ClipCut.footageMS(of:aligned:)` is the old second
limit, the longest real footage pays for, and placement (`ClipCut.placement`)
prefers wherever footage pays for the whole length (where it sits now, across
the cut, then the side with the most spare) before it holds frames. It never
trades length for footage.

**Only a cut whose pieces are too short refuses** (`DefaultTransitionRefusal
.tooShort`, "The clips here are too short for Cube"). `setTransition` still
refuses a length past the middles rather than quietly making a shorter one. The
mock's Or, Shorten the cut (`ShortenTheCut.swift`) is offered at a cut whose
transition holds frames, as the way to play real footage instead.

### The invisible dissolve, said out loud

After a plain split, the two pieces read frames that are next to each other in
the file. A cross dissolve there blends a picture with itself and **nothing
visible happens**. `ClipCut.isContinuous` answers that, and the panel says so in
orange before the choice is made, because a feature that looks broken on the
first press is worse than one that is not there.

## 4. The trick that keeps the renderer out of it, again

`PhotonzDocument.drawn(atTimeMS:)` already handed back an ordinary document.
It now also **expands a clip into two layers while a transition is running**:

- a dissolve adds a second picture layer above, showing the incoming frame at
  the opacity the ramp is at;
- a dip adds a rectangle of the colour above, at the opacity the ramp is at.

Both of them are ordinary layers, so `DocumentRenderer` draws a transition
without having been told transitions exist — the same bargain that let a clip be
a picture layer in the first place. **Not one line of the renderer changed.**

The second layer gets a derived id (`Layer.transitionPartnerID`), the way a
frame's reference is derived from its recording's, so it is the same id in every
render of the same moment and can never collide with a layer somebody has.

`movieFrames(atTimeMS:)` asks for BOTH frames during a dissolve, so neither is
missing when it is drawn.

One thing that cost a walk: a rectangle's box lives in `annotation.start`/`end`,
in the layer's own coordinates, and a rectangle whose start and end are both
nought is a rectangle of no size. The model test passed while the frame on the
cut came out as the incoming shot instead of black. There is now a render test
(`TransitionRenderTests`) that asks the question a person asks — *is the frame
on the cut black* — and an export test (`TransitionExportTests`) that writes a
real MP4 and reads the frames back out of it.

## 5. Effects over time: no new mechanism

The second half of this work is one enum case.

`MotionProperty.blur` joins position, scale, rotation, opacity, colour and
stroke width. It is offered only on a layer that HAS a blur in its Effects list,
it reads and writes `style.blurRadius` — the very number the Effects panel's own
slider sets — and it gets the lane on the strip, the From and To row, the easing
curves, undo and the export without a line written for it.

**There is no keyframe window and no animate mode**, exactly as the user settled
on 2026-09-15. An icon animating and a shot going out of focus are the same
machinery.

One thing had to change for a document, and it is a real fix rather than a
detail: **a motion added to a layer with a stretch of time plays once**
(`LayerMotion.starting`). The icon default is there and back for ever, which is
what an icon is; a blur that came on over a second and then quietly took itself
back off again is not what anybody means by a blur coming on. A document
finishes; an icon repeats.

## 6. What the study drew and this does not

- **Six behaviours are three.** Cross dissolve, dip to black, dip to white. The
  study's own open question asks whether to ship the honest few or the full
  shelf, and push, wipe and morph are moves rather than answers to "what happens
  at this cut", each wanting geometry the cut has no opinion about. The model
  takes a fourth kind as one case; nothing about the shape of it has to change.
- **"The overlap sits: before / across / after" is gone.** A dissolve means
  across. Three answers to a question nobody asks is three ways to get it wrong.
- **"Hold on black 3.0s" is gone.** Inserting real black is inserting a PIECE,
  not putting something on a cut, and it is the one thing on that page that
  MOVES clips. It belongs with the cutting work.
- **"Expand the cut" into A and B rows is gone.** It is a second drawing of the
  timeline for one gesture. The bill is said in words on the panel instead:
  which pieces, what spare there is, and how much of it is being spent.
- **Transitions are not a library shelf.** The study browses them as tiles
  beside media and components. There are three, they are a property of the thing
  you have picked, and a shelf of three tiles is a shelf.

## 7. Where the surface is

| What | Where |
| --- | --- |
| Pick a cut | Click a join grip on the clip's bar in the timeline, or click the band over one. The playhead goes to the cut, so the canvas shows the frames the panel is talking about. |
| The panel | `TransitionInspector`, the Transition section, present only when the clip in hand has a cut at all. |
| The band | `ClipPiecesBar.band` over a clip's own join, `TimelineEditPointView.band` over a cut between two clips. Across the cut both ends are grips and move away from it together; placed before or after the cut, only the end away from the cut is a grip. The grabbed end stays under the pointer (`ClipTransitionEdgeDrag`, PhotonzCore) until the spare media or the shortest length stops it, the band, the panel and the canvas all draw the drag's length every frame (`EditorState.drawnClipTransition`, `shownCutInHand`), and a bubble beside the pointer says the length in the canvas's drag readout style, amber with max or min at a stop (`TransitionLengthBubble`). Escape puts it back; letting go is one undo step. |
| The menu | Video ▸ Transition at Cut, acting on the cut in hand: the one picked, else the one the playhead is standing on (within a second of it). |
| The walk | `Scripts/playtest/transitions-at-a-cut-walk.json`, eleven real pictures; `transition-edge-follows-the-pointer-walk.json` pulls each kind of band by real mouse moves and reads where its end was drawn after every one. |

## 8. What this deliberately does not do

- **No transition between two clip LAYERS**, because two clips cannot be put in
  one document yet. When they can, a cut between two layers is a second kind of
  `ClipCut` and everything above it is unchanged.
- **No push, wipe or morph.** §6.
- **No default transition and no "apply to every cut".** Both are in the study.
  Neither is worth having until somebody has put the same transition on the same
  kind of cut more than twice.
- **The length is not typed.** It is dragged at the cut or pulled on the panel's
  slider. A number field is one line when somebody asks for it.
- **A blur is the only effect on offer over time.** It is the one the video work
  needs and the one the task named. A glow or a shadow changing over a shot is
  one case each in `MotionProperty`, added the day somebody wants it.

## 9. Between two clips, six kinds, and the picker at the cut (2026-09-23)

The first version lived only on joins inside one clip and offered three
kinds. It now reaches the cut an editor actually makes and the six tiles
the user's mock draws (`pages/video-transition-wt.html`).

- **Between two clips.** Where one clip ends on a picture track and the next
  starts on the same millisecond (`TimelineEditPoint`), the transition is
  written on the arriving clip (`Layer.arrivalTransition`), for the same
  reason a join's is written on the arriving piece. It is only drawn while the
  two clips meet; part them and nothing is drawn. The arithmetic is the join's
  own, asked of the outgoing clip's last piece and the incoming clip's first
  (`EditPointTransitions.swift`, `editPointCut`). One place type,
  `TimelineCutPlace` (`.join` or `.edit`), and one `DocumentCut`, so the panel,
  the picker, the band and the menus never ask which kind of cut they have.
  An overwrite that splits a clip clears the arrival on the later part.
- **Six kinds.** Cross dissolve, Dip to black, Dip to white, Push, Wipe, Blur
  through. The four without a dip colour need an overlap. All four are drawn by
  `Layer.transitionDrawn` from an outgoing and an incoming picture, for a join
  and for an edit point alike. Push and wipe are drawn through clipping windows
  (a frame group round the shifted shot), never through `crop`, whose units
  depend on how the picture was drawn: a crop-based push came out squeezed on
  the real canvas while its unit test passed.
- **Rendering.** `drawn(atTimeMS:)` replaces the clip on screen with the
  transition's pictures; `movieFrames(atTimeMS:)` asks for the borrowed clip's
  frame read into its spare. Both return early when no clip carries an arrival.
- **The surface.** A click on an edit point, or on a join inside a clip, picks
  the cut and opens `TransitionPicker` there ("At this cut", spare along the
  top, six `AnimatedTransitionThumbnail` tiles saying needs overlap, no overlap
  or no spare). A double click on a band reopens it. With a cut picked, the
  panel shows only Edit point (Out, In, Spare after, Spare before) and
  Transition (Add transition, or Type and Length dropdowns and Paid with).
  Putting a transition on moves the playhead to the cut; picking a cut does not,
  as in Premiere.
- **Not yet:** the mock's "The overlap sits" and "Hold on black" rows, and the
  dashed spare strips (task `a-transition-can-sit-before-across-or-after-the`).
  Sound still cuts hard at an edit point.

## 10. One key: the default transition (2026-09-24)

Final Cut's **⌘T** puts the default transition on the cut that is picked, else
on the cut the playhead is standing on (within `clipCutReachMS`), as one undo
step. Premiere's ⌘D was not taken: it is Photoshop's Deselect here, and the app
follows Photoshop for the keys a picture uses. ⌘T was free (⌥⌘T is Show Timing,
T alone is the Text tool). The key works wherever the keyboard is, like ⌘K.

- The decision is `PhotonzCore/DefaultTransition.swift`:
  `PhotonzDocument.transitionCuts()` (every join in a clip with a recording and
  every edit point on a picture track, in time order),
  `defaultTransitionPlan(_:picked:atMS:reachMS:)` (picked cut first, else the
  nearest free cut in reach; locked tracks skipped) and `ClipCut.fitted(_:)`
  (the length there, else the usual one, holding edge frames where the footage
  runs out; nil only when the pieces are too short).
- A refusal ("There is no cut at the playhead", "The clips here are too short
  for Cross dissolve") is a canvas notice, never a silent key.
- The default is an app preference (`DefaultTransitionStore`,
  `video.defaultTransition`), forgotten with a walk's `motion` memory. A right
  click on any picker tile offers Set as Default Transition; the default tile
  wears a ⌘T keycap.
- Apply Default Transition ⌘T is at the top of the right-click menu on a join
  and on an edit point, and in the Video menu.

## 11. Nothing is left behind: framed shots and what is above the cut (2026-11-29)

The user, watching an ad made of framed screen shots on a soft backdrop: the
incoming shot came in with "a kind of weird hard edge in the middle", then the
half faded outgoing one "completely disappears causing a jarring blink".

- **The cause.** A dissolve and a blur through drew the outgoing shot at full
  strength under the incoming one and took it away on the frame the transition
  ended. Right for two shots in the same box, since the incoming one covers it;
  wrong for two framed shots in different places, where the outgoing one stood
  whole (its edge a hard line through the half faded incoming one) and then
  vanished. A wipe did the same, and a dip's colour panel jumped from one shot's
  box to the other's on the cut.
- **Dissolve and blur through** (`Layer.crossFaded`): when the two shots sit
  differently, each is drawn at its share (`1 - p` and `p`) and the two are
  ADDED inside one card of their own (a frame group that does not clip), then
  laid over what is under them: Core Animation's plus-lighter cross fade. Where
  both are solid the shares add up to the whole picture, so nothing under them
  shows through; where only one is, it fades on its own. Two shots in the same
  box (every join, every full frame cut) keep the old two-layer drawing, which
  is already exact there and costs no card. A shot turned in space or used as a
  matte falls back to both fading, since a card would change how it is drawn.
- **Wipe** (`Layer.wiped`): one line crosses both shots' reach, shadows
  included; the outgoing one is cut off ahead of it too.
- **Dips**: the panel takes the shot's turn and corners, and covers the whole
  picture when the two shots sit differently (`PhotonzDocument.dipBox`).
- **Other tracks** (`TransitionCarry.swift`): a layer that ends on a cut with a
  transition goes down over the part of the transition before the cut (half its
  length when it has none before), and one that starts on it comes up over the
  part after. A layer cut straight to the next one on its own track is left
  alone, and so is one told to stay: `Layer.keepsThroughTransitions`, Stay
  Through Transitions on its right-click menu (More) and in Clip beside the
  fades, `keepThroughTransitions` on set_layer. Premiere and Final Cut leave
  other tracks alone and an editor fades each title by hand; doing it for them
  is the easier answer.
- **Measured** (`TransitionLeavesNothingBehindTests`): no frame of a flat
  transition between two framed shots changes more than three times its median
  change; the six in depth never jump a frame and land quietly; the window's
  drawing and the export's agree within a grey level. Walk:
  `a-transition-carries-every-layer-out-walk.json`.

## The modern set (2026-12-06)

Task `transitions-that-feel-expensive-a-modern-set-wit`; code in
`Sources/PhotonzCore/ModernTransitions.swift`, study and numbers in
`queue/audits/2026-12-06-modern-transitions-study.md`.

Eight kinds after the ones in depth: whip pan, zoom through, spin, flash, light
leak, light sweep, circle reveal and slide. Each is a quarter to six tenths of
a second long, runs on a curve with energy, and the four that carry a picture
across the frame (whip pan, zoom through, spin, slide) are smeared by the
shutter by default (`ClipTransitionKind.defaultMotionBlur`; a missing
`motionBlur` key reads as the kind's default, so older documents are
unchanged).

- **The window holds still, the shot moves inside it.** Every moving kind draws
  both shots inside one window the size of the box they make together, so the
  smear (`smearedModernTransition`, the same `smeared(reads:)` a title's
  letters use) streaks the shot and never the window, and a framed card moves
  inside its own card's space.
- **Flash is a dip** (no spare frames needed) whose white is ADDED to the
  picture (`ClipTransitionKind.dipBlend`), with its own shape: it builds late
  into the cut and falls away fast (`ClipTransition.flashRise`, `flashFall`).
- **Light** (leak blooms, sweep bands, the circle's ring) is ordinary annotation
  layers, blurred and screened or added, under ids derived from the clip's
  (`transitionLightID`).
- A setting nobody changed follows the kind when the kind changes
  (`DefaultTransition.fitted`): a dissolve at its usual length turned into a
  whip pan takes the whip's length, curve and smear.
- Agents reach them through `set_transition` with `direction` and
  `motionBlur`; `read_document`'s cuts read both back.
- The measured bar is `ModernTransitionRenderTests`: energy at least 1.25x a
  dissolve as long, no step over 0.8 of a hard cut's, no hitch, no mostly
  black frame. `Layer.transitionFrame` draws any transition's frame without an
  edit round it, for tests and reels.

Not yet: a sound that lands with each (waits on
`sound-effects-made-from-the-video-s-own-music-a`), and a mask reveal through a
word.

## The match cut (2026-12-08)

Task `match-cuts-and-morphs-one-shot-s-element-becomes`; code in
`Sources/PhotonzCore/MatchCutTransitions.swift`, measured bar in
`Tests/PhotonzRenderTests/MatchCutRenderTests.swift`.

The one transition that carries a THING rather than whole pictures: a button
grows into the panel it opens, a card flies into its place in the next shot, a
word on one title page slides and grows into the same word on the next. Listed
on its own after the modern set (`ClipTransitionKind.element`).

- **What it carries** is `ClipTransition.match` (`TransitionMatch`): two
  regions, as shares of each shot's box, or a pair of layer names. Nil is
  Magic Move: every layer name both shots hold exactly once. Kept through a
  change of kind, paste, a hold and the edit-point read, so a match cut turned
  into a dissolve and back still carries what it did.
- **A region** is drawn through a window that travels from one region to the
  other along the transition's curve, each side grown uniformly to COVER the
  window (never stretched), the incoming side ADDED over the outgoing one
  inside a card so the two always sum to the whole: solid at every frame. The
  hand-over runs along the path while the box is near the size it left
  (`handOver`), so neither side is seen blown up far past its own size. A soft
  shadow lifts it while it flies.
- **Layers by name** move and grow (`drawnLarger`, a real magnification, so
  words stay crisp) from where they were to where they are; layers with no
  partner fade where they stand, in the incoming shot's order (a matched
  background stays behind the words that come and go).
- **Two clocks.** The element travels on the curve (a critically damped
  spring, `cubic-bezier(0.25, 0.25, 0.15, 1)`); the frame round it dissolves
  on plain time, softened a little at its middle, so the dissolve is half way
  at the midpoint whatever the curve does (`MatchCutMoment.time`).
- Default 0.6 s (18 frames; the reference board's morphs, Apple Intelligence
  and Stripe Sessions, take 12 to 20), motion blur on, no sound.
- Agents: `set_transition` `from` / `to` (`{x, y, width, height}` shares) or
  `fromLayer` / `toLayer`; `read_document`'s cuts say it back as `carries`.
  The panel's Carries row offers Magic Move and each shared name, and reads
  Nothing between two recordings.

Not yet: a person picking a region on the canvas (filed), and finding the
matching element automatically.
