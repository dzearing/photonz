# Reel lessons

What the user has taught about reels, kept so every future reel benefits, not
just the one that was corrected. It has two parts that work differently:

* **Craft floors** are defects. A finished reel never has them, whatever its
  idea. Each has a check that can be measured, and the reel checker runs it.
* **Creative direction** is not a set of rules. It is what went wrong in
  spirit and the questions that lead somewhere better. A reel is judged on
  whether it communicates and whether it feels made for its subject, never on
  whether it used a particular technique. Turning one of these into a rule
  ("always fly", "at most one cut") just makes a new template, which is the
  thing the user objected to in the first place.

Runners read this before any reel work and keep the shipped skill
(`plugin/skills/photonz/recipes/reels.md`, `reel-from-screenshots.md`) in step
with it: floors as checks and plain guidance, direction as the way the skill
talks about making a film. Each entry: the lesson, the user's words, where it
landed.

## Creative direction

The user, 2026-12-12: "I don't necessarily want a fixed process or hard rules
about things. I specifically said the path fly thing, for example, because
every single video felt like the same glorified slide deck. Consider how to be
creative."

**The failure to avoid is sameness.** Every reel came out as the same thing:
a screen on a card, a headline beside it, a pointer clicking, the purple
aurora behind, cut to the next card. Each choice was fine alone; repeated by
default they read as a template, "cookie cutter", "extremely ameteur". The
answer is not a better template. It is deciding each film fresh.

**Start from what the film has to say, then invent how to say it.** Who it is
for, the one thing they should come away with, the few messages that get them
there, and the one thing on screen that matters in each moment. Then ask what
form would carry THIS message for THIS product, and consider several before
picking one. Lamplighter pass 7 worked because its form came from the product
(Ghoztty's panes built as glass panes in a hall, music cut to the content):
"polished, refined, not repetitive, unique, and illustrates some creativity,
novel concepts".

**A palette, not a recipe.** Any of these can be right, mixed or not:
cutting hard between frames when the rhythm wants it; one camera flight
through a world built from the product; a transition invented for this film
(a pane that becomes the next shot, a line of text that turns into a road);
a single hero object studied in light; a typographic piece; a real recording
of someone using it; mocking up the UX cleanly (an HTML page or a Photonz
picture) and shooting that, so key shots are exactly what the story needs
rather than whatever a screenshot happened to contain. Pick what serves the
idea, and notice when you are reaching for what you used last time.

Landed 2026-12-13 (all of the above): `recipes/reels.md`, "The form is
invented for each film" (sameness as the failure, the palette, the questions)
and the storyboard's `form` field; `reel-from-screenshots.md` lost "give each
beat a click", the fixed beat rate and Aurora first as the calm backdrop;
`reel-sets.md` makes the one take flight a choice for a journey, not the
default. Sameness is measured across reels, never pass or fail:
`node Scripts/reel-floors.mjs <reel> --against <earlier reels>` compares form,
backdrop and palette.

**Questions worth asking each time**
- Would the last reel's viewer recognise this one as the same format? If so,
  why is that right here?
- Does each moment show one thing, in the order a reader takes it in (left to
  right, top to bottom)? Is anything on screen that does not need to be?
- Is the camera, the light, the material, the focus and the grade saying
  something, or just present?
- Is the pointer there because a person's action is the point, or by habit?
  (The user: "not every video needs a cursor", and when it clicks, it clicks
  something that can be clicked and the thing answers.)
- Is the backdrop chosen for this film or left on a default? (The user, on
  the purple aurora: "Every signle time".)
- Does a change arrive with what causes it? (The user on a pane that glowed
  after its words had typed: "can you have the color come in while the
  text does and increase the glow intenity".) Landed in the skill:
  `recipes/reels.md`, a pane lit from within.
- Does it end where the viewer should go next (the product's link, held long
  enough to read)?
- Does the camera keep flowing, or does it stop on groups? (The user on
  Lamplighter pass 8 draft 1, which stopped on three panes at a time: "we
  should be moving in a single flowing way, not stopping every 3 cards, but
  they light up as we look at them".) Build the stage first, then let things
  wake as the camera reaches them ("we should have started with creating the
  panes"). Landed: the film's own script; a camera path sampled from one
  smooth curve (Scripts/lamplighter-pass8.mjs).
- Is the colour quiet enough that the material reads first? (The same note:
  "The panes are too colorful".) Landed in the skill: `recipes/reels.md`,
  the glowStrength line (about 40, a muted tint).
- Does the music belong to what is on screen, or is it the default upbeat cue?
  (The user on the block film's first three drafts, 2026-12-19: "i never want
  to hear that again, it's the worst music".) One catchy synth hook repeated
  over upbeat pop reads cheesy under anything. Ask for instruments the picture
  is made of, make several different scores at one tempo, and compare them
  under the same cut. Keeping the tempo means new music moves no landing.
  Check: the attack heard nearest each landing is within a frame, measured on
  the exported file. Landed: `recipes/reel-edit.md`, Music and sound.
- If the user said it reads as a slideshow, did the structure change, or only
  a number inside the same structure? (The user: "it's slide by slide still,
  no change in behavior".)
- Would the hero object pass beside a photograph of the real thing? (The user
  on the sports car reel, 2026-12-17: "needs to be something like a lambo or
  ferrari ... it must look impressive, sleek, refined. with the right colors,
  sheen, materials".) A designed product is judged against real photographs
  of its class, at full size, before the user sees it: draft 1 was a
  lumpy petrol-blue car made of separate panels and failed at a glance.
  What carried it on the second pass (Scripts/sports-car-reel.mjs): one
  smooth subdivision body instead of many panels, creases where a real body
  has a line, a signature colour in deep gloss, black for everything below
  the line, a black sweep with the light overhead and the studio's soft
  boxes behind the camera so the paint carries highlights. Matte black
  (rubber tyres, soft-touch, cloth) is black under this light since
  2026-12-19; before that it read tan and the car wore gloss tyres.
- Does anything that wraps other parts fly in through them? A body, a canopy
  or a cover closing over parts already there closes in place from a little
  larger (a size key, 106 to 100 percent, with the fade), never dropped from
  above through them (floor 3).

## Craft floors

Each is a defect in any reel. Check in brackets. Every one is in the skill as
"Floors no reel goes under" (`recipes/reels.md`, 2026-12-13), each with the
frame to look at. `node Scripts/reel-floors.mjs <reel.mp4> --frames <dir>`
measures 3, 4, 8, 9, 10, 12, 13, 14 and 15 off an export and writes the frames of each
finding. 1, 2 and 5 need the document (where each face, floor and pane is),
so `watch_video` measures them and lists each in its `stageFloors`
(`StageFloors`, 2026-12-13). 7 waits on the pointer task
(a-pointer-only-when-the-story-needs-one-designed) and 6 on the dust task's
mote measure; until then those two are checked by eye.

1. **Words on an object stay on it** through lens and moves (text within 1 px
   of its face). User: "why is the text off the glass." Landed: 1d4c48af9.
   Measured 2026-12-13: `watch_video` names words laid over a solid but not
   on its face, under a real light or at another depth (`stageFloors` floor
   1); it names all six terminals of the Lamplighter set built as cards and
   none built on faces.
2. **Things on a floor stand on it**, never sliced; the reflection starts at
   the bottom edge (bottom edge above the floor in every frame). User: "it
   seems like the screenshot is sunken into the floor."
   Measured 2026-12-13: `stageFloors` floor 2 names a piece standing still
   with part of it under the floor line, read off the room the real light
   stands up; rising out of the floor while it moves, or waiting wholly under
   it, is not named (pass 8's six panes rising pass).
   And the car reel, 2026-12-17: "at 44s at the end, the car almost seems to
   be angled off the ground, its wheels are not cemented on the ground. What
   is going on, is this true 3d or a layer on a layer separately animated in
   different coordinate systems?" To look from higher the script had keyed
   the CAR's own tip, 26 down to 8 degrees, over a floor that stayed level:
   far tyres 61 to 216 px over it. Look from higher, lower or round a thing
   with the camera; the thing itself only turns about its upright. Check:
   `stageFloors` floor 2 now also names a model that leans (over 0.2
   degrees) or hangs over its floor. Landed 2026-12-18: the skill's
   `reels.md` floor 2, `reel-sets.md` objects, `modeling.md`,
   `product-shots.md`; `LitStageModelStandsTests`.
3. **Moving pieces never jump back or pass through each other** (no piece
   reverses along its path; no two solids intersect). User: "they keep
   popping back into their original positions", "very jank."
4. **Light does not change by accident.** The room's light holds unless the
   film means it to change; something switching on adds light, never takes it
   away (set brightness shot to shot within 20 percent unless the plan says
   otherwise; no drop at a switch-on). User: "the environmental lighting
   should remain the same", "the eminating colored glow when the text comes on
   should add to the lighting surrounding." Again on the one-take draft: "lighting changes
   at ~10s" (measured 42 to 28 mean luma).
5. **Glass reads as an object** (a pane's face clearly brighter or different
   from what is behind it). User: "the glass surfaces are hard to understand
   because they are clear." And: "I keep saying frosted because the shadows
   appear behind the perfectly clear glass and distract" (what is behind a
   frosted pane is diffused, not sharp). And: "the frosted glass shouldn't be
   textured, just translucent" (no grain or speckle on the face). What the user
   means: "glossy but blurred or semi transparent glass, so that the background
   more diffused": a glossy face with sharp highlights, a blurred view through.
   Landed 2026-12-12: a solid glows from within (`add_solid` `glow`,
   `glowStrength`, `glowReach`, `glowCycle`; the layer's Glow in the
   Inspector). Frosted panes glowing at 70 in deep colours read 4x to 31x the
   wall behind them and pool their hue on the floor; a pane in front of the
   lantern cannot (the wall there is already near white). Pale glows put
   white words under 4.5 to 1. `Scripts/glowing-panes-reel.mjs`.
   And on the glass pane test, draft 2: "what are the weird artifacts at the
   bottom of the pane" (a sparkling band at a pane's foot: light landing on the
   floor under the glass was drawn on its face). Check: crop the face's lowest
   rows at 4x; no sparkle, luma grain under 2 levels. Landed 2026-12-12 in the
   renderer (caustics land only on a surface facing the pixel's), with
   `FrostedGlassLookTests.aPaneOnTheFloorHasNoSparklesAtItsFoot`.
   Measured 2026-12-13: `stageFloors` floor 5 draws the frame with and
   without each glass pane and names one that lets what is behind it show
   through as it was (correlation of the detail over 0.5 with 6 levels or
   more of detail behind) and is neither 30 per cent brighter nor darker nor
   carrying words: Lamplighter pass 7's clear panes let 0.99 to 1.00 through
   and are named; pass 8's frosted panes let 0.07 through and are not.
6. **Dust stays a glint up close** (no mote disc brighter or bigger than a
   real sunbeam photograph allows). User: "it's horrible when zoomed in to
   circles."
7. **A click lands on a control and the control answers** (target is a
   control; the next frames show its new state). User: "Clicking on a box
   feels pointless."
8. **The closing link is readable** (legible, at least 4.5 to 1, for at least
   2 s). User: "after the ghoztty slide, transition to the link."
9. **Everything that should be read can be read** at the size and time it is
   on screen.
10. **The camera does not yo-yo.** Zooming in or out and centring on
    something are good tools for flow and emphasis; the defect is the
    repeated pattern, in, out, in, out, by habit, with no time to read (no
    stretch where the camera's distance or zoom reverses direction twice
    within 6 s; each line of words held still and sharp for its reading
    time). User: "just so much zooming, too quick, things should feel fluid
    and slow enough to read and enjoy, and not zoom in and out and in and out.
    be graceful", then: "zooming in and out or centering the camera can be all
    good for fluidity or emphasis. Just not repetitive zoom
    in/out/in/out/in/out etc."
11. **Every change tweens; nothing is hidden by hoping it is covered.** Width,
    height, visibility, clipping, masks, blur and brightness all move smoothly
    across a transition. A piece leaving fades or moves out on its own, never
    vanishes in one frame behind something assumed to cover it; a clip grows
    or shrinks, never switches on or off; blur eases down, never cuts off
    (render each transition with the other side hidden: the leaving piece
    still leaves smoothly; no property jumps or reverses within one
    transition). User: "i want to make 100% certain that widths tween,
    visibility tweens, clipping tweens. we don't hope that something is
    covered up before removing it. We tween it out. smooth and graceful, no
    frame is 'weird'".
    Landed 2026-12-13 (task every-transition-is-one-continuous-tween-nothing):
    in the app, every built-in transition tweens both shots out and in on
    their own (push in depth's outgoing shot fades, the modern set never cuts
    two cards apart to a flat window, a dissolve's outgoing shot goes down
    over its last fifth, a dip fades the shot under its colour, a layer ending
    on the cut on another place of its track is carried out), fades ride the
    clock while moves ride the curve; the check is `TransitionContinuity`
    (PhotonzCore) drawn by `TransitionContinuitySampler` (each piece alone,
    frame by frame), held on every kind by `TransitionContinuityRenderTests`
    and reported by watch_video as `weirdFrames`; in the skill, floor 11 of
    `recipes/reels.md`.
12. **Words meant to be read are in focus.** Focus, depth of field, blur,
    glow and bloom are good for softening what the viewer should not dwell
    on; they never fall on a line the viewer must read, in its reading time,
    and never on the closing link (letters' edges within a small margin of
    the same words rendered flat, measured at full resolution; a 256 px
    contact sheet cannot show blur, so judge text from full size crops).
    User: "You can use focal effects to diminish and/or highlight things to
    give a feeling or help deemphasize some things, but you can never do that
    on critical things a user should be able to read!" and "if an ad agency
    shipped that they'd be ask to redo it or be fired."
    Landed 2026-12-13 (task words-meant-to-be-read-are-always-in-focus-lens):
    in the app, the camera keeps every line being read in focus by
    construction (focus eases onto it, stops down for lines at two depths,
    the smear is cut while reading; `WordsInFocus.swift`, `set_layer` `read`
    for type kept as texture or a screenshot's words); the check is
    watch_video's `softWords` (edges against the same frame drawn flat) and
    `node Scripts/reel-sharpness.mjs --reel <mp4>`, also run by
    `Scripts/reel-floors.mjs` as `12 in focus`; in the skill, floor 9 of
    `recipes/reels.md` and the lens paragraph of `recipes/reel-sets.md`.
13. **Light is smooth.** Floors, walls, glass and paint show no static: real
    light on a smooth surface is soft and even, and speckle belongs only to a
    surface that really is gritty (no more than 0.05 per cent of a frame's
    pixels are points brighter than their neighbourhood). User, on the sports
    car draft at 44 s: "the ground appears to have serious static ... light
    only causes speckling when the texturing of the floor is gritty."
    Landed 2026-12-18 (task rendered-light-is-smooth-no-static-or-speckle-on):
    in the renderer, the light the tracer keeps sharp (a glossy floor's
    reflection of a studio, a big light's gleam on a glossy wall, the view
    through thick glass) is smoothed where its samples disagree, guided by
    each surface's facing, depth and colour, and specks its few samples made
    are brought down to their neighbours; drafts and finished frames alike,
    nothing for a reel to tune. The check is
    `node Scripts/reel-specks.mjs --reel <mp4>`, also run by
    `Scripts/reel-floors.mjs` as `13 smooth`; in the skill, floor 4 of
    `recipes/reels.md` (the light), whose pane-foot sparkle line it replaced.
14. **A long move never pulses.** An orbit, a drift or a flight keyed at many
    moments keeps its speed through them; it eases only where it starts, where
    it ends, and where the story stops it. User, on the sports car orbit:
    "it's not smooth, it's stuttery like we move to a new place and then slow
    and then move to a new place and then slow. it's somewhat subtle but very
    obvious to the eye. it should be smooth with no lag." The car was keyed
    every half second, and a refused curve name had been swallowed and
    replaced by an ease on every key. So: the fewest keys that say the move,
    Auto Bezier on every one of a long move's, and never catch a tool's
    refusal and carry on with something else.
    Landed 2026-12-20 (task keyed-motion-through-several-keys-flows-at-an-ev):
    in the app, `set_keys`, `key_part` and `key_shape` take Auto Bezier and
    `fly_camera` flies through a stop with no hold; the check is
    `node Scripts/reel-steady.mjs --reel <mp4>` (five dips or more in a row at
    even intervals), also run by `Scripts/reel-floors.mjs` as `14 steady`; in
    the skill, floor 10 of `recipes/reels.md`, `reel-sets.md` (a built set) and
    `pictures.md`.
15. **Light holds still.** A glint, a thin rail, an edge reads the same from
    one frame to the next: nothing blinks on and off where nothing moved, and
    edges are smooth (no more than 0.007 per cent of a frame's pixels blink,
    that is, are off both neighbouring frames the same way by more than 0.1
    with no blinking neighbour). User, on the lighthouse film 2026-12-20:
    "there are serious lighting issues where small reflections flicker pixels
    off and on causing noise rather than smooth, consistent lighting. It is
    quite irritating and distracting."
    Landed 2026-12-20 (task rendered-light-holds-still-from-frame-to-frame-n):
    in the renderer, every frame takes the same samples where nothing moved,
    the samples inside a pixel are spread evenly over it (smooth edges at
    1080p), and light bounced off a thin dark part beside a bright one is no
    longer brightened at the seam; drafts and finished frames alike, nothing
    for a reel to tune. The lighthouse final reads 0.031 per cent at its
    worst and fails 14 of 60 readings; re-rendered, the rail clip reads 0.004.
    Older lit films fail it until they are rendered again. The check is
    `node Scripts/reel-sparkle.mjs <mp4>`, also run by `Scripts/reel-floors.mjs`
    as `15 still`; in the skill, floor 4 of `recipes/reels.md` (the light).
- **The loud parts are clean.** No crackle, fizz or flattened hits where the
  score is biggest. (The user on the sports car film, 2026-12-20: "really
  obvious sound compression issues on the loud parts - clipping and staticy
  noise".) The score had been clipped to make it louder, and the copy on the
  Reels page had its sound encoded a second time at 160 kbps. Loudness is never
  bought with distortion, and a film's sound is encoded once. Check: the judge
  names a film whose sound is under 250 kbps AAC; a take's `master.crackle`
  reads `heard: false` (`Scripts/music-model/crackle.py`). Landed:
  `Scripts/music-model/master.py`, `queue/bin/reel-add.mjs`,
  `Scripts/sizzle-judge.sh`, `recipes/reel-edit.md` (Music and sound).

## Building a made thing on film (the sports car, 2026-12-17)

The user on drafts 1 and 2 of the sports car reel. Creative direction, not
rules; the craft floors above still apply.

- **It stands on its floor.** "leaning, off the ground!!" Never key a model
  layer's tip (rotationX) to look from higher; that pitches the object against
  the room's floor. Move the camera (`set_camera` keys). Check every tyre or
  foot touches the floor in stepped frames. Task:
  a-model-stands-on-the-floor-in-one-shared-3d-wor. Landed in the skill:
  `recipes/product-shots.md`, Placing.
- **Believable means assembled.** "I expected separate panels like an actual
  car. Otherwise you have no gaps anywhere. It's not believable." Each visible
  piece its own part with shut lines between, grouped as it is assembled
  ("grouped heirarchically so they move as a unit"), so the build shows pieces
  arriving and seating, not one shell appearing ("the body come in
  immediately, with no modeling, just one unit"). Landed in the skill:
  `recipes/modeling.md`, Machines.
- **Cut in, never stuck on.** "You left no indentations, for example, for the
  headlights, so they have to be painted on", "weird primitives on the
  headlight areas". Lamps, grilles and intakes sit in openings with depth.
- **Every piece earns its place.** "parts that flow in but add no
  definition", "Details should feel intentional." A part that adds nothing
  seen is left out.
- **No boxes standing in for soft things.** "the boxy interior parts, the
  rectangle seats, the cubic side mirrors ... feel unpolished."
- **Show what the glass is for.** "the interior isn't visible because the
  glass is pretty opaque. It's ok to be tinted but ideally we can see some
  amount of interior."
- **Smooth light, smooth surfaces.** Speckle on the floor (task
  rendered-light-is-smooth-no-static-or-speckle-on, fixed in the renderer
  2026-12-18, craft floor 13; draft 2 "the floor is far far better") and bands across the bonnet (task
  smooth-bodies-shade-smoothly-no-bands-or-ridges).
- **Reread the task log before every draft, not only at the start.** Draft 2
  kept the rotationX tip and the one-piece shell although USER notes saying
  otherwise had landed in the task log (14:30Z, 14:33Z) while draft 1 was
  being judged. Before each export, list every USER line in the log and tick
  it off against the film; a note that needs a tool not yet built means
  releasing the task behind that tool, not shipping around it.

### Draft 3 to the final (2026-12-19)

- **A shape is not one blob.** USER: "Things needs to fit into place and be
  modeled independently, not one big car body blob". Every panel is cut from
  one smooth surface and kept as its own closed part, so the gaps are even and
  the neighbours flush; the film then proves it by opening a door, the bonnet
  and the engine cover. Landed in the skill: `recipes/modeling-surfaces.md`
  (`only`), `recipes/modeling.md`, Machines.
- **What opens must carry all of itself.** The first open door left its window
  floating a hand above it. Look at every opened piece at full size from the
  open side, not only shut.
- **One wide shot for a minute is a screensaver.** Draft 3 held one distance
  for 58 s; going in close on the engine, the first panels and the headlamp
  gave it somewhere to look. Landed in the skill: `recipes/product-shots.md`, 5.
- **Keep the lamps for the end.** Lit from the moment they seated, they told
  the ending early; dark until the doors shut, they close the film.
- **Read the log again the minute before an export.** The "final" went out
  three minutes after a set of notes on the draft landed, with none of them in
  it. USER: "are we going to fix all the complaints i had?"
- **Glass needs something to mirror.** USER: "i absolutely want the glass
  showing some kind of glassy reflections". The windscreen was real glass in a
  dark room, so it mirrored nothing. A long lit panel hung over the car gives
  it a sweep. The glass must also bow one way from foot to roof: with a flat
  spot in the middle the same panel came back as a closed ring. Landed in the
  skill: `recipes/product-shots.md`, 5.
- **The key light does not stand at the lens.** Every side-on shot glared
  because the light's height put it where the camera was. Same place.
- **No part is a placeholder.** USER: "parts of the engine are just cubes",
  "the mudflaps around the front wheels are just flat panels". A casting has
  ribs, rounds and bolts; a wheel arch curves with its tyre. Anything a lid
  opens onto is looked into: line the bay so no running gear shows.
- **A lamp is a light.** USER: "we should also have a sort of lens flare when
  crossing the beams that are shining". Lamps on a model now take a `beam`;
  it comes up and goes by itself as the camera crosses, never painted on.
- **Show it all open, then close it and stop.** USER: "when everything is open
  at the end, id love a 360 degree orbit around it before closing everything
  up and landing on it centered front".
- **Rubber is darker than it sounds.** A colour that reads black on a swatch
  reads mid grey on a big matte tyre under a studio light. Judge it in the
  shot.
- **No glaring mistakes in the example itself (2026-12-20).** A test reel
  exists to find rendering bugs and feature gaps, so keep the subject simple,
  but never so wrong that it distracts: a figure's arms join at the shoulders
  and bend only where elbows do (the lighthouse keeper waved from an arm
  growing out of his chin, queue/audits/2026-12-20-user-keeper-arm-from-chin.png).
  The user: "maybe try not to create examples with glaring problems like
  this". Look at every figure and made thing at full size once before posting.
- **Every reel has a small story with heart (2026-12-20).** The bar is "The
  last note" (queue/reels/2026-12-20-the-last-note-a-music-box-that-stops-one-short.mp4,
  plan in queue/audits/2026-12-20-new-3d-reels.json, build in
  Scripts/new-3d-reels/music-box*.mjs and music-box-tune.py). The user: "the
  music box reel was gorgeous ... creative, emotional, technically interesting,
  and rendered beautifully. the audio was lovely ... I would love all reel
  examples to have these whimsical, inspiring elements". What made it work:
  one object with a tiny story and a twist (it runs down one note short, then
  the last note sounds from inside the shut box); the machine IS the music
  (one note list places the pins and makes the sound, so picture and sound
  cannot drift); the sound made from scratch for that object (steel teeth's
  real overtones, two teeth a hair apart for shimmer, the wooden box, a small
  room, the workings, muffled through the shut lid), not a generic score laid
  over it; no words. Every reel, test reels included: find the whimsical,
  inspiring idea first, then let the technique serve it.
