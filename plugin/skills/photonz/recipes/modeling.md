# Modelling a solid to size

`model_solid` builds real geometry: faces, edges, true curves, closed solids.
Read this page first, then only the one deeper file the object needs.

| The object is mostly | Read |
| --- | --- |
| Flat faces and straight edges: boxes, walls, openings cut through, rows of copies, roofs, rounded or bevelled edges | `recipes/modeling-hard-surface.md` |
| One soft rounded body you shape by pulling points: a handheld device, a pebble, a bottle | `recipes/modeling-smooth.md` |
| Panels that follow lines you draw: a vehicle's body, a fairing, a moulded shell, a patch between curves | `recipes/modeling-surfaces.md` |
| A profile carried along a line: trims round an opening, rails, pipes, coils, a lathe-turned body, one shape turning into another | `recipes/modeling-sweeps.md` |
| A real object you have drawings or photos of | `recipes/modeling-reference.md` |
| Paint, glass, lamps; boards, tiles or grain in real sizes | `recipes/modeling-materials.md` |
| Wood: species, floors, beams, frames, stains | `recipes/modeling-wood.md` |
| Painted walls, stone, tile, brick, concrete, carpet, rails | `recipes/modeling-architecture.md` |
| Water in a pool, a pond or a glass | `recipes/modeling-nature.md` |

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
- **Separate things are parts.** Loose geometry joins: a wall drawn on a
  floor's top becomes one solid with it. Give each thing that should stay
  apart (floor, each wall, roof, a door) its own `part` name on the same
  `layer`: its steps then work on that part's own body, which never merges
  with the rest, and a new name starts a new part (draw it on the ground and
  `move` it `whole` into place). `group` files a new part under a group
  (Ground Floor, Roof), made when missing. The answer lists `parts` (name,
  group, hidden, component); its `body` is the part's alone.
- **Arrange parts by name with `arrange`** (after any steps, same call, no
  steps needed): `{"do": "move", "part": "Upper Floor", "by": [0,0.1,0]}`
  carries a part or a whole group without stretching what it touches;
  `rotate` (center, angle), `scale` (factor); `copy` with `copies: n` leaves
  n copies a `by` apart. For repeated things (windows) say `component` on
  the first, then `copy` it: the copies share one body, so steps on any one
  copy (`part: "Window 3"`) change them all, and `unique` lets one go its own
  way. Also `hide`, `show`, `solo`, `showAll`, `lock`, `group` (`part` a list,
  `name`), `ungroup`, `rename`, and `regroup` (`part`, `into` a group's name,
  left out for the top) to move parts into another group.
- **Steps run in order and land as one undo, or none.** A refused step names
  itself and changes nothing. Chain steps in one call when each acts on the one
  before: `"last"` is the face the step before made or moved.
- **Ids change.** Face ids, and a smooth object's point and face numbers, come
  from the LAST answer. After any edit, read the answer before naming a face.
- **Find a face by its fields, not by guessing its id**: `name` (Top, Front,
  Left 2; none on a slanted or round face), `center`, `facing` (which way it
  looks), `size` [across, up], `area`, `holes`.

## Machines

A part per piece, grouped as built. Skin panels (doors, hatches, covers) are cut
from one smooth body with `cutPanel`, 3 to 5 mm gaps and rolled edges, each
kept `only` in its own part so it can come off or open
(`recipes/modeling-surfaces.md`), never drawn apart and butted up. Lamps, vents
pushed in, not laid on.

## Animating parts on a video

A model on a video plays its parts on the timeline with `key_part` (`layer`,
`part` by name, a group carries every part in it): `property` `move` (`value`
[x, y, z] metres from where it was built), `turn` (degrees about its pivot),
`size` or `opacity` (percents); `keys` with `seconds`, `value` and `curve`
(`Auto Bezier` on every key glides through them; an ease stops at each). A hinged piece turns on its hinge: give
`hinge` `from` and `to`, two points on that edge, once; it is kept. A positive
turn is anticlockwise seen from the `to` end (hinge running up: +x swings
toward -z seen from above). `pivot` [x, y, z]
is a point to turn and grow about instead; with neither, the middle of its
bounds. The answer gives the `pivot` kept and `keyedParts`. Check with
`video_frame` at the keys: a hinge edge stays put.
Open as built: command `modeler_set_hinge` (`part`, `from`, `to`, `swing`).
`property` `color` (`value` #RRGGBB) crossfades a part's colour from key to
key; `material` (`value` a material's name, as `model_solid` takes) dissolves
one into the next: key the old where the change starts, the new where it
ends; `finish` tunes that part's own (`tint`, `brightness`, `beam`).

A model builds itself with `key_shape`: `property` `pushPull` keys how far a
flat `face` (its id in model_solid's answer; with `part`, that part's answer)
stands out from the face behind it, in metres, so a wall rises out of its
footprint (`value` 0) to its height. The answer's `built` is the distance it
was made at, where it rests with no keys. It never passes its own base.

## What every answer hands back

`body.bounds` (`min`, `max` corners, metres), `body.volume` (0 while it is only
open faces), `faces`, and when present `sweeps` (`length`, `volume`,
`blendsInto`, `flatFaces`, any `trimmedAt`), `paths` (drawn paths waiting to be followed)
and `cages` (smooth objects: points, faces, `closed`, their own `bounds`), and for surfaces made from
curves `surfaces`, `seams` (how neighbours really meet) and `joins`; for what is
cut or thickened `panels`, `gaps` (as measured), `softSeams` and `problems`
(a cut that no longer lands, drawn whole).
Check sizes by these.

## Do, measure, look, fix

1. **Plan on paper**: the overall size, each part's size and where it sits,
   in metres.
2. **Build** the main mass in one call; add each feature in one call after.
3. **Measure** from that answer: `bounds` max minus min on each axis against
   the brief (aim inside 1 percent); `holes` and new faces for openings;
   `volume` above 0 for a closed solid.
4. **Look** once from three-quarters after the main mass and once at the
   end: `set_layer` `tip` -30, `swing` -40, then `render_picture` its
   `layer`. On a set the camera moves
   instead (`fly_camera`). When an outline must match, add the straight views the same way
   (front `tip` 0 `swing` 0, top `tip` -90, right `swing` -90). Set both back
   to 0 when done.
   A deep body runs off the canvas seen from the top or side: after each turn
   `run_command` `frame_to_fit` centres it to fit. `sit_on_floor` stands
   it on a lit floor, else on the picture's bottom edge.
5. **Fix** with another step, or `undo` the call and send it again changed.

## What a wrong build looks like

- A size off by a wall or a profile's width: an offset or a profile went
  inside instead of outside.
- A cut that left no `holes` and no new faces on the far side: pushed in less
  than the thickness, it is a pocket.
- `bounds` far too big, or a piece missing from the render: a piece went the
  other way along its facing (pull it the negative distance).

## When a step is refused

It names the step and the limit. "Runs into other geometry
after d" and "would cut across a line beside it" mean the face met something.
Pull it no further than that, or start the piece 1 mm clear of what it touches, or cut the opening from the face it
reaches (`recipes/modeling-hard-surface.md`, Openings).

## The modelling view a person sees

While it is open: `run_command` `modeler_view` `view` iso, top, front, right,
back, left, bottom or a saved name; `modeler_projection` `projection`
perspective or parallel, `fieldOfView`; `modeler_frame_all`,
`modeler_frame_selection`, `modeler_save_view` `name`; `modeler_layout`
`layout` four or one, `viewport` 1 to 4; `modeler_display` `mode` wireframe,
shaded, textured or xray; `modeler_show_grid`, `_axes`, `_edges`,
`_ground_shadow`, `_guides`; `modeler_delete_guides`; `modeler_units` `unit`,
`precision`. On what is picked:
`modeler_pick_mode` `mode` vertex, edge, face or any, and a box pick `fromX`,
`fromY`, `toX`, `toY` (from the viewport's top left; rightward takes what is
wholly inside, leftward what it touches; `change` add, remove or toggle); `modeler_delete`;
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
