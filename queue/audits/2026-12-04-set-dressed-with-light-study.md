# What fills the space round the product, instead of props

Task `the-set-is-dressed-with-light-not-clip-art-shape`, 2026-12-04.

The user, the same day: "these weird clip art 3D shapes, the sphere and the weird
ring in the corner, and the pills. There's nothing in the professional ads [like
that]. You can add aesthetics. You can create light effects that shimmer, maybe
like a subtle sun shining through a window, kind of light bouncing around,
ambient effects."

## What I looked at

The cached reference films (private, never copied into git; contact sheets sit
beside them under `~/Movies/Photonz Sizzle Masters/`):

- `brand-refs/copilot/B4mJO6F5kok_sheet1.png`, the Copilot ad: warm sunlit
  interiors, the light of a slatted window lying across the wall and table.
- `brand-refs/windows/wbpfbL3_C3g_sheet1.png`, the Windows ad: a laptop on a
  desk in late sun, an office behind it melted to bokeh, a chip glowing and
  throwing its colour on what is near.
- `brand-refs/designer/HMYVPfoOfCY_sheet24.png`, Designer's how-to: a lavender
  colour field and nothing else.
- `product-shots/ref/beat_sheet.png`, the Designer Image Creator beat our
  product shots were held against. It DOES float glass tubes, blocks and
  spheres round the window, which is where our props came from; the user has
  now ruled that ingredient out.

## Ranked: what fills the space, how strong, how slow

| Rank | What | Seen in | How strong | How it moves |
| --- | --- | --- | --- | --- |
| 1 | A soft colour field or sweep: one or two hues, lit from one side, with a gentle falloff | every one of them | carries the frame; the product sits on it | barely: a slow push or a light that warms |
| 2 | Window light: the shape of a window or blind falling across the wall, desk and product, warm in the light, cooler in the room | Copilot (slats on the wall, the table), Windows (sun across the desk) | the strongest single accent; panes clearly brighter than the room, edges soft | the sun creeps; a second or two shows it, a frame never does |
| 3 | Depth: what is behind soft, haze and bokeh in the air | Windows (office bokeh), Copilot (soft distance) | low; it is atmosphere, never a subject | motes drift slowly or hold |
| 4 | Bounced colour: a lit or coloured thing tinting what is near it | Windows (the chip's glow), Copilot (warm wood onto white) | very low; a tint you feel more than see | moves only when its source does |
| 5 | Caustic shimmer: light off glass or water | Copilot (glassware highlights) | rare and small; a sparkle on one surface | slow, liquid, never strobing |

None of them puts a shape into the space for its own sake. Every object in a
frame is either the product, a piece of it, or a real thing that belongs on the
set (a mug, a lamp, a desk).

## How slow is slow

`node Scripts/ambient-light-bar.mjs <films> --held` measures the mean grey
difference between frames one second apart (320 x 180, 0 to 255 levels) over
every held second (a second with a cut in it is left out), and how much of
that a single frame carries.

| Film | 1 s apart, p10 | p25 | median | One frame carries |
| --- | --- | --- | --- | --- |
| Designer Y_Hm1_lxng4 | 4.34 | 9.0 | 18.3 | 7% of a second's change |
| Designer 5oD5wHvhBns | 1.98 | 8.06 | 13.31 | 7% |
| Windows QUuDKT8BJm8 | 0.24 | 2.0 | 9.12 | 3% |
| Windows u1irwZNKhH0 | 1.58 | 4.66 | 19.61 | 6% |
| Loop ti9auHPRiBg | 0.45 | 1.79 | 7.85 | 6% |
| Airbnb kLRAr2Ayz4M | 0.01 | 6.86 | 12.86 | 6% |

A held shot's quiet moments (p10 to p25) move 0.24 to 2 levels a second, and
that is camera, subject and light together. An ambient effect alone sits there
or below it: **between 0.25 and 2.0 levels a second**, and a frame carries
**no more than 12% of a second's change** (the films carry 3 to 7%; a flicker
carries close to 100%).

## What we built from it

The scene light, the one the shadows already come from, now dresses the set:
Window (rank 2), Haze with its motes (rank 3), Bounce (rank 4), Shimmer
(rank 5). Rank 1 was already ours (a set rectangle and blurred colour lights).
Each is a row of the Light section and a word of `set_light`, keyed like the
light's angle. Results against the bar are in the audit,
`queue/audits/2026-12-04-set-dressed-with-light.json`.
