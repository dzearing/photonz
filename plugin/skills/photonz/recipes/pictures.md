# Pictures: a photo, a painting, an icon, an animated SVG

## A photo

"A photo of a dog on a beach", "a photorealistic kitten in the snow": `add_photo` with
`subject` in the person's words (what it shows, what it is doing, where, the light). It is
painted by Photonz's picture model on this Mac at the canvas's shape, about a minute, and
lands as one ordinary picture layer: effects, crop and masks work on it. It is not traced,
so it is pixels, not paths: when the person wants editable shapes, an icon or vector art,
use `add_drawing` instead. With no picture model set up it answers that it cannot, and
Settings, Ask is where it is set up.

## A painting

"Paint a landscape in oil", "a watercolour of a harbour": paint it with the Brush, one
`paint_stroke` a stroke, never `add_drawing`. Give each stroke its `medium`, `color` and
`settings.size`; the first makes a Paint layer and the rest land on it. Work as a painter
does: block in the big areas edge to edge with a wide brush (strokes close enough that no
canvas shows, running the way each surface runs, starting and ending past the edges), then
the middle shapes with a brush half that size, then a few small strokes of detail and
light. Each area in three or four close shades. `path: "40,60 300,52 620,66"` is the
short way to write a stroke's points. `render_picture` after the block-in and at the end.

## An icon or a drawing as SVG

0. Try `add_drawing` first, for anything: pass what to draw in the person's words as
   `subject` (what it is, what it is doing, where), the look they named as `style`, `scene:
   true` for a place with its own sky or ground. When Photonz's picture model is running
   it paints that and traces it into editable layers. When it answers that it cannot
   paint, call it again with `svg`, your own drawing as one whole SVG. Photonz has no
   stored drawings and no scenes of its own. Build it by hand, below, when you want your
   own drawing.

   **An icon is never painted.** Call `add_drawing` with `icon: true` and `svg`: a 24 x 24
   viewBox, one subject in 2 to 8 clean shapes, one line weight (2) or solid fills, no
   person, scene or words, an `id` naming each part. `side: 1024` for an app icon. On a
   blank picture the picture becomes the icon; with `frame` it goes in that box; otherwise
   it opens in a new picture, and the answer's `document` is the one to carry on in. It
   never grows the document.
1. `new_picture` square (1024 x 1024); keep a margin of about a tenth on every side.
2. Build from real shapes and paths: `add_shape` for geometric parts, `add_path` with
   smooth points for curves (a cloud is a closed path of smooth bumps, or ellipses
   joined with `combine_shapes`). One stroke width throughout; fills from a small
   palette.
3. `render_picture` after each part; check balance and that it reads at 32 px too
   (`maxSize: 64`).
4. `export` `format: svg` (and a PNG if asked). Report what the SVG holds.

## Something that moves: an animated SVG

Any layer of a picture or a video can be keyed. A picture stays a picture: its first key
gives it a lap, and the lap is what an animated SVG plays.

1. `read_document` for the layer ids, then `set_timing` with `seconds` and `loop`. Left
   out, the lap is 2 seconds and loops, and a key past its end grows it.
   To key the parts of an icon you draw, give `add_drawing` `forMotion: true`: each
   `<g id>` stays a group, and the viewBox fills the frame instead of the drawing being
   fitted, so parts have room to travel.
2. `set_keys` once per value that moves. Values are what the panel shows: `position` is
   the top left of the box, `scale` and `opacity` are percents (opacity 0 to 100),
   `rotation` is degrees clockwise, `color` is `#RRGGBB`. Inside a group, a layer's place
   is measured from the group.
3. For a loop that does not jump, make the last key match the first, or end a turn on a
   whole 360. A key can sit exactly on the end of the lap.
4. `curve` shapes the run LEAVING its key: `Linear` for a steady spin, `Ease out back`
   for an overshoot, `Hold` to stay put and then jump. `pivot` sets what a rotation turns
   about: `{"x": 0.5, "y": 0}` is the middle of the layer's top edge, `artboard` the
   middle of the icon.
5. Look at it: `contact_sheet` shows frames across the lap, `video_frame` one moment,
   and `render_picture` draws the playhead (`set_playhead`). `read_document` lists every
   key under the layer's `keyed`, in the words `set_keys` takes.
6. To change it, call `set_keys` again: a key at the same moment is rewritten, the rest
   stay, and `replace: true` starts that value over. `remove_keys` takes one key, one
   value's keys or all of a layer's. Faster, slower, further or the other way is one
   `change_keys`: `speed: 2` is twice as fast, `amount: 1.5` half as far again from where
   each value starts, `amount: -1` the other way, and `layers` keeps it to some of them.
   A pause when it loops is `set_timing` with more `seconds` than the lap.
7. `export` `format: svg` writes the motion: its answer gives `lapSeconds`, and
   `notMoving` names anything the file could not carry. `run_command copy_svg` copies
   the same thing. `plays: on_hover` (or `once`) and `colour: follow_page` (the ink
   takes the page's text colour, so it shows on dark) when the person says how it is used.
8. `preview_web_page` opens it in the browser in a hover button, at 16 to 96 px on
   light and dark, so you can say "here it is in a page" and give its `path`.
