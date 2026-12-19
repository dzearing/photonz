# One smooth rounded body

A smooth object is a cage of points, edges and faces drawn as the rounded
surface it describes; you shape the cage.
Steps go in `model_solid` `steps`; read `recipes/modeling.md` first.

## Start

1. A box of the body's full size: `{"draw": "rectangle", "on": "ground",
   "center": [0, 0, 0], "width": w, "height": d}`, `{"pushPull": "last",
   "distance": h}`, then `{"smooth": "last"}`, all in one call. The answer's
   `cages` gives the object's id, `points` by number, `faces` (each with
   `points`, `center` and `facing`) and `bounds`.
2. **The surface sits inside its cage.** A smoothed box comes out smaller
   than the box. Read the cage's `bounds`, then scale every point about the
   middle by want over got on each axis: `{"cage": id, "do": "scale",
   "points": [all of them], "center": [...], "factor": [fx, fy, fz]}`. Do it
   again as the last step, so the body ends at its size.

## Shape

`{"cage": id, "do": ...}` with:

- `loopCut` `edge` [a, b], `count` n: n rings of edges round the body across
  that edge. More rings hold the shape tighter there; add them before moving
  points, where the outline changes (the waist, a hump's top, near an end).
- `move` (`points`, `faces` or `edges`, `by` [x, y, z]), `rotate` (`center`,
  `angle`, `axis`), `scale` (`center`, `factor`): pull the outline into shape.
  Find points by place in the answer's `points`: y above the middle
  is the top.
- `extrude` `faces` a `distance` out along their facing (a bump, a limb); or
  open `edges` `by` [x, y, z]. `inset` `faces` a `distance` in from their
  sides (a panel to push in or out). `slide` `edges` of one loop `factor` -1
  to 1. `bridge` two `faces` with as many sides (a tube joins them), or the
  `edges` of two loops (rims of openings, sides of sheets). `merge`
  `points`; `dissolve` `edges` or `points` (their faces join); `delete` `faces`
  (an opening; with none, the whole object).
- `crease` `edges` or `points` `weight` 0 to 1: 1 keeps a crisp line (a flat
  base, a hard shoulder), 0.3 a soft one. A body that sits flat creases its
  bottom ring.
- `levels` `view` and `render` 0 to 4: how finely it is drawn in the view and
  in pictures.

A cover, a door or a seam in it: `cutPanel` with a curve in front of it (name the body as you make it,
`{"smooth": "last", "as": "body"}`), and
`thicken` for a moulded wall (`recipes/modeling-surfaces.md`, panels). Shape
the body first: cuts follow the cage, but are worked out again each time.

**Numbers change after every edit.** Read the answer's `cages` before naming
points or faces in the next call; steps in one call each see the cage as the
step before left it.

## Check it

- The cage's `closed` is true and `volume` above 0 (a body with open edges
  is a sheet).
- The cage's `bounds` against every size in the brief, height on y. Finish
  with the scale step above if any is off over 1 percent.
- Four views (`recipes/modeling.md`): top and side outlines read as the
  object, no pinches or folds, flat where it rests.
