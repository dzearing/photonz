# How launch films join their shots, and how Photonz's transitions compare

Task `transitions-that-feel-expensive-a-modern-set-wit`, 2026-12-06.

**Where this comes from.** The board of 20 launch films and sizzle reels
(`queue/audits/2026-11-28-sizzle-board/`) and the research notes
(`queue/audits/2026-11-28-sizzle-research.md`) say which transition each film
uses. The frame-by-frame breakdowns below describe how each one is built in
an editor (Premiere, After Effects, Final Cut) at 30 frames a second. They were
written from those notes and from how editors make these moves. Nobody timed
the films themselves frame by frame for this study: no film was downloaded or
stepped through, so lengths are the usual ranges, not readings from one film.

## The films and what they do at a join

| Film (board #) | Transition at its joins | Length | Easing | Sound at the join |
| --- | --- | --- | --- | --- |
| Apple iPhone / Mac feature spots (5) | whip pans and hard cuts on the beat, 2 to 4 shots a second at the peak | whip 8 to 12 frames | slow out of rest, very fast middle, soft landing | whoosh into the whip, a percussion hit on the cut |
| Apple Vision Pro intro (1) | match cuts and slow push-ins; a near-silent beat before the hero | push-in 1 to 3 s | long ease in and out | ambient pad, silence before the hero |
| Apple Intelligence films (2) | morphs: the interface becomes the next shot; a glowing edge | 12 to 20 frames | spring, fast out, soft settle | a shimmer on the glow |
| WWDC keynote openers (3) | hard cut on a drum hit, then a title slam | 0 frames (a cut) | none | the hit is the transition |
| Liquid Glass intro (4) | a refraction or light sweep across the frame as the join | 12 to 18 frames | ease in and out | airy whoosh |
| Linear launch films (6) | masked wipes and blur dissolves | 10 to 15 frames | ease in and out | soft riser into the cut |
| Figma Config openers (9) | shape wipes: a shape sweeps across and reveals the next shot, cut hard to the beat | 6 to 10 frames | fast out, soft landing | hit on the beat |
| Vercel Ship openers (10) | glitch and scan transitions | 4 to 8 frames | stepped | digital tick or glitch hit |
| Stripe Sessions openers (11) | morphs between cards | 12 to 20 frames | spring | orchestral-electronic swell |
| Superhuman launches (15) | light-leak transitions into a cinematic hero | 15 to 20 frames | ease in and out | swell |
| Raycast and Framer launches (research) | whip pans or zoom-blur snaps with directional blur | 8 to 12 frames | in-out, fast middle | whoosh |
| Arc launches (7) | jump cuts, playful pops | 0 to 6 frames | overshoot | pop |

**What they share.** Joins are short (a quarter to six tenths of a second),
they move fast through the middle and land soft, anything that moves fast is
smeared by the shutter, and nearly every energetic join has a sound landing
with it. No film uses the same transition at every join.

## Each move, frame by frame at 30 a second

- **Whip pan** (10 to 11 frames). Frames 1 to 3: the shot starts to slide, a
  little blur. Frames 4 to 7: both shots tear across, most of the frame a
  horizontal streak. Frames 8 to 10: the new shot slows and sharpens into
  place. A whoosh peaks on the middle frame.
- **Zoom through** (12 to 14 frames). The outgoing shot grows toward the
  camera with a radial smear; across the middle third the incoming one,
  starting as close, takes over and settles back to its size. A whoosh or
  riser into the middle, a hit as it settles.
- **Spin** (12 to 14 frames). The outgoing shot turns away with a rotational
  smear, the incoming one turns in from the other side, crossing in the
  middle. Whoosh.
- **Flash** (8 to 10 frames). The picture brightens over the last 3 or 4
  frames before the cut to white, cuts under the white, and the light falls
  away over 4 or 5 frames. A hit on the white frame.
- **Light leak** (15 to 20 frames). Warm light blooms in from a side and
  drifts across, the shots cross underneath it at its brightest. A swell.
- **Light sweep** (12 to 15 frames). A bright band crosses the frame and the
  next shot is behind it. An airy whoosh.
- **Shape or circle reveal** (12 to 15 frames). The next shot opens out of a
  shape (a circle, a word) that grows past the frame, fast at first and soft
  at the end, the old shot nudged toward the camera behind it. A hit as it
  opens.
- **Slide with parallax** (12 to 15 frames). The next shot slides over, the
  old one drifts back a third as far and darkens, as one screen slides over
  another. A soft whoosh.

## Today's set against the films, kind by kind

Measured through the real renderer between two pictures at 30 frames a
second (`ModernTransitionRenderTests`, "The numbers, for the audit").
Energy is the mean change from frame to frame against a cross dissolve as
long; a hitch is a frame that jumps or stalls against the frames beside it.

| Kind | Length | Energy | Hitches | Honest verdict against the films |
| --- | --- | --- | --- | --- |
| Cross dissolve | 0.4 s | 1.00x | 0 | Used by Linear only with a blur; on its own reads as a slideshow. |
| Dip to black | 1.0 s | 8.6x | 0 | A chapter break, not a reel join; a whole frame of black. |
| Dip to white | 1.0 s | 3.2x | 1 | Twice as long as a flash and lays a white card over the picture rather than burning it out. |
| Push | 0.4 s | 6.0x | 1 | The right idea, but straight at constant speed, no smear: it strobes. |
| Wipe | 0.4 s | 1.01x | 1 | A hard line at constant speed; dated. |
| Blur through | 0.4 s | 1.5x | 1 | Closest to Linear's blur dissolve; the reel labs found its middle frames mushy (double exposure). |
| Flip, cube, swing, doorway, revolve, push in depth | 0.8 s | (3D, measured in `DepthTransitionEaseRenderTests`) | 0 | Keynote moves; no film on the board uses them for a launch reel. Slow at 0.8 s. |

None of today's kinds runs on a curve with energy by default (the flat ones run
straight) and none smears by default.

## The modern set, as built

| Kind | Length | Curve | Smear | Energy | Biggest step (of a hard cut) | Hitches | Black |
| --- | --- | --- | --- | --- | --- | --- | --- |
| Whip pan | 0.4 s | in-out (0.65, 0, 0.35, 1) | 360 degree shutter | 4.6x | 0.77 | 0 | 0 |
| Zoom through | 0.5 s | in-out | 360 | 5.3x | 0.71 | 0 | 0 |
| Spin | 0.5 s | in-out | 360 | 6.2x | 0.63 | 0 | 0 |
| Flash | 0.3 s | builds late, falls fast | none | 3.2x | 0.66 | 0 | 0 |
| Light leak | 0.6 s | ease in and out | none | 2.7x | 0.56 | 0 | 0 |
| Light sweep | 0.5 s | in-out | none | 2.3x | 0.30 | 0 | 0 |
| Circle reveal | 0.5 s | off its rest in a frame, long soft landing | none | 1.4x | 0.32 | 0 | 0 |
| Slide | 0.5 s | off its rest in a frame, long soft landing | 180 | 3.8x | 0.65 | 0 | 0 |

The bar each one is held to (the suite fails otherwise): energy at least 1.25x
a dissolve as long, no step over 0.8 of a hard cut's, no hitch, no frame more
than a quarter black, and still no hitch a tenth of a second shorter or longer
(inside the quarter to six tenths range).

Lengths are whole tenths because the panel says a length to one decimal: a
0.35 s whip read "0.3s" on the first build. The first zoom through was a
mirror (in, then out from the same depth) and its middle frame stalled at half
a second; the incoming half now starts closer than the outgoing half ends.
