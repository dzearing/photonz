# Treatments: reels that compete with commercial VFX

Task: `sizzle-reels-that-compete-with-commercial-vfx-or`. Written 2026-12-07,
before any of them is shot, because the task waits on real light
(`real-light-a-scene-rendered-by-modelled-light-wi`) before rendering a final
reel.

Each treatment is one idea, for one product, told with light. None of them
uses the moves earlier Photonz reels are built from: no screenshot panels
floating on a dark set, no app assembling itself from flying pieces, no dive
into a screen, no headline-left panel-right beats, no title card between
features. The reference films are for the judge only, never a template.

| Reel | Product | Idea in one line | Length |
| --- | --- | --- | --- |
| [Measured in light](photonz-measured-in-light.md) | Photonz | A single blade of light is the ruler: it sweeps a dark slab and every edge it touches is measured | 32 s |
| [The room follows the screen](photonz-the-room-follows-the-screen.md) | Photonz | A laptop running Photonz in a dark studio; the room's one light follows the light set on its screen (written 2026-12-09 after the judge asked to see the app) | 30 s |
| [Lamplighter](ghoztty-lamplighter.md) | Ghoztty | A lantern drifts through a foggy hall of glass panes and each one wakes as it passes | 30 s |
| [Shadow play](ztabby-shadow-play.md) | Ztabby | The window switcher told first only in shadows on a sunlit wall, then turned round to show the windows | 28 s |
| [Spoken into light](zecho-spoken-into-light.md) | Zecho | Speech is the dust in a beam; the beam narrows and the dust settles into one clean line of type | 30 s |

## The bars every reel is held to

* **Original**: `node Scripts/reel-likeness.mjs --new <name> <name>=<reel.mp4> <earlier>=<mp4> ...`
  at its default bar of 0.70 against every earlier Photonz reel and the
  reference films. Re-shoots of one storyboard read 0.87 to 0.93 and fail;
  unrelated films read 0.58 or less.
* **Craft**: `node Scripts/reel-craft.mjs <name>=<reel.mp4>`: no still hold over
  1.5 s except the end card, no rise in momentary loudness over 6 LU in 0.5 s.
* **Judged**: `Scripts/sizzle-judge.sh <out> <name>=<reel.mp4> <ref>=<film.mp4> <ref>=<film.mp4>`,
  blind, beside two commercial product films of its kind (kept private). It
  ships when it is within 1 point of the films on every axis.
* **Real VFX, measured on its frames**: a beam whose haze is at least 3 times
  its surroundings with a shadow gap behind a piece; a moving shadow; a gleam
  that travels along an edge; a reflection; a focus pull; motion blur on a fast
  move; a real 3D solid lit by the scene. Each treatment says which shot
  carries which.

The floor these have to clear (scores of the strongest reels to date) is in
`queue/audits/2026-12-07-sizzle-vfx-floor.json`.
