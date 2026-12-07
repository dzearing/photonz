# Screenshots: measurements and misalignments

## Measurements on a screenshot

"Annotate with measurements", "measure the major elements", "redline this":

1. `open_document` the picture (or use the one open). A Retina capture reads in
   points at 2x.
2. `find_measurements` reads the picture's layout in code and hands back the
   redline a designer would: one size of each kind of control (four matching
   switches are measured once, on the first), then the margin, a card's
   padding, the row height, the gap between sections, the gap between
   neighbouring buttons and a button's label inset. Each mark has an id.
3. `mark_measurements` with the ids that answer the request: all of them for a
   general request, only the matching ones when the person names particular
   things (just the buttons, only the spacing). Never place these yourself:
   every readout is laid clear of words, controls and the other readouts,
   which hand-placed measurements are not.
4. When it lists nothing, or nothing that matches what was named,
   `find_elements` then `add_measurement` (`kind: size` with `box`, `kind: gap`
   between two `boxes`).
5. `render_picture` and say how many you placed.

## Finding the misalignments on a screenshot

"Find the misalignments", "check the spacing", "what is inconsistent here":

1. `open_document` the screenshot (a Retina capture reads in points at 2x).
2. `find_misalignments` reads the picture in code and lists each finding with an
   id, what is off with both numbers ("Gap 2 pt wider: 18 vs 16") and its box.
   Never measure these yourself and never change its numbers: they come off the
   pixels.
3. `mark_misalignments` with the ids worth showing (normally all of them). Each
   becomes its own editable redline layer, all in one undo step.
4. When it finds nothing, say so in one short sentence and mark nothing.
