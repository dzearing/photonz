# Reels: a sizzle, demo or launch film

This page is how to think about a film: what it says, the form that says it,
the floors no reel goes under, and the review. The tools live beside it, read
the ones this film needs:
- `recipes/reel-from-screenshots.md`: `make_reel`, a plan built in one call.
- `recipes/reel-edit.md`: recordings and stills on a timeline, pointing the
  eye, time, the finish, music and sound, and watching it.
- `recipes/reel-sets.md`: a built set in 3D: screens as pieces, the camera
  and a one take flight, real light, glass, lens, solids, devices, moves.
- `recipes/reel-type.md`: words that hit and the end card.

## What it has to say, before what it looks like

"Make a sizzle reel of X", "a launch video", "a reel out of these": the person
wants a film that carries one message to one audience. Screenshots with words,
music and transitions is a slideshow, and a slideshow fails however polished
each slide is. Plan in writing before any tool call.

**Understand what it is for.** Look at everything you were given
(`list_history`, the screenshots and recordings, the product's own site if
they named one): every still and frames from every recording. Then a line each:
- **Who sees it, where, how.** A homepage visitor who never heard of it, a
  daily user, a room at a talk, a thumb on a phone, an email. Where it plays
  decides much of the form: sound or not, which way the frame faces, how long
  anyone watches, whether it ends or repeats.
- **The one thing they come away with**, in a sentence: the change in their
  mind, not a list of features.
- **What is implied but unsaid.** People who own the product need to see what
  they did not know it does, not a reveal. A feeling named in the ask (pride,
  calm, relief) is the film's tone, and its look must agree: lit glass and a
  big hit say "new and premium", wrong for warmth or quiet. Write down each
  assumption and what you took it from.

If the ask and materials do not say who it is for, where it plays or what it
should get people to do, ask: at most three short questions, each saying how
the answer changes the film.

**Imagine the film first, then build what you can.** Write in a few lines the
film you would make if the tools could do anything, then the one you can make
today. Where the second is smaller, say so in your notes; never shrink the
idea silently to fit the tools.

## The form is invented for each film

The failure to avoid is sameness: a screen on a card, a headline beside it, a
pointer clicking, a purple aurora behind, cut to the next card. Each choice is
fine alone; made by default every time they read as a template, cookie cutter
and amateur. The answer is not a better template: decide each film fresh.

Start from the message, then ask what form would carry THIS message for THIS
product, and weigh several before picking. A film about panes of a terminal
was shot as glass panes lit in a dark hall, music cut to them, and read as
made for its subject; the same tools on a cards-and-headline layout read as a
slide deck. The form came from the product.

**A palette, not a recipe.** Any of these can be right, alone or mixed:
- hard cuts between composed frames, when the rhythm wants it;
- one camera flight through a world built from the product (`fly_camera`,
  `recipes/reel-sets.md`), the stage built first and things waking as the
  camera reaches them, never stopping on groups;
- a transition invented for this film: a pane becomes the next shot, a line
  of text turns into a road, a control pushed into until it is the frame;
- one hero object studied in light;
- a typographic piece, where the words are the picture;
- a real recording of someone using it, simply playing. Footage of use
  beats stills of results: film the window (not the screen) while the work
  is done at a hand's pace, the pointer visible where the hand is, a beat of
  stillness before each action so the eye arrives first, and trim the waits.
  Photonz films itself this way in its scripted walks (`filmStart` and
  `filmStop` round the steps, `seconds` on a drag for its pace);
- the screen mocked up cleanly (a web page with `preview_web_page`, or a
  `new_picture`) and shot, so each key shot holds exactly what the story
  needs rather than what a screenshot happened to contain.
Notice when you reach for what you used last time; if the last film's viewer
would know this one as the same format, say why that is right here. Screens
as materials do not make it a screens-on-cards film: a screen can be the
world flown through, the object lit, the thing mocked up and shot close, or
the words. `make_reel`'s layout (`recipes/reel-from-screenshots.md`) is the
one agents have reached for every time, so it is chosen only with a reason
another form could not answer.

**The shape.** A build to a reveal, one continuous move, a change of mind, or
a loop. The launch shape (a short hook, a long build, a peak at about three
quarters on the music's biggest hit, a quiet end card) is for people who have
never seen the product, sound on. When they already have it, the sound is off,
it repeats, or the message is an attitude, the shape goes too. A film behind
other words is atmosphere: one slow motion, nothing to read.

**The idea** is one thread the film follows (a task carried through, a doubt
answered, one object travelling, the familiar turning new). Weigh two or
three. Each beat leaves the viewer knowing something the next needs; two
beats that could swap say the same thing, so one goes.

**What to show** proves the message on screen: the claim visibly happening.
Of a dozen things the product does, the two or three that carry the point.
Plan only from the materials and what the tools can make.

**The pace follows the meaning**, never a cut rate: it rushes where the story
gathers and breathes where the viewer must take something in. A calming film
moves slowly and evenly; a brag can burst. Count words, not cuts: each line
holds still and sharp for its reading time.

**The opening and the ending.** Frame 1 is one full-frame subject already
moving, never a blank page or a wall of words. The ending is where the viewer
should go next: the mark and a line when the film introduces the product
(`recipes/reel-type.md`), the action to take when they have it, nothing when
it loops. The product's link, when there is one, held readable for 2 s or more.

**Questions worth asking each time**
- Does each moment show one thing, in the order a reader takes it in (left
  to right, top to bottom)? Is anything on screen that need not be?
- Are the camera, light, material, focus and grade saying something, or just
  there?
- Is the pointer there because a person's action is the point, or by habit?
  Not every film needs one. When it clicks, it clicks a real control and the
  control answers in the next frames.
- Is the backdrop chosen for this film, or left on a default? A dark set, the
  product's own colour, paper, a real room or no backdrop at all are as
  available as any moving one.
- Does a change arrive with its cause? A pane that glows after its words have
  typed reads as late: the colour comes in as the words do.
- Is the colour quiet enough that the material reads first?
- When someone says it reads as a slideshow, did the structure change, or
  only a number inside the same structure?

## Handovers carry the story

A handover is how one beat becomes the next, and it comes from what is on
screen at both ends, never from a list. Find what the last frame of one beat
and the first of the next share: a shape (match cut), a piece that carries
forward, a move that continues, a push into a control until it fills the
frame, the next shot inside a shape of this one (`set_mask` `maskedBy`), a
set assembling into the next screen, the press and its result (cut on the
action), the grade turning on a hit, a word held while the picture changes. A
plain cut with its reason is the usual handover; a designed one is spent where
the story turns, or it is decoration.
`set_transition`'s kinds (the table on the map) are for when the content gives
one a reason: one call per cut, `seconds` from `read_document`'s `cuts`,
`lengthSeconds` about 0.4, `direction` (`left`, `right`, `up`, `down`) the
way the outgoing shot leaves. Turns in depth (`flip`, `cube`, `swing`,
`doorway`, `revolve`, `pushInDepth`) read as a set changing; `matchCut` is
the morph: one thing flies and grows into its place in the next shot as the
rest dissolves (`from`/`to` are shares of each shot; between title pages,
layers named alike move into place). `dissolve`, `blurThrough`, `dipToBlack`
and `dipToWhite` read as calm; `push` and `wipe` as plain. A word card meant to
hold across a transition keeps its strength with `set_layer`
`keepThroughTransitions: true`.

## The look serves the message

Pieces in depth, lit, a glass pointer pressing and a moving camera say "new,
precise, polished": use as little as the message needs (a recording simply
playing, a still with a slow push, a tight crop, a flat card). Never float
props (spheres, rings, pills, blocks) round the product; they read as clip
art. Atmosphere comes from `set_light`, slow and soft. One device per film (a
run of one-word cards, a word set apart, a press with a ring), not all. The
story agrees with itself: what is typed is what is found, and a line that
names an action has it happen in the same beat. Words come from the product's
own language, never reel habits: imperative pairs ("Type it. See it."), "Your
turn." as the last line, a caption restating the picture.

**Write the storyboard before building**, as `<reel name>.storyboard.json`
beside the export: `who`, `oneThing`, `idea` (and the ones turned down),
`form` (and the others weighed), `opening`, `endCard`, and `beats` with
`seconds`, `shows`, `moves`, `camera`, `words`, `handover` (with its reason)
and `why`. Another take reads the earlier storyboard first and changes the
form, idea, opening, ending, order and most handovers; new music on the same
story is the same film.

## Floors no reel goes under

Whatever the idea, a finished reel has none of these. Each has a check; run
it on the frames named, not on the plan.
1. **Words on an object stay on it** through the lens and every move: put
   them on its face. Check: `watch_video`'s `stageFloors` names any laid over
   a solid instead (floor 1).
2. **Things on a floor stand on it**, level, never sliced into it or hanging
   over it; a reflection starts at the bottom edge. To look from higher, the
   camera moves, never the object's own `tip`. Rising out of it is fine.
   Check: `stageFloors` floor 2, then `video_frame` where each piece lands.
3. **Moving pieces never jump back or pass through each other.** Check:
   `watch_video` (a jump is a hitch) and frames where pieces cross.
4. **The light does not change by accident.** It holds from shot to shot
   (within a fifth in brightness) unless the plan says it changes, and
   switching something on adds light, never takes it away; no static, no
   pixels blinking. Check: frames either side of each cut and switch-on;
   `Scripts/reel-specks.mjs --reel <mp4>`, `Scripts/reel-sparkle.mjs <mp4>`.
5. **Glass reads as an object**: its face clearly brighter or different from
   what is behind it, what is behind it diffused. Check: `stageFloors`
   floor 5 (clear glass that lets what is behind show through as it was),
   then `video_frame` close.
6. **Dust stays a glint up close**, never a disc. Check: the closest frame.
7. **A click lands on a control and the control answers.** Check: the frame
   of the press and half a second after.
8. **The closing link is readable**, strong against what is behind it (4.5 to
   1) for 2 s or more.
9. **Everything meant to be read can be read** at its size and for its time,
   and sharp: focus, glow, bloom and smear soften what the viewer need not
   dwell on, never a line they read, never the link. Check: `watch_video`'s
   line problems and its `softWords` (edges against the frame drawn flat);
   off an export `node Scripts/reel-sharpness.mjs --reel <mp4>`. A 256 px
   contact sheet hides blur: judge words from full size.
10. **The camera does not yo-yo.** Pushing in and pulling out give emphasis;
    the defect is in, out, in, out by habit (no more than one reversal of
    distance in any 6 s). Nor does a long move pulse at its keys:
    `Auto Bezier` on all its keys. Check: `node Scripts/reel-steady.mjs --reel
    <mp4>`.
11. **Every change tweens; nothing is hidden by hoping it is covered.** A
    piece leaving fades or moves out on its own, a clip or crop grows or
    shrinks, blur eases down, opacity never goes back and forth inside one
    handover. A 3D pane keyed out as another keys in cross-dissolves.
    The built-in transitions do this for layers that end or start on their
    cut; your own keys break it: opacity keys a frame apart, a crop keyed to
    jump, a layer switched off instead of faded.
    Check: `watch_video`'s `weirdFrames` (each piece of each transition drawn
    alone) is empty.

## Watch, judge, rework, then export

`watch_video` the whole film and fix every line of its `problems` ("Watch it,
every time" in `recipes/reel-edit.md`). Then watch it as the viewer named in
`who`, knowing nothing: write in a sentence what the film told you, and
compare it with `oneThing`. If they differ, it is not done, however good it
looks. Then judge the craft, 0 to 5, on each quality this film's form uses
(pointer and press, camera and depth, light, materials, timing, clean pieces,
pacing, type, opening and ending), on what is on screen, n/a where the form
has no place for it. No quality under 3, an average of 3.5 or more; rework
the lowest first, and if a tool is missing to move one, say which. Your own
scores run a point high: score from a contact sheet beside a reference you
admire, not from memory of the plan. Then `export` (a lit set: trial cuts
with `draft: true`; the final once without) and `run_command save_as` the
`.photonz` beside it.
