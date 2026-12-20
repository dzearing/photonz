# Smooth panels from their curves

Draw an object's lines, then stretch surfaces through them; each stays tied
to its curves. Steps go in `model_solid` `steps`; read `recipes/modeling.md`
first.

## Curves first

`{"drawPath": [...], "as": "rim"}` draws a curve and names it; later steps
and later calls use the name. Give a curve as few points as hold its shape:

- `[[x,y,z], {"through": [[x,y,z], ...]}]`: one smooth curve through every
  point. With `"closed": true` it runs on smoothly past its start.
- `{"curve": [handle, handle, end]}` and `{"arc": [through, end]}` runs.

**Two surfaces share an edge only when both name the same curve.** Plan the
lines between panels first and name each once. Curves that close a loop must
end exactly where the next begins. Draw the curves and at least one surface in
the same call: curves alone have nothing to draw.

## The surface

`{"surface": kind, "curves": [...], "as": "side"}`. A curve in the list is a
name, an id, `{"surface": "side", "side": "left"}` (a surface's own edge), or a
path written in place (`{"path": [...], "closed": true}` when closed).

| Kind | Give it | For |
| --- | --- | --- |
| `fill` | `curves`: 2 to 24 that close a loop, or one closed curve | a panel inside its edges, a cap, a patch between neighbours |
| `loft` | `curves`: 2 or more sections in order, all open or all closed | a body or panel drawn as slices; `"ends": true` caps a closed one into a solid |
| `rails` | `rails`: two curves; `curves`: sections running from one to the other | one section carried along two edges; `"keepHeight": true` keeps its height where they part |
| `network` | `curves`: both crossing sets, any order | a panel that must pass through inside lines too; every curve one way touches every curve the other way |

Starts and directions of sections are matched by themselves; `"turn"` twists.

## How neighbours meet

`"meet"` on the surface made later: `touching` (a crease may show), `tangent`
(no crease) or `curvature` (a reflection runs across unbroken), for every edge it
shares, or per edge `[{"curve": "rim", "how": "curvature"}]`. The later one
bends to the earlier, so make the main panels first and the blends between
last. `{"surface": "side", "meet": "tangent"}` changes it afterwards. Where a
crease belongs (a shoulder, an opening's edge), leave it `touching`.

Start a new panel's side curves the way the neighbour's run in: at another
angle a `tangent` meeting bends back hard there.

## Change, cut, join

- `{"movePoint": "rim", "point": 2, "by": [0, 0.01, 0]}` (or `to`): curves
  that end there and every surface on them follow. No `point` moves the whole
  curve. `{"drawPath": [...], "reshape": "rim"}` redraws it.
- `{"trim": "side", "with": "opening", "keep": "outside"}`: cut by a curve,
  which is cast on square to its own plane, or `along` [x, y, z]. `keep` is
  `inside`, `outside` or a point on the part to keep. The cut is the side
  `trim 1`, which `fill` can close. `"with": "none"` takes cuts off.
- `{"join": ["side", "top", "base"]}` sews surfaces along shared edges; with
  none left open it is a solid. `{"unjoin": id}`, `{"eraseSurface": "top"}`.
- `trim` throws a side away; to keep both as panels, `cutPanel` (below).
- `{"smooth": ["side", "top"], "density": 8}` turns them into one smooth object
  to pull about by points (`recipes/modeling-smooth.md`); the curves let go.
- A finish on one surface: `set_model` `surface` `Surface<id>`.

## Doors, hatches and covers: panels with even gaps

Model the whole smooth body first, then cut it: the panels keep its exact
shape, so a reflection runs on from one to the next. These work on a surface,
a join, a smooth object and a sweep alike.

- `{"cutPanel": "side", "with": "door line", "gap": 0.004, "roll": 0.002,
  "as": "door"}`: `with` is a curve drawn flat in front of the body, standing
  clear of it, and cast straight on. Both edges roll in by `roll` and turn in
  `depth`. Close the curve, or run it right across; a straight line through
  both sides of a body takes `"through": true` and `along`. Round its corners,
  by more than the gap. Lines may cross or meet.
- `{"thicken": "side", "thickness": 0.01}` gives the sheet a wall, inward
  (below 0 outward): every panel becomes a solid with edges as deep as it.
- `{"panel": "door", "open": true}` takes a panel out and leaves the opening
  (glass or a wheel arch goes there as its own part); false puts it back.
- `{"panel": "door", "only": true}` keeps that piece alone, so a panel can be
  a part that lifts or hinges: `arrange` `copy` the whole smooth part, `rename`
  it, cut along its outline, keep `only` its panel, `thicken`; once per panel
  (glass and lamp covers too), then `hide` the whole. The first line must part
  the body by itself.
- `{"cutPanel": cut id, "gap": 0.006}` changes a cut (its id is in `gaps`),
  `"with": "none"` takes it off. The curve still moves, and the cut follows.
- A material per panel: `set_model` `surface` `Panel<id>`.
- Two surfaces meeting in a crease: `{"soften": {"curve": "edge"}, "size":
  0.03}` joins them with a round, or `"radii": [[0, 0.02], [0.5, 0.06], [1,
  0.02]]` for one that swells along it; `"meet": "curvature"` so no line shows
  in a reflection.

Check `gaps` (`narrowest` and `widest` as measured, against `asked`), `panels`
(one per piece; `volume` when it is closed), `softSeams` and `problems`.

## Check it

- `surfaces`: each one's `kind`, `area`, `bounds` and `sides` (`curve`, ends).
- `seams`: each shared edge's `angle` in degrees, `bend` (percent the two
  differ) and `meets`, as measured. `asked` shows only where it came out less
  than you asked: ease the curves at that corner. `corner` shows when a side
  curve leaves a smooth seam at that many degrees, which ripples the panel
  there: move the curve's next point onto the neighbour's slope.
- `joins`: `closed` true and a `volume`, or how many metres are `open` and the
  box they lie in (`openFrom`, `openTo`): an edge two surfaces do not share.
- `bounds`: a surface can bulge past its curves.
- Two views (`recipes/modeling.md`), in a glossy `material`: a highlight that
  wobbles means a curve has too many points or a kink.

A refusal names the curve and the gap ("ends 2 cm from curve 4"): move that end
onto its neighbour's.
