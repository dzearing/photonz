# Reels: a sizzle, demo or launch reel

## The quick path: a reel of an app from its screenshots

When the ask is a short reel of an app's features and what you have is
screenshots, this is the whole build, about fifteen calls. Read "A sizzle reel"
below for the thinking (who it is for, the one message, which two or three
features carry it); do that first, in writing, and keep it short.

1. `new_video` at the planned length (1920 by 1080), then one moving backdrop
   under everything: `add_clip` `background` (Aurora, Light Rays, Liquid
   Gradient...) with `behind: true`, `seconds` 0 and `lengthSeconds` the whole reel.
2. Music first, so the beats set the cuts: `place_music_preset` (no wait) or
   `make_music` with `peakSeconds` where the end card lands.
3. One `add_shot` per feature, end to end on the beats. Each is one call:
   the screenshot's `path`, `seconds`, `lengthSeconds` (3 to 5 s), `focus` (the
   box of the screenshot that shows this feature, in its own pixels: a
   full-screen capture cropped to one panel, dialog or sidebar reads; the
   whole desktop does not), `headline` (four words or so) and `line` (one short
   line), and `clicks` (spots in the screenshot's pixels the pointer presses,
   the control the feature is about). It stands the part on a lit set turned
   toward the middle, settles it as the beat plays, sets the words big beside
   it and aims the pointer at where the spot lands on the turned screen. Shots
   take turns right and left; `side` `center` puts a wide one in the middle
   with its words above. `lit` false drops the light; `textColor` for a light
   backdrop. Its answer names the picture, the words and the pointer, so
   anything can be changed afterwards with `set_layer` or `set_keys`.
4. Where the story turns, a handover from the frames (`set_transition`
   `whipPan`, `zoomThrough` or `lightSweep` on that cut); plain cuts elsewhere.
5. The end card: `add_title` with a style from `list_titles`, then
   `restyle_title` in the backdrop's colours.
6. `watch_video` the whole reel and fix each line of its `problems`; then
   `contact_sheet`, `export` and `run_command save_as`.

Reach for the rest of this page only for what this path does not make: a
recording (`set_framing`, `lift_out`), a screen rebuilt as pieces that move on
their own (`move_piece`), a device, a camera move across the whole set.

## A sizzle reel: the brief, the storyboard, the build, the review

"Make a sizzle reel of X", "a launch video", "a reel out of these": the person
wants a film that carries one message to one audience. It is not screenshots
with words, music and transitions; that is a slideshow, and a slideshow fails
however polished each slide is. It is also not one shape refilled with new
footage. Every reel is designed for what it has to say, to whom, and where, so
two reels never come out the same. Do the understanding and the plan in
writing, before any tool call. The tools are in "Making a reel", "A demo reel"
and "Type that hits" below.

**First, understand what this film is for.** Look at everything you were given
(`list_history`, the screenshots and recordings, the product's own site if they
named one): every still, and frames from every recording, so you know what is
really there. Then answer, in a line each:
- **Who sees it, where, and how.** A homepage visitor who has never heard of
  the product, a person who already uses it every day, a room at a talk, a
  thumb scrolling a phone, someone reading an email. Where it plays decides
  most of the form before any idea does: whether there is sound, which way the
  frame faces, how long anyone will watch, whether it ends or repeats, whether
  anything may sit where the page puts its own words.
- **The one thing they should come away with**, in a sentence: what they will
  believe, feel or do afterwards. Not a list of features; the change in their
  mind.
- **What is implied but unsaid.** Read the ask for what it takes for granted.
  People who already own the product do not need it revealed or branded at
  them; they need to see what they did not know it does. Footage from one side
  of a product shown to people on the other side means the same pictures must
  mean something else. A feeling named in the ask (pride, calm, relief) is the
  film's tone, and the film's own look has to agree with it: lit glass and a
  big hit say "new and premium", which is wrong for a message about
  looseness, warmth or quiet. Write down each thing you took to be true and
  what you took it from.

**Ask only when you cannot tell, and then ask little.** If the ask and the
materials do not tell you who it is for, where it will play or what it should
get people to do, the film you would plan is a guess, and a guessed audience
or a guessed place makes the wrong film however well it is made. Then stop
and ask, before planning: at most three short questions, each saying how the
answer changes the film. Never ask what the captures show or what you could
infer; a clear ask gets no questions, and an unclear detail you can live with
gets an assumption written down instead.

**Then design the film for that message.** Every choice below follows from the
understanding, and the plan says why for each:
- **The form.** Length, aspect, sound, and the overall shape: does it build to
  a reveal, unfold as one continuous move, turn on a change of mind, or loop
  with no beginning or end? Sixteen launch films measured for this skill share
  one shape: a short hook, a long build, a peak, sometimes a dip of about a
  second, the reveal at about three quarters on the music's biggest hit, and a
  long quiet end card.
  It works because a launch to people who have never seen the product, with
  the sound on, earns a withheld reveal and a mark at the end. When the
  audience already has the product, the sound is off, the film repeats, or the
  message is an attitude rather than a thing to unveil, that reason is gone,
  and so is the shape. A film that plays behind other words is atmosphere:
  one slow motion that carries the point, with nothing to read and no
  events. Choose the form that carries this message; never adopt a shape
  because it is the one you know.
- **The idea**: one thread the whole film follows (a task carried through, a
  doubt answered, one object travelling, the familiar turning new). Weigh two
  or three for this message and say why yours fits best. Each beat leaves the
  viewer knowing or feeling something the next one needs; two beats that
  could swap places are saying the same thing, so one goes.
- **What to show.** What proves the message on screen rather than in words:
  the claim visibly happening. Of a dozen things the product does, show the
  two or three that carry the point. Plan only from what is in the materials
  and what the tools below can make: a logo, a screen or a moment you do not
  have is not in the plan unless you say where it comes from.
- **The pace** follows the meaning: it rushes where the story gathers
  momentum and breathes where the viewer must take something in. A film meant
  to calm moves slowly and evenly; a brag can burst. Launch films cut about
  every 1.3 s in the build, or let one moving camera do the cutting, and hold
  the reveal on two or three long shots; that is what their message needs,
  not a rule for every film.
- **The opening and the ending.** Frame 1 is one full-frame subject already
  moving, never a small strip, a blank page or a wall of words. The ending is
  where the message lands, so it is shaped by what the viewer should do next:
  the product's mark and a line when the film introduces it, the action to
  take when they already have it, nothing at all when the film repeats (its
  last frame flows into its first). Show the mark at most once.
- **Words.** A muted film tells its story in its words, so they are written
  for that; a film with sound can leave more to the picture and the music. At
  most four words a card, set as "Type that hits" says.

**Handovers carry the story.** A handover is how one beat becomes the next,
and it comes from what is on screen at both ends, never from a list. Look at
the last frame of one beat and the first of the next and find what they share:
a shape (match cut), a piece that carries forward and becomes the next frame,
a move that continues across the cut, a push into a control until it fills
the frame, the next shot appearing inside a shape of this one (`set_mask`
`maskedBy`), a set coming apart or assembling into the next screen, the press
in one shot and its result in the next (cut on the action), the light or the
grade turning on the hit, a word that holds while the picture changes. A plain
cut is the right handover most of the time, with its reason ("the action
carries on"). A designed handover is spent where the story turns, so that it
means something; a film where every cut is a device is decoration.
`set_transition`'s kinds are for when the content gives one a reason, never a
default on every cut. The launch-film set is quick and smeared where it moves:
`whipPan` (the camera whips across to the next shot), `zoomThrough` (flies into
one and out of the next), `spin`, `slide`, `lightSweep` (a band of light uncovers
it), `lightLeak`, `flash` (a hard cut under a burst of light) and `circleReveal`;
`direction` says which way the outgoing shot leaves and `motionBlur` false keeps
it crisp. One call per cut: `set_transition` `seconds` (the cut's own time from
`read_document`'s `cuts`, never the length), `kind` `whipPan`, `lengthSeconds` 0.4. Turns in depth (`flip`, `cube`, `swing`, `doorway`, `revolve`,
`pushInDepth`) read as a set changing; a `dissolve`, `blurThrough`, `dipToBlack` or
`dipToWhite` reads calm, and `push` and `wipe` read plain. `direction` is `left`,
`right`, `up` or `down`. A word card meant to hold across a transition keeps its
full strength with `set_layer` `keepThroughTransitions: true`. Left alone, reels fall into one order of devices (cut on
the action, an early zoom through, a word that stays, a match at the reveal):
read your handovers top to bottom and redesign any that came from habit rather
than from the frames.

**The look serves the message too.** Photonz can rebuild a screen as clean
pieces, part them in depth, light them, fly a glass pointer in to press a
control, and move a camera through it all. That is the look of a premium
launch, and it says "new, precise, polished". Use it when that is the message,
and use as little of it as the message needs: a screen recording simply
playing, a still with a slow push, a tight crop, hand-made type, a flat card.
Never float props (spheres, rings, pills, blocks) round the product; a viewer
reads them as clip art (the user, 2026-12-04). Atmosphere comes from light:
`set_light` `window`, `shimmer`, `bounce` and `haze`, slow and soft. Pick one
device per film (a run of one-word cards, a word in a second colour, a press
with a ring) rather than all of them. The story agrees with itself: what is
typed is what is found, the place searched is the place shown, a number that
changes changes for a reason, and a line that names an action (tap, press, drag,
space) has that action visibly happen on screen in the same beat. Words come from
this product's own language (its controls' names, its users' words), never the
reel habits every agent falls into: imperative pairs ("Type it. See it.",
"Measure it."), "Your turn." as the last line, a caption that only restates the
picture.

**Write the storyboard before building.** Keep it as
`<reel name>.storyboard.json` beside the export: `idea`, `opening` and
`endCard` in a line each, and `beats`, each with `seconds`, `shows` (which
pieces of which screen, never just "the screenshot"), `moves` (pieces,
pointer, type), `camera`, `words`, `handover` (with its reason) and `why`
(what the beat does for the message). When asked for another take, read the
earlier storyboard first and change the idea, the opening, the ending, the
order and most of the handovers; new music on the same story is the same film.

**Pieces, shots and clicks, when the look calls for them.** `run_command
rebuild_as_pieces` (`layers` [a still's clip]) turns a screen into panels,
cards, controls and real text lined up with the capture (`read_document`
names them). Only a picture is rebuilt, never a recording, and a whole-window
capture brings its chrome as pieces too: crop first or `simplify_pieces` it
away, and look at a frame. `pull_apart` parts every level in depth (a panel's
rows leave it), so lift one card whole by keying its own `depth` and `scale`;
`put_back_together` flattens the set. `run_command compose_shot` (`layers`
[the piece], `composition`, `lasting` [the shot's length, always]) frames what
the shot needs and moves the camera up to the cut: `hero` (one control),
`spotlight` (one panel), `macro` (a detail, or words passed as `layers`),
`stack` (steps), `fan` (choices), `line_up` (a flow, a before and after),
`flat_lay` (an overview), `title_room` (the words carry it), `turntable` (an
object, an end); pick the piece yourself, never repeat a
composition twice running, and give a tall narrow panel `macro` or
`spotlight`. A click on a rebuilt screen is `run_command click_it` (`layers`
[the piece or its words]): pointer, press, pop and camera in one step, landing
1.5 s after the playhead; leave 2 s between clicks on one set. The camera sees
words and backdrop too: place words where it will show them, and scale a
moving backdrop to 130 to 150 percent.

**What bites on a built set.** Each of these cost a reel a take:
- `rebuild_as_pieces` gives small parts (buttons, labels, rows) and a tool bar
  as one picture, never a whole panel. For a panel or a single tool that must
  move on its own, `duplicate_layer` the capture and key its `cropLeft`,
  `cropTop`, `cropRight`, `cropBottom` (percent of the picture; pictures only,
  not shapes). A wide thin strip (a timeline, a tab bar) reads better as one
  cropped still tipped back and skimmed than as pieces.
- Draw order is track order, not depth: a piece meant to sit behind a window
  goes on a track under it. A piece brought toward the camera is also pushed
  out from the middle by perspective, so place it by where it should land on
  screen; near the frame's edge it leaves the frame.
- A camera drift keyed at a few moments on `Ease in out` stops at every key, and
  a viewer sees the stair-step at once. Write it as one `set_camera` `move` `drift`
  instead, or key your own path with `ease` `autoBezier`, which carries the move
  through each key without stopping or turning a corner.
- `click_it` wants about a second of the set on screen before it, and
  `compose_shot` straight before a `click_it` on another piece leaves the
  pressed one out of focus: one or the other per moment.
- Depth of field: key camera `blur` off for a close-up a group has scaled
  rather than hunting its focus, and start `set_light` `shafts` only after any
  piece that fills the frame has settled, or the rays jump.
- A spotlight `add_lens` over the hero of a dense capture (ellipse, `dim` about
  30, soft and feathered) reads as a pool of light and quietens the rest; put it
  on a track under the words or it softens them too.
- A clip that fades in from nothing at a cut, or a card faded to black before
  one, leaves blank frames in the file: cut in at full. `add_clip` over a clip
  brings the new clip's own sound back at full: silence it again.
- `set_layer` `opacity` runs 0 to 1, `set_keys` `opacity` 0 to 100.
  `remove_keys` leaves the layer at the value it had at the playhead (opacity 0 if
  it was fading in there): `set_layer` the value you want right after.
- Add, then `trim`, then `set_speed`, and never trim a clip whose speed you have
  changed: the trim reads the wrong clock. To re-cut one, delete it and lay it again.
- Check the exported file, not only the document: `watch_video` on the export
  (`open_document` it) catches a held or black frame the edit does not show. A file
  has no cut list, so there it calls every hard cut a jump: read the export only for
  blank and held frames and the sound, and judge the cuts on the document.
- A shot that holds more than about three seconds needs something new in it (a
  press, a change, a reveal), not only a slow push: a viewer reads a held frame
  in a second and then waits.

**Sound, when there is sound.** Music sets the energy and the cuts follow it.
`make_music` at the length, with `peakSeconds` where the film's biggest moment
falls (or `steady: true` when it has none), then put the beats on its
`sections` and `beats`; sync the big moments, not every cut. Takes do not
always hit where asked: as soon as the music is in, `watch_video` with
`revealSeconds` at that moment and, if the sound does not lift there,
`place_music` another take from `list_music_takes` or move the moment to the
take's hit. Never make the hit by dipping the music's level and turning it back
up: everything louder at once is heard as the volume cranking up, not a hit, and
`watch_video` names it. Let a stem come in on the beat instead, or a take whose
own hit lands there. A film that plays muted has no music to lean on: its time comes
from the picture and its words.

**Watch, judge, rework, then export.** `watch_video` the whole film and fix
every line of its `problems` (step 8 of "Making a reel"). Then watch it as the
viewer named in your understanding, knowing nothing: write in a sentence what
the film told you, and compare it with the message. If they differ, the film
is not done, however good it looks. Then judge the craft, 0 to 5, on each
quality this film's form uses (the pointer and the press, camera and depth,
light, materials, spring timing, clean pieces, pacing, type, how it opens and
ends); score what is on screen, not what was planned, and call a quality n/a
when the film has no place for it. No quality under 3, an average of 3.5 or
more; rework the lowest first, and if a tool is missing to move one, say
which. Your own scores run high (about a point over a blind judge's on the
same film): score from a contact sheet beside a reference you admire, not from
memory of the plan, and when you can, have someone who has not seen the plan
score it. Then `export` and `run_command save_as` the `.photonz` beside it, with
the storyboard.

## Making a reel

A launch reel is short, fast and finished. Plan it by the second before the first
call: a hook in the first two seconds, a build, a peak, a breath before the reveal,
and an end card of four or five seconds with the music falling under it. Then reach
for these, each a technique that works on any footage:

1. **One frame, filled.** `new_video` 1920 by 1080 with the length you planned. A
   backdrop first: `add_clip` `background` (Aurora, Light Leaks, Liquid Gradient and
   the rest: a moving one) with `behind: true` and `lengthSeconds` the whole reel lays
   it under every picture track in one call. For a flat or gradient fill instead,
   `add_shape` a rectangle over the whole frame (`set_layer` `gradient` with two or
   three brand colours and `gradientAngle` makes it a ramp), then `run_command add_track_below`
   V1 (its answer's `addedTracks` gives the id) and `move_clip` it there. Put each
   recording on with `add_clip` `seconds` and
   `lengthSeconds` (it keeps that much of its start and covers nothing after), then
   `trim` `fromSeconds` to its best moment; `set_layer` `cornerRadius` and `shadow`
   float it above the backdrop. Check each answer's `replaced`: an `add_clip` over a
   clip cuts it.
   **Stills are pictures, never movies.** An art card, a dialog, a logo or an end
   lockup you have as a PNG, JPEG or SVG goes on with `add_clip` `path` (a screenshot
   in History by `historyIndex`), `seconds` and `lengthSeconds`: it lands over the
   footage, fitted to the frame, and cards one after another share one row. Name a
   picture `track` to cut it in between two recordings instead. Then keep it alive:
   `set_keys` a slow push on its scale, never a still held dead.
   A screen recording never sits between black bars: `set_framing` once frames every
   recording as a card on a moving backdrop (floating for a tilted, drifting card).
2. **Point the eye.** `add_lens` `does: spotlight` round the one control that matters
   (`shape: ellipse`, `dim` 60 to 75, `feather` 30 or more), for just the seconds it
   matters. `run_command punch_in` or `add_zoom` push in on it; `apply_zooms` follows
   the recorded clicks; `set_clip` `clicks: true` marks each click a recording kept,
   in the brand's accent (`clickColor`, `clickSize`), `clickStyle` ripple for a tap, pulse for a
   press that matters, spotlight to dim the rest round it. A recording made with
   Keep Shortcuts shows each shortcut pressed as keycaps with `set_clip`
   `keycaps: true` (`keycapLook` dark or light; `keycapPlace` auto keeps them off
   the clicks). To name a control while the camera moves, pin a callout to it:
   `set_clip` `callout` (two or three words), `calloutX`/`calloutY` (the spot as
   fractions of the recording, a click's x and y over its size), `calloutSeconds`,
   `calloutDuration`, dressed in the brand's accent with `calloutColor` and one
   arrow-label style as `calloutChip`. Its tip stays on the spot through zooms, camera moves and a
   lift, where a label added as a plain layer is left pointing at nothing. To lift a card, a
   field or a control OUT of a recording (it floats forward with a soft shadow
   and a rim of light while the rest dims, then settles back), draw a
   `spotlight` exactly round it with `add_lens` (`radius` its own corner radius,
   `seconds`/`lengthSeconds` the stretch it stays up, 2 to 4 s), then
   `run_command lift_out` with that lens in `layers`. Two to five spotlights in
   `layers` lift together as an exploded view, each at its own depth, while the
   camera sways slowly round them. It cuts from a recording filling the frame
   flat: not one `set_framing` has made a card, zoomed, or moved by keys, and
   do not `set_framing` the edit after a lift. For a
   product shot (a window turned in space on a set, the way launch films show an
   app), `add_pointer` puts a big glass pointer over it that flies in turning,
   presses each spot and sends a ring out: give `clicks` (`seconds`, `x`, `y`, the
   spot its tip presses on the canvas, at least 0.45 s apart), or `fromClip` to make
   the clicks a recording kept (`ripple` false for a quiet press). On a turned window, aim at where the button lands on
   screen, not where it sits in the picture. On a screen rebuilt as pieces, click
   with `run_command click_it` instead: it plays the whole performance (way in,
   lean, pop, shadow, neighbours, camera) in one step.
3. **Moves that land.** `set_keys` scale, position, opacity, blur or `rotationY` with
   curves that settle: `Ease out expo` for a quick arrival, `Ease out back` for a
   small overshoot, `cubic-bezier(...)` for your own. Never leave a frame dead still:
   a slow push of 100 to 104 percent across a held shot keeps it alive. For a move
   through the whole frame, move the camera instead of every layer. A named move
   is one call: `set_camera` `seconds` 2 `move` `pushIn` (or `pullOut`, `drift`
   for a slow creep under a held shot, `orbit` round the set, `shake` for a hit,
   and `whipLeft`, `whipRight`, `whipUp`, `whipDown` centred on a cut so it hides
   the join), with `duration` to stretch or shorten it; fast moves smear by
   themselves (`shutter`). Your own path is keys: `set_camera` `seconds` 1
   `depth` 0, then `seconds` 4 `depth` 300 with `curve` `Ease out`, and `roll`,
   `tip`, `swing` and `perspective` for the angle; `reset` puts the camera back.
   It pushes in on everything at once, and layers turned in 3D (`set_layer`
   `swing`, `tip`, `depth`) part around it. Pieces pulled apart in depth read as a real
   set once they are lit: `set_light` `on` true (or an `angle`, `altitude`,
   `softness`, `strength` and a deep `shadowColor` of the set's own tone) gives
   every piece a shadow cast onto whatever is behind it, further off and softer
   the further forward it stands, so leave the pieces' own drop shadows off.
   For a set that looks shot rather than drawn, give the light a `kind`: `spot`
   (a pool with a soft edge), `bulb` (a lamp in the scene), `sun` (hard, parallel)
   or `window` (a big soft source). Each renders the set by a real light through
   dusty air: the set becomes a wall, every piece stands in front of it by its
   depth and casts a real shadow shaped like it, the beam shows in the haze and
   each piece leaves a gap in it; `dust` 0.2 to 0.4 sets the motes, `shaftLength`
   how far the beam reaches. `global` is the painted light again.
   The light keys like the camera: `set_light` `seconds` 0 `angle` 150, then
   `seconds` 4 `angle` 60 swings it round the set so every shadow sweeps
   (`ease` as the camera's).
   `set_camera` `focus` (a depth) and `blur` soften what is far from it, each
   part of a turned window by its own depth, so a window swung away is sharp on
   one line and melts toward its far edge. Focus on a piece with `focusOn` (its
   layer id) or its `focusDepth` from `read_document`, never its keyed depth: a
   grown group grows its pieces' depth too. A rack focus is `focusOn` keyed at
   two `seconds` on a near piece and a far one. Only layers in space go soft: a
   flat backdrop takes depth of field once it has a depth (`set_layer` `depth`
   -40 puts it just behind). The same
   light dresses the set: `set_light` `window` 0.5 to 0.7 throws a window's panes
   across the set and bends them over every piece standing forward, `shimmer`
   0.25 to 0.4 a drifting caustic of light off glass or water, `bounce` 0.3 to 0.5
   the colours of what is near, `haze` 0.2 to 0.4 lit air at the edges, and
   `shafts` 0.5 to 0.7 god rays from the light's side that every piece cuts, so
   each leaves a darker gap in the rays behind it (best on a dark set; a lower
   `altitude` puts the light further off and the rays longer, `shaftColor` tints
   them). They key with `seconds` like the angle (key `angle` to sweep the rays
   and their gaps across the pieces), and keep the words over them legible. The
   lens finishes it: `set_camera` `bloom` 25 to 40 spreads a soft glow round
   whatever is brightest (white words and cards on a dark set, bright shafts),
   and `halation` 20 to 30 adds film's thin warm red fringe round bright edges;
   both key with `seconds` (a bloom swelling on a beat), and on a light set
   leave them at 0, since white on white has nothing to glow against. That is
   the set's atmosphere; never add props to it. Any
   shape, word or picture becomes a lit solid with `run_command` `add_effect` `kind`
   `material`, then `set_effect` `finish` (matte, glossy, frosted) and `roundness`
   in points (-1 curves the whole shorter half: a circle becomes a sphere), and
   `thickness` for the sides that show once it turns in space. `set_effect` takes
   the `effect` by its place in `read_document`'s list; `set_keys` and `remove_keys`
   with the same `effect` key one of its values (a bloom's `fringe`, a glow's size).
   A real object on the set (a laptop, a phone, a product) is a 3D model:
   `add_model` with the `path` of a USDZ, USD, OBJ, PLY or STL file on this Mac
   brings it in, lit by the scene light, its shadow on what is behind it; turn
   it with `set_layer` `swing`, `tip` and `depth` like any layer; `set_model`
   `surface` (from read_document's `model.surfaces`) and `show` (a clip's id)
   plays a recording on its screen. Only use models the person has the right to.
   To show the app itself inside a device (the Apple feature film shot), use
   `set_device` on the clip: `device` `macbook-pro`, `display`, `iphone` or `ipad`,
   `finish` light or dark. Photonz draws the device, so no file is needed; the
   clip keeps playing on its screen, fitted without stretching (`fit` auto,
   fill or fit), under a faint glass sheen with a soft floor shadow. It lands
   three quarter, looking a little down; key a slow turn with `set_keys` on
   `rotationY` (and `rotationX`, negative looks down on it) over three or four
   seconds, curve Ease out back for a turn that settles like a spring.
   `remove` true takes it out again.
   Words, a shape or a logo on a clear background become a real block with
   `extrude`: `look` satin (the standard), brushed, glass or graphite sizes the
   depth and a thin chamfer to the letters in one call; `depth`, `bevel`, `edge`
   (chamfer or round) and `finish` adjust it; `look` flat or `depth` 0 makes it
   flat again. Words keep their font's exact letter shapes, stay editable and
   turn with `set_layer` like a model. See "3D type, rarely" below before you
   reach for it.
4. **Words in time.** `add_text` with `seconds` and `lengthSeconds` for every card,
   four words at most; cards one after another share one track by themselves. Set
   them as a commercial does, never as captions (see "Type that hits" below): big,
   heavy, the key word set apart, a different place and entrance each beat. `add_title`
   with a style from `list_titles` for title pages and the end card, then make it
   the reel's own with `restyle_title`: a `theme` in the brand's colours (`recording`
   takes them from the footage under it), a `fonts` pair, `energy` punchy for a fast
   reel and calm for a quiet one, and a moving `background` (aurora, lightRays,
   liquidGradient and the rest) with `backgroundSpeed` slowed to 40 to 70 under a
   still end card so it breathes rather than busies. Every title of one reel wears the
   same theme and fonts. For footage inside big words, put the words on the track
   under the footage and `set_mask` the footage `maskedBy` shape; a talking head shot
   on a green screen loses its wall with `set_mask` `key` `color` (the wall's colour,
   read off a `video_frame`). Give each part its own beat with `restyle_title` `part` (a
   name or number from the title's `parts` in `read_document`): the headline
   `partIn` `kind` maskReveal `by` word, the line under it a `delaySeconds` later,
   and `partHold` `kind` push `amount` 3 on the end card so it keeps moving while
   it holds; `partOut` is how it leaves. `intensity` sets how big the moves are,
   `backgroundStrength`, `backgroundScale` and `backgroundShape` tune a moving
   background (`showBackground: false` leaves the words over the picture), and
   `sounds: true` lays the title's own whoosh and ticks under it.
5. **Time.** `run_command set_speed` and `add_speed_stop` ramp a dull stretch
   (`set_clip` `rampBlend` ramp glides between the speeds, hold jumps; `piece`
   names which ramp);
   `freeze_frame` holds the reveal. A fade from `run_command set_fade` lands softer
   on `set_clip` `fadeCurve` `Ease out`. A reel's handovers are designed from what
   the two shots share ("Handovers carry the story" in "A sizzle reel" above); a montage of recordings
   can use `set_transition` one kind on every cut.
6. **Finish.** `run_command add_color_grade` (then `set_keys` gradeContrast,
   gradeSaturation, gradeTemperature on it; `read_document` gives its values back
   in the same names) gives one look across every shot;
   `run_command add_effect` grain then `set_effect` `amount` 10 to 20 takes the digital
   edge off; glow on the end card's words; motion blur on anything that moves fast.
7. **Sound.** `make_music` writes the score to the reel's length: describe the mood,
   instruments and energy in words ("bright, confident synths and claps that build"),
   and give `peakSeconds` where the reveal or the end card starts, so its biggest
   moment lands there and it ends on the reel's last frame. The music is one piece
   shaped round that moment: it opens held back, builds with a riser, hits on the
   bar line nearest `peakSeconds`, and when there is room drops back to let a
   feature breathe and lifts bigger to the end, so put the quiet shots in its open
   and the reveal on the hit. A calm reel with no big moment (ambient under a set
   of screens) passes `steady: true` and stays even. Listen through the takes
   with `list_music_takes` and `place_music` a better one if it fits the cut better;
   cut on the `beats` it answers. Any music on the timeline is heard: `read_document`
   gives its `bars`, `beats` and `sections` (intro, build, drop) on the video's clock,
   every tool that takes seconds also takes `"bar 9 beat 1"`, and `run_command`
   `cut_on_every_bar` (or `cut_on_every_beat`) cuts the picked clips, else every clip
   but the music, on the music, inside the In and Out when both are set. Only when the music model is not set up (its
   answer says so; Settings > Music downloads it once), `add_clip` a loop with
   `seconds` 0 and `untilSeconds` the reel's end instead. Then `set_sound`
   `fadeInSeconds`, and a `level` that dips 10 to 14 dB under a voice, each point's
   `curve` `Ease in out` so the dip glides rather than steps. A voice over sounds
   finished with `set_sound` `eq` (`lowCutHz` 80 to 100), `compressor` (`ratio` 3)
   and `noiseReduction` light. Silence a
   recording's own sound with `set_sound` `volumeDB` -96. With captions,
   `run_command duck_under_speech` lowers the music under the voice, and
   `set_captions` dresses them for a reel rather than a lecture: `style` boldPop or
   karaoke, `show` oneWord or twoWords, a `wordColor` in the brand's accent, `size`
   60 or more on a 1080 frame.
   **Sound effects belong to the music.** Use few: the reveal, a send, a press
   that matters, a change of scene, never every tap, and at most one a bar
   outside the build into the reveal. Never lay the same sound twice. Make them
   from the song: `make_music` asked for the effect ("one fast airy whoosh",
   "a rising riser into a drop", "one big impact hit") in the song's own genre
   words and key, a few seconds long, a different take for each use; never a
   bare synthesised beep, click or noise burst. Sit them in the music: a tap
   about 5 dB under it, a whoosh about 4 under, the hit about 2 over, never
   more than 3 over and never so low it is lost, and no brighter than the
   music round it (`set_sound` `volumeDB`, then listen to the export).
8. **Watch it, every time.** After every meaningful change to a reel (a cut moved,
   music placed, titles added or retimed, a transition or a camera move), run
   `watch_video` on the whole reel, or on the stretch you changed (at most 120 s a
   call), and fix each line of its `problems` before you export. Stills cannot show
   what it measures: a frame that stutters or jumps, letters that jitter apart, blank
   or flashing frames, a transition that blinks (one frame changing more than 3 times
   its median), cuts and lines of type off the beat, a line gone before it can be read
   or too faint over what is behind it (3:1 at its worst tenth for display type), and
   the sound: silent stretches, clipping, loudness against -14 LUFS, whether the
   music rings out or is cut off at the end, and whether a hit lands and the sound
   lifts on the reveal (`revealSeconds`, else a marker named Drop or Reveal). Its sheet
   shows the frames that matter (each cut, each part of the music, every problem and
   the busiest motion), so look at it. A finding that is the design (a dark beat
   between two lines, a line meant to flash by) may stay; say why in your notes.
   Never leave Photonz for ffmpeg to judge a reel: if `watch_video` cannot measure
   something you need, say so.
9. **Check like a viewer.** `contact_sheet` across the whole reel, `video_frame` on the
   hook, the peak and the end card, and `read_document` to confirm each clip's
   `sound`, `fade`, `speeds` and `clicks`, each title's `title` settings and parts,
   the `camera`, and times. Fix what reads wrong, then `export` mp4, and
   `run_command save_as` with a `path` ending in .photonz so the edit itself is kept
   and can be opened and changed later.

## A demo reel of an app or a set of its features

"Make a sizzle reel of these features", "a demo reel of the app", "a launch video
of what shipped": slides of screenshots are not a demo reel. A demo reel takes the
app's REAL interface apart and moves the pieces in 3D, the way launch films do: the
part being talked about lifts off the screen, a pointer clicks it and it reacts with
a motion from the real world. Photonz lifts the pieces itself: `rebuild_as_pieces`,
`pull_apart`, `put_back_together` and `simplify_pieces` ("Pieces, shots and clicks"
in "A sizzle reel" above), lit by `set_light` under `set_camera`. Each piece then moves by
`move_piece`, the pointer presses with `run_command click_it`, a part of a
recording floats out with `lift_out`, and the app itself sits in a device with
`set_device`. For a beat from a screenshot, `add_shot` does the screen, its
light, its turn, its words and its pointer in one call ("The quick path" at the
top). Build it all in Photonz. The hand-written 3D web page kit in
`demo-reel/` is a fallback only for a motion none of these can make: say which
motion first, and read `demo-reel/README.md` before you use it.

1. **Screens first.** One screenshot per feature, the feature in its most telling
   state (the menu open, the picker showing, the dialog up), all at one size.
   Write each feature's headline (four words or so) and one line under it.
   **Remaking someone's video?** Take its frames apart first (`contact_sheet`, then
   the key frames close up), list every element and what it says, and rebuild each
   one as a real piece; keep their words and their order, change only how it moves.
   A video that belongs to a series keeps the series' opening and closing lines word
   for word, each on its own slide, and each logo gets a slide of its own after
   them: never two of these on one slide.
2. **A motion per feature, never the same twice.** Pick from how things move in the
   world, and fit it to what the feature does: cards dealt from a deck, a drawer
   sliding out, a door swinging open on its hinge, tiles flipping down, a key
   pressed, bars rising out of a chart, a name flying into a text box, a window
   dropping in, a menu springing up from the button that opened it. Each scene
   has a pointer that clicks the thing that matters on a beat, and the thing
   answers the click (it lifts, flips, swings, spins). Each of these is one
   `move_piece` call on the piece (`layer`, one piece a call): `move` `deal`, `drawer`, `hinge`, `flip`,
   `press`, `extrude`, `fly-to` (with `toDepth`), `spring-open` or `lift` (with
   `hold`, the seconds it stays up), and `click: true` has the `pointer` press it
   on its first moment.
3. **A lifted piece never leaves a copy of itself behind**: the spot it leaves is
   empty until it comes back, and the piece keeps the real control's corner
   radius, or its square crop shows when it lifts.
4. **Music before motion.** `make_music` at the reel's planned length, `bpm` about
   120, `peakSeconds` where the end card lands, in words that are cinematic and
   professional ("driving strings and piano, deep cello, orchestral percussion,
   brass swells, a quiet opening that builds to a heroic climax, wide dynamic
   range"); dance and trance words read as cheap under a product. Take the one
   whose loudness climbs steadily to the peak. Its `beats` set the grid: plan
   beat 0 is the music time of a bar line (the bar line nearest `peakSeconds`
   counts back by fours). Four bars per feature (8 s at 120 bpm) reads well;
   three felt rushed.
   **The ending is the music's last word, so get it right without changing the
   music.** Once the person likes a take, never swap it for another to fix the
   ending; ask first. A take keeps playing after its peak when it has room, so
   end it on the hit: find the song's key and its root from the audio (the notes
   of each bar and the bass under it), find the take's own big hit on that root,
   and play the bar before it (its leading chord) into it, joined on bar lines.
   Cut the hit at its exact note, ending just before the song's next note, so
   nothing of the song plays on, then let a reverb of that hit alone ring out over
   the last card. The reverb has to sound like the music: full range (no muffling
   low-pass), stereo, a hall a few seconds long, starting a few dB under the hit.
   Set the hit itself a few dB softer than it plays in the song. Never splice in
   a chord from elsewhere in the take without checking it is the root chord, and
   never use a fade that lets the next bar play underneath.
5. **Choreograph in beats.** Every move starts and lands on a beat or half beat:
   the headline in on the first beat of its bar, the click on a beat, scene to
   scene swinging through depth across the last beat. Titles first (the name,
   then a number that counts up), features, and the end card landing on the
   music's peak and holding still.
6. **Land softly, never through the page.** The easing that overshoots for life
   (back, spring) is only for things moving UP off the surface. Anything landing
   ON a surface decelerates into it (ease out) and never goes below it: a piece
   that dips under the page plane even a few pixels is drawn behind it and blinks
   out. Rotate a landing piece about the edge that keeps the rest in front of the
   page (a pane swings on its left edge toward the camera, tiles flip down toward
   it, a dialog tips on its top edge), keep every plate a hair behind its pieces,
   and never animate the depth of words that have landed (they re-rasterise and
   hop a pixel).
   **Brand marks and typed lines.** Draw a logo from the brand's own artwork in its
   current colours (never redraw it, and never a one-colour version of a colour
   mark) and bring it in the way the brand's own films do; tracing its outline
   reads as wrong. A line that types in has every letter laid out unseen from the
   start, so a centred line never shifts as it grows; its I-beam cursor stays solid
   while typing, blinks when idle, and waits a beat or two before a second line.
7. **Check the beats before the whole.** `video_frame` each scene's key beats and
   a `contact_sheet` across them before you `watch_video` the whole reel; fix every
   problem it names, then look again where the person says it looks wrong. Only
   the beats you highlight move: of a dozen shortcuts, play three.

## Type that hits

A reel's message is its type. Type that reads as captions (one small line, bottom
centre, the same size, place and entrance every time) loses the viewer. These are
techniques for any words and any brand, not designs to copy:

- **Size is the message.** On a 1080 frame the headline's capitals are at least 75 px
  (`fontSize` about 110 for SF Pro) and the hero line's at least 130 px (`fontSize`
  about 190). Measure with `video_frame`: cap height is roughly 0.7 of `fontSize`.
- **Weight.** `weight: "black"` or `"heavy"` (or a number, 100 to 900) for the
  headline; `"light"` for a quiet second line beside it. Two weights a frame.
- **Tight and stacked.** Big type is set tighter: `tracking` -0.02 to -0.04;
  stacked lines `lineHeight` 0.9 to 1.0. Small labels go the other way: 0.1 to 0.2.
- **The key word leads, when there is one.** `emphasis: [{"text": "<the word>",
  "color": "<accent>", "weight": "black", "scale": 1.3}]` sets one word apart in
  the same line: colour, weight, size or `fontName` (`New York` is the system
  serif). The last word in the accent colour is the move every reel reaches for
  (four of six in one eval), so it reads as a template: prefer weight, size or the
  serif, and colour a word at most once in a film, where the product's own colour
  means something.
- **Hollow for the loud word.** `hollow: true` (or a thickness, 0.02 to 0.06 of the
  size) draws letters as outlines only: a big hollow word behind or beside a filled
  one, never a whole paragraph.
- **A ramp, sparingly.** `gradient: ["#...", "#..."]` runs colour through the
  letters, for a hero line, and `colorFlow` moves it (`settle` runs once and
  stops, `flow` keeps going). Plain white or black otherwise, and never on 3D type
  or the end card's name.

### The end card, and 3D type, rarely

Ninety six launch film end cards were studied for this skill (Google, Nike,
Spotify, Airbnb, YouTube, Duolingo, Microsoft's product films and more). Not one
ends on extruded 3D letters. They share a shape:
- **A small, crisp wordmark** (or the icon beside it), about a quarter of the
  frame across at the median, centred, on a plain or softly lit backdrop, with
  at most one short line or address under it. Never a word filling the frame.
- **One colour.** White, black or the brand's one colour; colourful logos keep
  their own flat colours. No gradient across the letters, no gloss.
- **Light and motion do the work.** A slow push in, a light that travels across,
  a few degrees of turn, the music falling away. The card holds four or five
  seconds and keeps barely moving.

So the end card is flat by default: `add_text` (or the brand's logo) at about a
quarter of the width, `reveal` maskReveal, a slow `scale` key of 100 to 104 over
the hold. That median is where every agent lands (three films of six in one eval
ended on the same centred mark with one grey line under it, on near black), so
make it this film's own: let the last beat's subject settle into the mark's place
or hand its shape or colour to it, put the mark where the film's composition has
been living rather than dead centre when the film has a side, and set the line
under it in the film's words, not a tagline formula. Reach for 3D only when the name should read as an object (a product
launch about craft, a logo held like a badge), and then keep it restrained:
- `extrude` `look` satin, brushed, glass or graphite on ONE solid colour (a light
  neutral for satin and brushed, the brand's colour for glass). Never gloss,
  never a gradient, never a round bevel on a heavy weight: that is the puffy
  plastic look that reads as amateur.
- A regular to bold weight, not black: the thin chamfer needs room to catch
  its line of light.
- Barely turned: `set_layer` `swing` -14 to -6 and `tip` 4 to 8, settling over
  the hold rather than flying in from 70 degrees.
- Let the light sweep: two `set_light` keys over the hold (angle 50 to 140,
  altitude about 55) run a line of light along the chamfers; that is the move.
- **The message before the UI.** On a benefit beat, the line stands alone on the
  backdrop for half a second or more before (or after) the screenshot, never small
  under it. Move the type round the frame between beats: top left, centre, beside
  the product, never the same place three lines running.
- **Every line comes in by its pieces.** `reveal` on `add_text` or `set_layer`:
  - `{"style": "maskReveal", "unit": "line"}` rises out of its own baseline, the
    premium headline entrance; `"unit": "word"` for a punchier one.
  - `{"style": "riseAndFade", "unit": "word", "curve": "Ease out back"}` words that
    pop and settle on a hit.
  - `{"style": "trackIn", "unit": "letter"}` closes up from wide spacing, calm.
  - `{"style": "blurIn", "unit": "letter", "order": "random"}` sharpens out of a haze.
  - `{"style": "typewriter", "unit": "letter", "staggerSeconds": 0.04}` types a prompt.
  - `{"style": "slamIn", "unit": "word", "landSeconds": <downbeat>}` comes down
    onto the line from big, fast: the word that hits the drop.
  - `{"style": "popIn", "unit": "letter"}` grows each letter past its size and
    back; `{"style": "spinIn", "unit": "letter"}` turns each into place.
  - `{"style": "weightIn", "unit": "letter"}` brings each letter in thin where it
    stands and thickens it to its own weight, the variable-font entrance; set the
    line heavy or black so there is a weight to grow to.
  - `"fromWeight"` on any style starts every piece at that weight (a word or 100 to
    900) and moves it to its own on the way in: `{"style": "slamIn", "unit": "word",
    "fromWeight": "thin"}` slams in and gets heavier as it lands; `maskReveal` with
    `"fromWeight": "light"` rises and fills out. A word set apart at black thickens
    further than the rest. `"fromWeight": "none"` takes it off.
  - `swingIn`, `flipUp`, `flyInFromDepth`, `tiltSettle` turn in depth; one per reel.
  `staggerSeconds` spaces the pieces (0.03 a letter, 0.07 a word), `order` is
  `forward`, `reverse`, `centerOut` or `random` (with `seed`).
- **On the beat.** `"landSeconds": <a beat from make_music's beats>` makes the last
  piece arrive on that beat (its settle runs on past it); `"seconds"` starts it there
  instead. Use a different
  style for the hero line than for the lines before it, so the peak feels different.
- **Alive after it lands.** `set_keys` scale 100 to 104 (or a small position drift)
  over the hold, so no line sits dead still. `set_keys` `tracking` (thousandths of
  the type size, as Photoshop counts) from 0 to 150 over the hold spreads a line as
  it breathes; 0 to 400 with opacity going out is a line that tracks out as it fades.
- **Weight and width are dials.** The system face (and any face with the axes)
  draws every weight between 100 and 900 and every width between 50 and 150 percent:
  `stretch: 70` on `add_text` or `set_layer` sets a condensed headline, 125 an
  expanded one. `set_keys` `weight` from 300 to 900 thickens a word as it lands (pair
  it with a slam or a pop, landing on the same beat); `set_keys` `stretch` from 100 to
  140 over the hold opens a word out wide; `set_keys` `lineHeight` (percent of the
  size) from 90 to 140 opens a stacked headline about its middle. The box follows the
  words, so nothing wraps on the way. One dial per line: a headline that thickens,
  stretches and tracks at once reads as noise.

- **A title page takes all of it.** After `add_title`, `read_document` names its
  words' layers; `set_layer` on one gives it a weight, a key word, tracking or a
  reveal, and the title keeps them when it lays itself out again.
- **The message before the product, then beside it.** On a light backdrop (a
  backdrop clip on V1, `run_command add_video_track` for the product on V2), set
  the line big on one side, land it on a beat, then `set_keys` the product's
  `position` in from the far side on the next beat at about half `scale`, so it
  sits beside the words, never under them. Move the side each beat.

Check each beat with `video_frame` on it and a quarter second before: the words
