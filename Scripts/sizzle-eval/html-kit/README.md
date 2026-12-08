# The 3D web page kit: a fallback

**Retired from the Photonz skill on 2026-12-08.** Fresh agents' native reels
(`make_reel`) beat this kit on every brief of the reel-cost eval at about a
fifth of its tokens and a third of its calls
(`queue/audits/2026-12-07-sizzle-native/README.md`). It stays here only so
`Scripts/sizzle-cost-eval.sh html` can measure against it.

Build a reel in Photonz itself (`make_reel`, `recipes/reel-from-screenshots.md`). This kit is for one case only: a motion none of
Photonz's tools can make. Before you use it, say which
motion that is, and build everything else in Photonz. It costs far more calls
and tokens than the native path and its result is harder to change.

- `render.mjs` renders the page frame by frame.
- `reel-example.html` is a whole nine-feature reel: copy its engine and scene shapes.
- `prep-example.py` shows how its pieces were cut.

The rules in "A demo reel" in `recipes/reels.md` hold here too. What follows
is only about the page.

## Cutting the pieces

For every piece that moves, keep a plate:
the screenshot with that piece painted out in the colour of what is under it
(sample it). The piece is a crop of the original laid exactly over its hole.
**A lifted piece never leaves a copy of itself behind**: the spot it leaves is
empty until it comes back. A piece cut from a screenshot also takes the real
control's corner radius (measure it), or its square crop shows when it lifts.
Crop pieces exactly at their edges: a menu cut wide carries a sliver of the
submenu that overlaps it.

## What flattens or leaks on the 3D page

`overflow: hidden` or an opacity
under 1 on a parent flattens its children's depth: clip with `clip-path`
instead, and fade the pieces, not their parent. A chip set inline with
`overflow: hidden` loses its text baseline, so its words sit off the line; clip
it with `clip-path` as well. Never set `visibility: visible` on a piece: it shows
through a hidden scene (set `''`). A shadow is a blurred dark shape just behind
its piece, never in front of it, or it greys the card. The line between steps
in a stepper runs in the gaps between the icons, never over them, and a spinner
turns in a fixed square box about its own centre, or it wobbles.

## Rendering

`node render.mjs` with a list of
frame numbers renders just those moments: render each scene's key beats, tile
them and look before the full render (about 4 minutes for 90 s). Then put the
frames and the take together into an mp4 (`ffmpeg -framerate 30 -i f%05d.png -i
take.wav -shortest`), `open_document` it and run `watch_video` over the whole
reel: fix every problem it names, then look again where the person says it
looks wrong. Only the beats you highlight move: of a dozen shortcuts, play
three.
