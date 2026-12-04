# Shot compositions: re-mocking a rebuilt screen for each shot

Task: `re-mocking-the-app-for-an-ad-hero-compositions-t`. Code:
`Sources/PhotonzCore/ShotComposition.swift` (tests:
`Tests/PhotonzCoreTests/ShotCompositionTests.swift`), command `compose_shot`
(Layer > Compose Shot, and the right-click menu of any piece of a rebuilt set).

## Why

The Photonz reel take 1 held one three-quarter tilted whole window for every
shot. Launch films never do that: each shot re-composes the screen for the one
thing it is about. Pull Apart (every piece one step forward, one turn) is one of
those looks; Compose Shot adds the rest.

## The study: how launch films re-present a UI

Read from the twenty cached reference films and their contact sheets
(`~/Library/Caches/photonz-sizzle-refs`, private: the frames stay on this Mac).
Each line: the look, what makes it read, where it shows, and what Photonz needs.

| # | Look | What makes it read | Seen in | Photonz |
|---|------|--------------------|---------|---------|
| 1 | Hero control | one control alone, huge, centred, nothing else | Framer 3.0 (Publish button), Raycast 2026 (search field) | built: `hero` |
| 2 | Isolated card, ghosted context | the card sharp and forward, neighbours as faint shapes | Linear Agent (prompt field over a dim UI) | built: `spotlight` |
| 3 | Macro with soft focus | type larger than the frame, everything else out of focus | Raycast 2026, Apple Liquid Glass, Vercel Ship | built: `macro` |
| 4 | Stack in depth | panels as a cascade going back, one in front | Linear Releases (boards in depth) | built: `stack` |
| 5 | Fan | cards spread like a hand, each turned | Framer 3.0 (image wheel) | built: `fan` |
| 6 | Line up with a tracking camera | cards in one row, the camera travelling along | Framer 3.0 (pages tiled), Cursor 2.0 | built: `line_up` |
| 7 | Flat lay, camera skimming | the screen on its back, the camera gliding low over it | Linear Agent (UI never flat), Vercel Ship | built: `flat_lay` |
| 8 | Type-led, UI beside the words | the piece pushed to one side, turned toward the title | Raycast 2026 title cards, Cursor 2.0 | built: `title_room` |
| 9 | Object on a turntable | one element as a physical thing, orbiting | Apple Liquid Glass, iOS 26 | built: `turntable` |
| 10 | Exploded view | every level a step forward | (today's Pull Apart; take 1) | the before |
| 11 | Wall of states, pull back | one screen becomes a grid of dozens | Framer 3.0, Notion 3.0, Vercel v0 | not built: needs many screens in one set |
| 12 | Split screen / picture in picture | the app beside a person or a second view | Superhuman, Warp 2.0 | not built (two clips can do it by hand) |
| 13 | Before and after wipe | one edge sweeping across two states | product films generally | not built: a wipe transition exists, no composition pairs states |
| 14 | Cursor-led journey | a big pointer leads, snap zooms to it | Figma Config 2024 and 2025 | partly: the pointer exists, no composition follows it |
| 15 | Assemble in place / drawn on | the UI builds itself where it stands, an edge light drawing it | Vercel v0, Framer 3.0 | partly: Pull Apart and Put Back Together |
| 16 | Reveal from fog or dark | the app resolves out of nothing | Raycast for Windows | not built |
| 17 | Device frame | the screen on a laptop in a real place | Apple MacBook, Screen Studio 4.0 | its own task (device frames) |

## How a composition works

Every composition is a general technique over whatever pieces a rebuilt screen
has, never a layout stored for one app:

- **Cards** are the boxes lying on nothing but the capture; every other piece
  rides the smallest card holding it. A card moves with its riders as one rigid
  thing (scaled and turned about the card's middle).
- **The subject** is the piece picked (words stand for the box they lie on).
  With the set picked, it is the card with the most words and controls on it,
  a card covering more than three tenths of the screen counted down hard: the
  biggest card is usually an empty panel (found on the first reel, where Hero,
  Stack and Spotlight all framed an empty inspector column).
- **What the shot does not need** goes: hidden (Hero, Stack, Fan, Line Up,
  Turntable, Room for a Title), soft (Spotlight: words and pictures gone, boxes
  at 35 per cent with a 6 point blur) or out of focus (Macro: a 14 point blur).
- **Sharp:** a kept piece is never enlarged past the pixels of the pictures in
  it, counting the camera move on top (`sharpScale`). Words and shapes redraw at
  any size, so they never limit it.
- **Grid:** kept pieces land with their top left corner on the 8 point grid.
- **Camera:** in a video the set itself moves after the pieces settle, a move
  of its own per composition: Hero pushes in, Spotlight tilts down, Macro slides
  along, Stack orbits, Fan pushes in, Line Up tracks the row, Flat Lay skims,
  Room for a Title drifts toward the title, Turntable turns half way round. It
  is keyed on the set, not the document camera, so one shot's camera never
  carries into the next clip.
- **Timing:** the restage takes 0.9 s from the playhead, cards staggered by
  90 ms, then the camera moves for 3 s: about 4.4 s a shot. A second Compose
  Shot later on the same set goes on from wherever the first left it.

## Choosing the subject

When nobody names the piece, a shot takes the card a designer would: the one
with words and controls on it, filled with them, in the middle of the screen.
Words and controls count with diminishing returns (log2), and a card is counted
down when it covers most of the screen, runs along the screen's edge (a
sidebar, an inspector), sits far from the middle, or is mostly empty. Chips
(under 1.5 per cent of the screen) and strips (longer than 6 times their width)
are left out of the automatic choice and of Stack, Fan and Line Up while real
cards remain. A panel whose contents fill under 40 per cent of the frame at its
fitted size is framed on its contents instead, its empty rest running off the
frame. Picking words inside a card makes Macro frame those words. Macro comes no
closer than four times.

## Cutting on motion

Given the shot's length (`lasting` for an agent), the set moves straight from
the restage into the camera move and is still moving at the cut, as films cut
on motion; without it, the shot settles and the camera eases in and out over
3 s.

## Variety

Unit tested: no two compositions share an angle (within 10 degrees) and a
framing (within 20 per cent). Measured on film with
`Scripts/pieces/variety.mjs`: the mean grey-level step between frames half a
second apart, at 64 by 36, and the longest run of steps under 2 (a look-alike
run). The bar is a run under 4 frames.

- The Photonz reel take 1: a run of 17 (the held end card), 6 in its feature
  shots alone (18.5 to 30.5 s), median step 0.99. Fails.
- The Compose Shot recut (2026-12-04, 40 s, nine shots from the same three
  captures, on a still backdrop so the backdrop adds nothing): longest run 2,
  median step 5.95. Passes.
