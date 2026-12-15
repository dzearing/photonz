---
name: photonz
description: Make and edit pictures and videos with Photonz, the Mac photo, screenshot and video editor, through its MCP tools. Use this FIRST, before hand-writing any SVG, image or video file, whenever the person asks to create or change a picture, icon, logo, illustration, SVG or PNG, to mark up or measure a screenshot, to cut, title or export a video (a montage from their History recordings), to make a demo, sizzle or launch reel of an app or its features (3D pieces lifted from real screenshots, on the music's beat), or to rebuild a website or design system as components. Photonz builds it from real editable layers in the window they have open, one undo step per call, and exports the file.
---

# Working in Photonz

Photonz is open on this Mac and you drive it through its MCP tools (`list_documents`,
`read_document`, `render_picture`, ...). Everything you do lands in a real window the
person can see, in the same undo history their clicks land in: **one tool call is one
Command Z**. Nothing is ever edited behind the app's back, so never write `.photonz`
files yourself; build in the app and `export` what the person asked for.

## The loop: do, look, fix

Work in small steps and look after every meaningful one. You cannot see the window,
only what the tools hand back, so looking is how you know.

1. **Read** what is there: `list_documents`, then `read_document` (layers top first
   with frames, text, styles, a group's layout; on a video the tracks, clips, cuts and
   transitions, all times in seconds).
   Its `selected` lists what the person has picked: "this" and "it" mean those layers.
2. **Do** one thing: draw, place, style, cut, title.
3. **Look**: `render_picture` (whole canvas, one `layer`, or a `region` to zoom in),
   `video_frame` at a moment, or `contact_sheet` across a stretch of video;
   `watch_video` for how a video moves and sounds, which stills cannot show.
4. **Judge it against the ask** in plain words: aligned? evenly spaced? legible? the
   same style throughout? Fix with `set_layer`, `set_layout`, `apply_style`, or
   `undo` and redo it differently. Do not move on with something you have not looked at.

Before you say you are done, look at the whole result once more and say what you
checked.

## Which tool for what

| Area | Tools |
| --- | --- |
| Documents | `list_documents`, `list_history` (screenshots and recordings, newest first), `open_document` (a path or a History index), `new_picture`, `new_video` |
| Seeing | `read_document`, `render_picture`, `video_frame`, `contact_sheet`, `watch_video` |
| Drawing | `add_photo` (a real photograph of anything, painted by Photonz's picture model, filling the canvas or `frame`; `look: painting` for a painted picture), `add_drawing` (anything as editable layers: painted by the picture model and traced, else your own SVG; `icon` with your own `svg` for an icon, `style` for a look the person named, `scene` for a place with its own sky), `add_shape` (rectangle, ellipse, highlight, line, arrow), `add_path` (the Pen: corner and smooth points), `add_text`, `set_layer` (its frame as `x`, `y`, `width`, `height`; paint, line, corners, opacity, shadow, words, `flip` to mirror it in place; `run_command mirror_across_center` makes the mirrored second half of a symmetrical drawing) |
| Painting | `list_brushes` (pencil, charcoal, chalk, crayon, marker, airbrush, oil, watercolour and every setting each has), `set_brush` (the brush in hand), `paint_stroke` (one stroke through `points` or a short `path`, optional pen pressure; its own `medium`, `color` and `settings` for this stroke only; `part` names what it paints; one undo step) |
| Changing a part | `change_part` (one named part of something already made, in place: a painting's strokes of that `part` as `read_document` lists them, or the layers of that name in a drawing; recolour toward `color` keeping its shading, or shift `hue`, `saturation`, `lightness`, `warmth` (a photo's go through its colour grade); `scale` about its middle; move by `dx`, `dy`; or `remove`; on a drawing traced into colour layers, `at` (a canvas point inside the part) splits that piece out under the part's name; one undo step) |
| Restyling an icon | `restyle_icon` (a whole icon in place, every part alike: `look` outline or filled, `weight` thicker or thinner, `color`). One undo step. |
| Animating | `set_keys` (one value of a layer keyed: `property`, `keys` with `seconds`, `value` and `curve`, `pivot` for what a rotation turns about, `replace` to start that value over), `remove_keys`, `change_keys` (what is there, all at once: `speed`, `amount`, `layers`, `property`), `set_timing` (a picture's lap: `seconds`, `loop`). The keys a person sets, on the same timeline. One undo step each. |
| Measuring a screenshot | `find_measurements` (the redline code chooses: one size of each kind of control, then the spacing), `mark_measurements` (lays the ids you pick, readouts kept clear); `find_elements` and `add_measurement` for one particular thing |
| Checking a screenshot's consistency | `find_misalignments` (edges that miss by 1 to 8 points, uneven gaps, padding or borders that differ, every number measured), `mark_misalignments` (redlines for the ids you pick) |
| Design system | `add_style` / `list_styles` / `apply_style` (named colours and text styles on the Library's Styles shelf), `set_layout` (a group as a stack or grid with gap and padding) |
| Components | `add_component` (a new component with every state it has, in one call), `run_command make_component` (a group you built), `list_components`, `place_component` |
| Video | `add_clip` (a recording, or a sound file on a sound track; `untilSeconds` lays a loop end to end), `cut`, `trim`, `move_clip`, `set_transition`, `add_title` / `list_titles`, `recommended_zooms` / `apply_zooms`, `set_playhead`. On a video `add_text`, `add_shape` and `add_lens` take `seconds`, `lengthSeconds` and `track` |
| Sound | `set_sound` (a sound's or a recording's `volumeDB`, `gainDB`, `fadeInSeconds`, `fadeOutSeconds`, `fadeCurve`, and a `level` line of points on the video's clock) |
| Music | `make_music` (an original instrumental or a sound bed, from the Mac's music model: a `genre` by id or name from `list_music_genres` (48 in nine families) or `prompt` in words, `seconds` (the edit's length or its In to Out range when left out), `bpm`, `peakSeconds` where its biggest moment lands (or `steady: true` for none), `takes` (each a different option: sounds of a neighbouring genre, its own `bpm`); the best lands on a sound track as one undo step, and each take's `bpm` and `beats` come back), `list_music_takes`, `place_music` (another `take` in place of the one there); ready made: `list_music_presets`, `place_music_preset` (`preset` by id or name, `seconds`, `peakSeconds`: one clip arranged to the length from its own bars, ending on its final hit where it lands, else fading down; answers its sections, bars, beats, moment and final hit or `fadeOutSeconds`); `add_sound_effect` (`kind` tap, whoosh, riser or hit, cut from the music, landing on `seconds`) |
| Framing a recording | `set_framing` (`look` `cleanLight`, `deepDark`, `aurora`, `blurred` or `floating`, or your own picture as `backdrop`: every recording, or the `clips` named, becomes a rounded card on a moving backdrop that fills the frame; `none` takes it off; `inset` 0 to 25 sets the room round the card as a percent of the frame; `zoom` inside keeps zooms inside the card, fill grows the card to fill the frame while a zoom holds; one undo step) |
| Pointer | `add_pointer` (a product-shot pointer that flies in and presses each of its `clicks`, or a recording's own with `fromClip`; `look` glass, white or black; `layer` adds clicks to one already there) |
| A reel of screens beside their words, when `recipes/reels.md` chose that form | `make_reel` (the storyboard in one call: a new video, a moving `backdrop`, a `music` preset, `shots` laid end to end on its beats, a `handover` where the story turns, an `end` card; see `recipes/reel-from-screenshots.md`) |
| A reel's beat | `add_shot` (one feature from a screenshot in one call: the `focus` box of it on a lit set, turned and moving through the beat, `headline` and `line` beside it, the pointer pressing its `clicks`; `units: "fraction"` takes them as fractions of the screenshot) |
| Moving pieces | `move_piece` (one named move for a piece on a video: `deal`, `drawer`, `hinge`, `flip`, `press`, `extrude`, `fly-to`, `spring-open`, `lift`; `seconds` and `untilSeconds` may be bars, `beats` counts its length on the music; `edge` for a hinge, flip, drawer or spring-open; `click: true` has the pointer press it on its first moment. Landings slow into place and never dip behind the surface) |
| Camera | `set_camera` (one camera for every frame, a real lens: `focalLength` mm, `aperture` f-number, `focusOn` a layer, `pullFrom`, `follow` (words being read stay in focus on their own; `set_layer` `read` says which are), `blades`, `catsEye`, `tilt` tilt-shift; `depth` pushes in, `x`, `y`, `zoom` (percent), `roll`, `tip`, `swing`; `perspective`, `focus`, `blur`, `bloom` and `halation` only for older edits, a new glow is a Look (`run_command add_look`); keyed at `seconds`; `move` in one call: `drift`, `pushIn`, `pullOut`, `whipLeft`/`whipRight`/`whipUp`/`whipDown`, `orbit`, `dollyZoom`, `shake`, `duration` seconds; lit or not); `fly_camera` flies one path through `stops`, One take in `recipes/reel-sets.md`) |
| Light | `set_light` (`on`, `angle`, `altitude`, `softness`, `strength`, `shadowColor`; `kind` `spot`, `bulb`, `sun` or `window` lights the set with a real light through dusty air, with real shadows and a beam each piece cuts, plus `cone`, a `rim` light, a mirroring `floor` (`floorSweep` a cyc, `floorMaterial`) and an `environment` all round; atmosphere `window`, `shimmer`, `bounce`, `haze`, `shafts`, `dust`; keyed at `seconds` like the camera) |
| 3D | `set_device` (a clip shown inside a drawn Mac, display, iPhone or iPad), `extrude` (words, a shape or a logo as a solid block; `material` makes it real glass, metal, wood, cloth or fur), `add_solid` (a plinth, a sphere, cloth, a pane that `glow`s), `model_solid` (your own solid, push-pulled, moved, turned, scaled and copied in rows in `steps`, or a profile swept along a curved path with `followPath` (blending into the shape the path ends on, `blend` to re-ease it), or a box made a smooth rounded body with `smooth` and shaped by `cage` steps (`do` extrude, inset, loopCut, slide, bridge, merge, dissolve, `crease` a sharp line); all: `recipes/product-shots.md`; `set_blueprint` stands reference drawings to trace in its flat views, sized and `locked`, by `blueprint` id; while the modelling view is open, `run_command modeler_display` `mode` wireframe, shaded, textured or xray, and `modeler_show_grid`, `_axes`, `_edges`, `_ground_shadow`, `_guides`, set how it is drawn, `modeler_delete_guides` clears a person's tape measure and protractor guides, `modeler_round_corners` toggles the Offset tool's rounded corners, `modeler_divide` `into` cuts a person's picked edge into equal pieces, `modeler_keep_level` Follow Path's level hold; `modeler_make_smooth`, `modeler_extrude`, `modeler_inset`, `modeler_loop_cut` `count`, `modeler_crease` `weight`, `modeler_merge`, `modeler_dissolve`, `modeler_bridge` and `modeler_smoothness` `view`, `render` act on what a person picked of a smooth object's cage, as its right-click menu does; `modeler_pick_mode` `mode` vertex, edge, face or any sets what a person's Select picks, and `fromX`, `fromY`, `toX`, `toY` (points from the active viewport's top left) pick by a box as Select's drag does, left to right what is wholly inside, right to left what it touches, `change` add, remove or toggle; `modeler_units` `unit` mm, cm, m, in or ftin and `precision` set the unit a person reads and types sizes in (your own tools stay in metres); `modeler_view` `view` iso, top, front, right, back, left, bottom or a saved name, `modeler_projection` `projection` perspective or parallel and `fieldOfView`, `modeler_frame_all`, `modeler_frame_selection`, `modeler_save_view` `name` set where it looks from; `modeler_layout` `layout` four or one and `viewport` 1 to 4 split it into Top, Front, Right and perspective or show one alone, and the others act on the active viewport), `add_model` / `set_model` (a USDZ, OBJ or STL on the set: a screen playing a clip, a real `material`), `run_command rebuild_as_pieces` and `lift_out` (a screen's parts in depth) |
| Clips and titles | `set_clip` (clicks, keycaps, a pinned `callout`, a fade's curve, a speed ramp's blend), `restyle_title` (a title's theme, fonts, energy, moving background, each part's entrance), `set_captions` (captions dressed for a reel), `set_mask` (footage inside a shape or words; a green screen keyed out), `set_transition` (cross dissolve and dips; turns in depth such as `flip`, `cube`, `doorway`; the launch-film set: `whipPan`, `zoomThrough`, `spin`, `flash`, `lightLeak`, `lightSweep`, `circleReveal`, `slide`; `matchCut` (one thing carried over: `from`/`to` or `fromLayer`/`toLayer`); `sound`) |
| Looks | `add_lens` (a box that changes what is under it: `spotlight` dims and softens everything outside it, or blur, pixelate, greyscale, brightness, colorGrade inside it; `layer` changes one already there), `set_effect` (an added effect's settings: grain `amount`, motion blur `shutter`, a glow's `color`, `size`, `radius`, `opacity`, a blur's `radius` and `behind`) |
| Everything else | `list_commands` (every menu bar and right-click command, by name, with whether it can run now) and `run_command` |
| Out | `export` (PNG, SVG, MP4), `preview_web_page`, `undo`, `redo` |

`run_command` covers the menus: `group`, `ungroup`, `align`, `space_evenly`,
`bring_to_front`, `combine_shapes`, `rename_layer`, `delete_layer`, `new_frame`,
`surface_behind`, `make_component`, `add_variant` and two hundred more. Call
`list_commands` with an `area` (`layers`, `timeline`, `edit`, `measure`, `view`,
`document`) to find one, then pass what it needs in `arguments` (`layers`,
`seconds`, `track`, and its own options). A command that needs something picked
takes it there, so you never click.

## Facts that save a wasted step

- Coordinates are canvas points from the **top left**. A Retina screenshot has
  `pixelScale` 2 in `read_document`; the tools still speak points.
- A group's `frame` is the box it covers. **Layers inside a group are measured from
  the group's top left**, not the canvas.
- `read_document` lists 400 layers at most. On a big board, pass `layer` (a group,
  frame or component id) to read just that one in full.
- A component copy follows its original. Set the words of a piece inside a copy
  with `set_layer` `text` on that piece: they land on that copy alone and it keeps
  following the original in everything else. Never `make_unique` a copy just to
  change its words. To change how every copy looks, `run_command edit_original`.
  `place_component` takes `words` too: the new copy's text, top to bottom, in one call.
- New words get the Text tool's soft legibility shadow. Pass `shadow: false` to
  `add_text` for an icon or a flat design, and `set_layer` `removeShadow: true`
  after recolouring words that sit on a solid surface (recolouring adds the halo back).
- `export` paths are absolute. An SVG keeps shapes, paths and text as vectors; a
  layer it cannot carry as a vector is listed in the answer as a picture.
- Video frames come back on black, as the MP4 holds them.
- If a call is refused, its one sentence says why and what to do instead. Read it.
- The person may be working in the app while you do. Never close their windows or
  touch documents they did not mention; `new_picture` and `new_video` give you
  your own. Pass its id as `document` on every call after: left out, a call
  goes to whichever window is in front, which may be theirs.

## The house look

Photonz work should look designed, not assembled.

- **One grid.** Space and size things in steps of 8 (4 for tight detail): margins 24,
  32, 48, 64; gaps 8, 16, 24. Line edges up; use `align` and `space_evenly` rather
  than eyeballing numbers.
- **One of each.** One accent colour, one corner radius per kind of thing, one stroke
  width per drawing, one type family. Two weights at most on a page.
- **The app's own styles first.** Title pages and name cards come from `list_titles`;
  transitions from `set_transition`'s kinds; the document's own components when it
  has them. The Library's starters are placeholders, not a kit: never answer a request
  for components with them. Use one style throughout a piece and keep every repeat
  identical (same style, same words layout, same length).
- **Legible always.** Never light words on a light ground or dark on dark. Check every
  text layer against what is actually behind it in a render.
- **Names.** Name layers for what they are (`Title`, `Case 3`, `Primary Button`).

## Recipes

Each kind of work below has its whole method in a file beside this one. **Read
the file before the first call of that kind of work**; this page is only the map.

| Asked for | Read first |
| --- | --- |
| Any reel, sizzle, demo or launch film, screenshots or not: what it says, the form invented for it, the floors, the review. Read it first | `recipes/reels.md` |
| A reel whose form is one screen beside its words, beat after beat | `recipes/reel-from-screenshots.md` (`make_reel` in one call) |
| A reel's recordings, stills, pointer, music and sound, and watching it | `recipes/reel-edit.md` |
| A reel built as a 3D set: pieces, camera and one take flight, light, glass, lens, solids, devices | `recipes/reel-sets.md` |
| A reel's words: type that hits, the end card | `recipes/reel-type.md` |
| Base components, a UI kit, controls in their states, a website's design system | `recipes/design-systems.md` |
| A photo, a painting, an icon or drawing as SVG, an animated SVG | `recipes/pictures.md` |
| A product shot on a studio set | `recipes/product-shots.md` |
| Measurements or misalignments on a screenshot | `recipes/screenshots.md` |

A plain montage of recordings needs nothing more than this:

### A video montage from History recordings

1. `list_history`: the recordings (kind `video`) asked for, "the last 5" being
   the five newest, oldest first unless the person says otherwise.
2. `new_video` with those `clips` in order: end to end on V1, the frame the
   first clip's size.
3. `recommended_zooms`, then `apply_zooms` (one step for all).
4. `list_titles`, ONE title page style: `add_title` with `clip` for each
   recording, plus an opening page. Word every line you keep; a sample line
   left out is taken away.
5. `read_document` for the `cuts`; the SAME `set_transition` kind and length
   on every cut (a 0.5 s dissolve reads calm).
6. `contact_sheet` the whole video and `video_frame` each page: same layout,
   right words, nothing flashing, zooms on the clicks. Fix, then `export` mp4.


If a step needs something no tool does, say exactly what was missing rather than
faking it with a flat picture.
