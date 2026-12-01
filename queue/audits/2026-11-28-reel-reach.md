# Reel features an agent can reach (2026-11-28, updated 2026-11-30)

Every video and look feature a person reaches at Next defaults, against what an
agent reaches through the Photonz tools, after commit `1897696c7`. Built from the
panel and right-click reach table in `Tests/PhotonzCoreTests/AgentReachTests.swift`
(its "not yet" list went from 215 to 203 controls today), the Clip, Sequence and
Layer menus in `AppCommands.swift`, and what reel lab batch 1 and today's proof reel hit.

**Reached** = a tool or `run_command` a fresh agent finds from the tool list or
`list_commands`, read back by `read_document`. **Workaround** = reachable, but only
another way round. **Not reachable** = no way in yet.

| Feature | How a person does it | Agent | Status |
| --- | --- | --- | --- |
| Words and shapes placed in time, on a track | Text and Shape tools at the playhead, drag the bar | `add_text` / `add_shape` `seconds`, `lengthSeconds`, `track`; cards in a row share one track | Reached (new) |
| Sound on the timeline | Add Media at Playhead, drop a file | `add_clip` with a sound file, first free sound track; `untilSeconds` lays a loop end to end | Reached (new) |
| Sound volume, gain, fades, fade curve | Sound panel: Volume, Gain, Fades; the level line | `set_sound` `volumeDB`, `gainDB`, `fadeInSeconds`, `fadeOutSeconds`, `fadeCurve`, `level`; read back as each clip's `sound` | Reached (new) |
| A level line segment's own curve | Sound panel: Segment | none | Not reachable |
| Ducking under speech | Clip > Duck Under Speech | `run_command duck_under_speech` (needs captions); or `set_sound` `level` | Reached |
| Mute a recording's own sound | Track mute, Sound panel Mute | `run_command mute_sound`, or `set_sound volumeDB -96` | Reached |
| EQ, compressor, noise strength | Sound effects panel | none (`clean_noise` and `normalize_*` are reached) | Not reachable |
| Spotlight and lenses | Lens tool, Lens panel | `add_lens` (`spotlight` with `dim`, `softness`, `feather`, `shape`; blur, pixelate, greyscale, brightness, colorGrade); `layer` changes one; read back as `lens` | Reached (new) |
| Colour grade track and its values | Sequence > Add Color Grade, Grade sliders | `run_command add_color_grade`, then `set_keys` gradeTemperature, gradeTint, gradeExposure, gradeContrast, gradeSaturation | Workaround: values only as keys, no units in the tool, the grade's current values are not read back |
| Grain, glow, motion blur, blur | Layer > Add Effect, the effect's row | `run_command add_effect`, then `set_effect` (`amount`, `shutter`, `size`, `radius`, `color`, `opacity`, `behind`, `zoom`, `on`); read back as `effectSettings` | Reached (new) |
| Turning a shadow, border or grade off and on | The effect row's switch | `set_effect on` refuses these three; `remove_effect` | Workaround |
| Keyframes and eases on any property | Animate, the key lanes, Easing | `set_keys` with `curve` (Ease out back, Ease out elastic, cubic-bezier), `change_keys`, `run_command set_easing` | Reached |
| A motion row's start, length, repeat | Motion list panel | none beyond `set_keys` | Not reachable |
| Speed and speed ramps | Clip > Speed, speed stops | `run_command set_speed`, `add_speed_stop`, `delete_speed_stop`, `reset_ramp` | Reached, but `read_document` does not say a clip's speed. Speeds are the menu's steps (25 to 3000 percent) for a person too, so reel lab 5's 108 percent is not a reach gap |
| How a ramp blends between stops | Speed panel: Between stops | none | Not reachable |
| Freeze frame | Clip > Freeze Frame | `run_command freeze_frame` | Reached; read back only as pieces and cuts |
| Picture fades | Clip > Fade In / Out | `run_command set_fade`, `fade_in_and_out`; read back as each clip's `fade` (new) | Reached; the fade's curve is not reachable |
| Transitions | Transition picker | `set_transition`, `run_command set_transition_curve` | Reached |
| Zooms from clicks, follow cursor | Clip > Add Zooms from Clicks, Follow Cursor, Zoom | `apply_zooms`, `run_command add_zoom`, `follow_cursor`, `set_zoom_amount`; `read_document` says only how many zooms | Reached |
| Click effects | Clip > Show Click Effects; Click Style, Size, Color | `run_command show_click_effects`, `add_click`, `hide_click_at_playhead`; style, size and colour not reachable | Partly reachable |
| Title pages and name cards | Sequence > Insert Title Page | `add_title` with a style from `list_titles` | Reached |
| Live title backgrounds, theme, font pair, energy, intensity | Title restyle panel, background picker | none; set_layer on a title page's parts answers done and changes nothing (`recolouring-a-part-of-a-title-page-changes-it-in`) | Not reachable |
| Library backgrounds on the timeline | Library tile > Insert at Playhead, drag to the timeline | `add_clip` `background` (any of the nine looks by name), `seconds`, `lengthSeconds`, `track`; read back as a layer of that name | Reached (2026-11-30) |
| A still picture on a video (art card, logo, dialog, lockup) | Drop a PNG or SVG on the timeline | `add_clip` with a picture `path` or a screenshot's `historyIndex`, `seconds`, `lengthSeconds`, `track`; over the footage on a shared Gfx row, or into the cut on a named track | Reached (2026-11-30) |
| A recording for a length | Drop it, drag its end | `add_clip` `lengthSeconds` keeps that much of its start, so it covers nothing after | Reached (2026-11-30) |
| Saving the edit as a project | File > Save As | `run_command save_as` `path`; answers `savedTo` | Reached (2026-11-30) |
| A new track's id | Sequence > Track > Add Track Above / Below | `run_command add_track_above` / `add_track_below` answer `addedTracks` with the id | Reached (2026-11-30) |
| Caption look (font, size, colours, word highlight, animation) | Captions panel | `run_command add_captions` makes them; the look is not reachable | Not reachable |
| The 3D camera | Space 3D panel | `set_keys` lists cameraX, cameraY, cameraDepth, cameraPerspective but the panel's values have no way in | Not reachable |
| Crop | Crop keys | `set_keys` cropLeft, cropTop, cropRight, cropBottom (percent of the picture) | Reached |
| A gradient fill | Fill picker | `add_shape` and `set_layer` take one flat colour; `gradientShift` keys a gradient that is already there | Not reachable |
| Masks and chroma keys | Compositing panel | none | Not reachable |

## Proof

A fresh agent given only the skill (`plugin/skills/photonz/SKILL.md`) made a 20 s
1080p reel (`queue/reels/2026-11-29-after-a-20-s-reel-a-fresh-agent-made-from-the-skill-alone-13.mp4`)
with 13 of these features, each confirmed in `read_document` and in frames: a designed
backdrop, floating recordings with corners and shadow, trims, a spotlight lens, keyed
moves on settling curves, five timed word cards, a speed change, a freeze, blur-through
transitions, a colour grade, grain, glow and motion blur through `set_effect`, a looped
music bed with fades and a 12 dB dip under the end card, and a title end card. About
115 calls. Judged against Screen Studio 4.0 (board: designed backdrop, app floating,
push-ins, short words, end card): it has every element that film is built of, with a
one-loop sound bed, a first frame of bare backdrop and an end card that cannot take the
backdrop's colour as the gaps. Before: reel lab 1.5 (`queue/reels/2026-11-29-before-reel-lab-1-5-...`),
judged 4 of 10 against the same film.
