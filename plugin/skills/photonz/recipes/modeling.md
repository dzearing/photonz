# Modelling a solid to size

`model_solid` builds real geometry: faces, edges, true curves, closed solids.
Read this page first, then only the one deeper file the object needs.

| The object is mostly | Read |
| --- | --- |
| Flat faces and straight edges: boxes, walls, openings cut through, rows of copies, roofs, rounded or bevelled edges | `recipes/modeling-hard-surface.md` |
| One soft rounded body you shape by pulling points: a handheld device, a pebble, a bottle | `recipes/modeling-smooth.md` |
| Organic, grown forms: a creature, a hand, a gourd, roughed out as a skeleton of balls, then sculpted with brushes; any part remeshed into a sculpt | `recipes/modeling-sculpt.md` |
| Panels that follow lines you draw: a vehicle's body, a fairing, a moulded shell, a patch between curves | `recipes/modeling-surfaces.md` |
| A profile carried along a line: trims round an opening, rails, pipes, coils, a lathe-turned body, one shape turning into another | `recipes/modeling-sweeps.md` |
| A real object you have drawings or photos of | `recipes/modeling-reference.md` |
| Paint, glass, lamps; boards, tiles or grain in real sizes | `recipes/modeling-materials.md` |
| Wood: species, floors, beams, frames, stains | `recipes/modeling-wood.md` |
| Painted walls, stone, tile, brick, concrete, carpet, rails | `recipes/modeling-architecture.md` |
| Trees, shrubs, hedges, a lawn, potted plants; water in a pool, a pond or a glass | `recipes/modeling-nature.md` |
| Light a room or a building: the sun by place and time, lamps, dusk, a day passing | `recipes/modeling-light.md` |

Staging and filming a finished solid is `recipes/product-shots.md`, only when
asked for a picture.

## Ground rules

- **Metres, y up.** The ground is y 0, x runs right, z toward the front
  viewer. Convert every size first (90 mm is 0.09). The person may read sizes
  in another unit (`run_command modeler_units` `unit` mm, cm, m, in or ftin);
  your calls stay in metres.
- **One object, one layer.** The first call (no `layer`) makes the layer; pass
  its `layer` id on every call after, with `document`. Two `model_solid` layers
  are two separate pictures that never line up in depth, so build every part
  of one object in the same layer. `name`, `color`, `material` and `frame` (its
  box on the canvas) go on the first call. A solid's colour is `color` or
  `material` here (`set_layer` `fill` does not paint it), and where it sits on
  the canvas is only framing: leave it unless they asked for a picture.
- **Separate things are parts.** Loose geometry joins (a wall drawn on a
  floor becomes one solid with it). Give each thing that stays apart (floor,
  each wall, roof, a door) its own `part` name on the same `layer`: its steps
  work on its own body alone, and a new name starts a new part (draw it on
  the ground, `move` it `whole` into place). `group` files a new part under
  a group, made when missing. The answer lists `parts`; `body` is the
  part's alone.
- **Arrange parts by name with `arrange`** (after any steps, or alone):
  `{"do": "move", "part": "Upper Floor", "by": [0,0.1,0]}` carries a part or
  group whole; `rotate` (center, angle), `scale` (factor); `copy` with
  `copies: n` leaves n copies a `by` apart. Say `component` on the first of
  repeated things (windows), then `copy` it: steps on any copy change all;
  `unique` frees one. Also `hide`, `show`, `solo`, `showAll`, `lock`,
  `group` (`part` a list, `name`), `ungroup`, `rename`, `regroup` (`part`,
  `into` a group, left out for the top).
- **Steps run in order as one undo, or none**: a refused step names itself
  and changes nothing. `"last"` is the face the step before made or moved.
- **Ids change.** Face, point and cage face numbers come from the LAST
  answer: read it before naming a face.
- **Find a face by its fields**, never a guessed id: `name` (Top, Front,
  Left 2; none on a slanted or round face), `center`, `facing`, `size`
  [across, up], `area`, `holes`.

## Machines

A part per piece, grouped as built. Panels (doors, hatches) are cut from one
smooth body with `cutPanel`, 3 to 5 mm gaps, each kept `only` in its own part
(`recipes/modeling-surfaces.md`), never drawn apart and butted up. Lamps and
vents are pushed in, not laid on.

## Animating parts on a video

`key_part` (`layer`, `part` by name; a group carries its parts): `property`
`move` (`value` [x, y, z] metres from where it was built), `turn` (degrees
about its pivot), `size` or `opacity` (percents); `keys` with `seconds`,
`value`, `curve` (`Auto Bezier` on every key glides through; an ease stops
at each). A hinged piece: `hinge` `from` and `to`, two points on that edge,
once (kept); a positive turn is anticlockwise seen from the `to` end.
`pivot` [x, y, z] turns and grows about a point instead; with neither, the
middle of its bounds. The answer gives the `pivot` and `keyedParts`; check
with `video_frame` at the keys. Open as built: `modeler_set_hinge` (`part`,
`from`, `to`, `swing`). `property` `color` (`value` #RRGGBB) crossfades;
`material` (`value` a material's name) dissolves the old (keyed where the
change starts) into the new; `finish` tunes its own (`tint`, `brightness`,
`beam`).

A model builds itself with `key_shape`: `property` `pushPull` keys how far a
flat `face` (its id in model_solid's answer; with `part`, that part's answer)
stands out from the face behind it, in metres, so a wall rises out of its
footprint (`value` 0) to its height. The answer's `built` is the distance it
was made at, where it rests with no keys. It never passes its own base.

## What every answer hands back

`body.bounds` (`min`, `max`, metres), `body.volume` (0 for open faces),
`faces`; when present `sweeps` (`length`, `volume`, `blendsInto`,
`flatFaces`, `trimmedAt`), `paths` (waiting to be followed), `cages`
(points, faces, `closed`, `bounds`), `surfaces`, `seams` (how neighbours
meet), `joins`, and for cut or thickened work `panels`, `gaps`, `softSeams`
and `problems` (a cut that no longer lands). Check sizes by these.

## Do, measure, look, fix

1. **Plan**: each part's size and place, in metres.
2. **Build** the main mass in one call, then a call per feature.
3. **Measure** each answer: `bounds` per axis against the brief (within 1
   percent); `holes` and new faces for openings; `volume` above 0 if closed.
4. **Look** from three-quarters after the main mass and at the end:
   `set_layer` `tip` -30, `swing` -40, `render_picture` its `layer` (on a
   set, `fly_camera` moves the camera). To match an outline add straight
   views (front 0 and 0, top `tip` -90, right `swing` -90); set both back to
   0. After a turn `run_command` `frame_to_fit` keeps it on the canvas;
   `sit_on_floor` stands it on a lit floor or the picture's bottom edge.
5. **Fix** with another step, or `undo` the call and send it changed.

## What a wrong build looks like

- Off by a wall's or profile's width: an offset or profile went inside, not
  outside.
- No `holes` and no new far-side faces: pushed in less than the thickness, a
  pocket.
- `bounds` far too big or a piece missing: it went the other way along its
  facing (pull it the negative distance).

## When a step is refused

It names the step and the limit. "Runs into other geometry after d" and
"would cut across a line beside it" mean the face met something: pull no
further, start 1 mm clear, or cut from the face it reaches
(`recipes/modeling-hard-surface.md`, Openings).

## The modelling view a person sees

While it is open: `run_command` `modeler_view` `view` iso, top, front, right,
back, left, bottom, picture (its own camera, under a sky) or a saved one; `modeler_projection` `projection`
perspective or parallel, `fieldOfView`; `modeler_frame_all`,
`modeler_frame_selection`, `modeler_save_view` `name`; `modeler_layout`
`layout` four or one, `viewport` 1 to 4; `modeler_display` `mode` wireframe,
shaded, textured, xray or rendered; `modeler_clay` `clay` sculpts
wear while Shaded; `modeler_use_view` pictures it from
here; `modeler_add_lamp` `kind`; `modeler_add_shape` `kind`;
`hold_exposure`; `modeler_show_grid`, `_axes`, `_edges`,
`_ground_shadow`, `_guides`; `modeler_delete_guides`; `modeler_units` `unit`,
`precision`. On the pick:
`modeler_pick_mode` `mode` vertex, edge, face or any, and a box pick `fromX`,
`fromY`, `toX`, `toY` (from its top left; rightward takes what is
inside, leftward what it touches; `change` add, remove or toggle); `modeler_delete`;
`modeler_divide` `into`; `modeler_round_corners`;
`modeler_keep_level`; and on a smooth object `modeler_make_smooth`,
`modeler_extrude` `distance`, `modeler_inset` `distance`, `modeler_loop_cut`
`count`, `modeler_slide` `factor`, `modeler_crease` `weight` (always say the
number), `modeler_merge`, `modeler_dissolve`,
`modeler_bridge`, `modeler_smoothness` `view`, `render`; and on picked curves
and surfaces `modeler_surface`, `modeler_trim`, `modeler_join`,
`modeler_separate`, `modeler_meet` `how` touching, tangent or curvature,
`modeler_cut_panel` `gap`, `modeler_soften_edge` `radius`, `modeler_thicken`
`thickness` (unsaid, they wait for a Return), `modeler_put_panels_back`,
`modeler_keep_only_panel`, `modeler_remove_cut`, `_remove_trim`,
`_solid_from_sections`, `_keep_section_height`; on picked faces
`modeler_shell` `thickness`, `_reverse_faces`; `_pick_whole_solid`,
`_leave_copy`, `_leave_outline`, `modeler_blend` `ease`, `turn`. A person
has them all in the Model menu.
