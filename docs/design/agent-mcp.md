# Agent MCP: an agent drives the Photonz you have open

An agent (Claude Code, or any MCP client) talks to the Photonz that is running
on this Mac, works in the document open in front of you, and can see what it
made. It never edits files behind the app's back: every step lands in the open
window, in the same undo history a click lands in, so you watch it happen and
one Command Z takes a step back.

This page is the design for the whole MCP ask
(`claude-can-make-and-edit-pictures-and-videos-in`) and the record of the first
slice (`an-agent-can-reach-the-running-app-read-the-open`).

## Install

**From the app (anyone).** Settings > Agents has a row for Claude Code and one
for GitHub Copilot (VS Code and the Copilot CLI). Each says whether that tool
is on this Mac and has one button: Install, Uninstall, or Update when Photonz
was set up from another copy or an older version. Right-click a row for Copy
Setup Command, for a person who would rather run it themselves. Nothing is
built: every build of the app carries the bridge (`Contents/Helpers/photonz-mcp`,
signed with the app) and the skill (`Contents/Resources/AgentSkill/photonz`),
put there by `Scripts/build-app.sh`.

| Tool | Server | Skill |
| --- | --- | --- |
| Claude Code | `claude mcp add-json --scope user <name>` (its own command: `~/.claude.json` is Claude Code's and its running sessions rewrite it constantly) | copied to `~/.claude/skills/photonz` |
| Copilot CLI | `~/.copilot/mcp-config.json`, `mcpServers`, type `local` (always written: it costs one file and the CLI finds Photonz the day it is installed) | copied to `~/.copilot/skills/photonz` |
| VS Code (Copilot built in) | `~/Library/Application Support/Code/User/mcp.json`, `servers`, type `stdio` (and Code - Insiders) | VS Code's Copilot reads `~/.copilot/skills` too |

`<name>` is one per build, `photonz`, `photonz-dev` or `photonz-probe`, so the
shipping app and a Dev build install side by side. The rules
(`AgentSetup`, PhotonzCore, tested on sample config files; the file and process
work is `AgentInstaller` in the app):

* **Install adds its own entry and Uninstall takes out only that.** A server
  of the same name whose command is not a Photonz bridge, or a `photonz` skill
  folder Photonz did not make, is left alone and the row says so. A config
  with comments (VS Code's mcp.json may have them) is refused rather than
  rewritten without them. Every file is checked before any is written.
* **The skill is a copy, marked** with `.installed-by-photonz`, so it works
  after the app moves and Uninstall knows it is Photonz's. The repo's link
  (below) counts as Photonz's too. Uninstall keeps the skill while another
  build's Photonz server is still set up in that tool, since it reads it too.
* **The skill keeps itself current** (`AgentSkillRefresh`, PhotonzCore, run
  by `AgentSkillKeeper` on every launch, off the main thread, no window). A
  copy only goes stale when the app is updated, and until 2026-12-07 nothing
  replaced it unless the person pressed Install again: the copy on the user's
  Mac was six weeks old and an agent given it planned a flat slideshow. Now a
  launch swaps its own skill in, whole and in one move (a session starting at
  that moment reads the old copy or the new one, never half), when all of these
  hold: the folder is Photonz's marked copy and not the repo's link; this
  build's own server is the one the tool runs, so the skill always describes
  the tools the agent will be talking to (the loop's probe or a second copy
  never touches the person's skill); and the copy there is not newer. Newer is
  the stamp `Scripts/build-app.sh` writes into the bundled skill
  (`.photonz-skill-stamp`: the time of the last commit to the skill, or the
  build's own time when the skill has uncommitted changes); a copy from before
  stamps is older than any. The next agent session reads the new one.
  `queue/bin/skill-refresh-drill.sh` drills it with the real probe on homes made
  for it (`--agent-skill-diag <home>`).
* **The bundled bridge reaches the app it ships in**, and launches it with
  `open -g -a <that bundle>` when it is closed, unless `PHOTONZ_APP` names
  another; a go loop session still gets the probe.
* An app opened from the Finder has no shell PATH, so `claude` and `copilot`
  are looked for where their installers put them (`~/.local/bin`,
  `/opt/homebrew/bin`, `/usr/local/bin`, nvm's node folders and a few more).

**From the repo (developers).** One command:

```
Scripts/install-mcp.sh            # registers "photonz" with Claude Code for this user
Scripts/install-mcp.sh --probe    # registers "photonz-probe", which drives the loop's probe app
```

It runs `claude mcp add --scope user photonz -- <repo>/Scripts/photonz-mcp.sh`.
`Scripts/photonz-mcp.sh` builds the same bridge program (`photonz-mcp`, in its
own build folder `.build-mcp` so it never waits on the app's build) the first
time and whenever its source changed, then runs it. Remove with
`Scripts/install-mcp.sh --remove`. Settings reads a repo install as Photonz's
own and offers Update, which swaps it for the bundled copy.

## How it reaches the app

```
Claude Code ──stdio (MCP JSON-RPC)──> photonz-mcp ──Unix socket──> Photonz.app
```

**The channel lives in the app.** Every build of Photonz (release, Dev and
Probe) listens on a Unix domain socket of its own:

```
~/Library/Application Support/Photonz/Agent/<name>.sock
```

so `release.sock`, `dev.sock` and `probe.sock` sit side by side and the three
apps never answer for each other (`AgentChannelAddress`, PhotonzAgentLink; a
short name because a socket's whole path must fit in 103 bytes, and any other
bundle id is used whole). The socket is
created `0600`, inside the user's own Library: only programs running as you can
connect, which is the same trust a script driving the app through the menu bar
already has. The app speaks MCP itself, one JSON-RPC message per line, so the
tool list, the argument checks and the answers all come from the app that
holds the documents.

**Why a socket, and why the app speaks MCP.** The alternatives were weighed:

| Channel | Why not |
| --- | --- |
| The playtest harness | Compiled out of release, reads one script at launch, and finds controls by name, which a locked screen takes away. A reference for reaching app state, not a transport. |
| HTTP on localhost inside the app | Any web page in a browser can reach a localhost port; a socket file in your Library cannot be reached by one. And an HTTP server cannot launch the app when it is not running. |
| AppleScript / Apple Events | Needs an Automation grant per calling app (a prompt for every terminal), cannot carry a picture back cheaply, and has no schema. |
| A headless copy that edits files | The user ruled it out: the work must happen in the open document and be undoable. |

The socket needs no permission, works the same on a locked screen, and costs
nothing while nobody is connected.

**The bridge** (`Sources/PhotonzMCP`) is deliberately dumb. It finds the app,
launches it if it is not running, and copies lines both ways. If the app quits
mid-session the bridge answers any question still waiting with an error saying
so, and launches and reconnects on the next one, so an agent session outlives
an app restart.

Which app it reaches: `PHOTONZ_APP` = `release`, `dev`, `probe`, or a bundle
id. Unset, it takes the first one running of Dev, release, Probe; with none
running it launches the release app if one is installed, else the Dev build in
`dist/`. **A go loop runner always gets the probe**: the loop exports
`GO_LOOP_PID` to every runner, an MCP server inherits its session's
environment, and a session with `GO_LOOP_PID` that named no app is sent to
the probe (`AgentChannelAddress.choice`). The server a person installs for
themselves is in every runner's session too, and an unmanned runner must never
drive the Dev app a person is working in.

**It only ever opens the app it was asked for** (`AgentChannelAddress.launchAttempts`):
`PHOTONZ_APP_PATH` if given, then the bundle the bridge ships inside only when
that bundle IS the app asked for, then the app asked for by bundle id. Until
2026-11-10 the bridge's own bundle came first whatever was asked for, so a
loop runner, whose server is installed from /Applications, opened the installed
Photonz beside the person's Dev app and then waited for a probe that never came.
That stray copy, being older than the capture shortcut rule, then held the
capture shortcuts ahead of Dev until somebody quit it.

**Opening a session does not start the app.** Claude Code starts every MCP
server when a session opens and asks it for its tool list. The app leaves its
handshake and tool list beside its socket (`<name>.json`,
`AgentMCP.handshake`), and while the app is closed the bridge answers those
two from it, so Photonz starts only when a tool is called. (The very first
session on a machine, before the app has ever run with the channel, starts it
to learn them.) Anything else asked while the app is closed is answered "not
understood" (-32601), as the app itself answers it, and starts nothing
(`AgentChannelAddress.whileClosed`): Claude Code opens a session with
`server/discover` before `initialize`, and starting the app to hear it say no
opened Photonz the second a session began. Launching uses `open -g`, so the app starts in the background rather
than taking your keyboard; opening a document from the agent then brings its
window forward the way opening one from Finder does, because you asked to watch.

**The switch.** The channel is a Next feature, `next-agent-channel` in the
Experiments window, on by default in Next and absent from Current. Off, the app
opens no socket at all and the bridge says Photonz is not listening. It is read
at launch.

## Which document

Every tool that works on a document takes an optional `document` id. Ids are
short (`d1`, `d2`, ...), handed out the first time the app sees a window's
editor (when the window is seeded, and again when its canvas joins the window,
which is the only moment a file handed to the app as it starts is seen), and
stay the same for as long as that window is open.
`list_documents` lists them with their titles, files and which one is in front.
With no `document` given, a tool uses the one this session made or opened last
(`new_video`, `new_picture`, `open_document`, a reel `make_reel` made). A
session is one connection to the socket, which a bridge holds for as long as
its agent runs, so two agents, or an agent and a person bringing their own
window forward, never land in each other's documents
(`AgentSessionDocument`, `AgentDocuments.session`;
`Scripts/agent-own-document-drill.mjs`). If that document has been closed the
call is refused and names the open ones. A session that has made or opened
nothing uses the one in front: the editor window highest in the app's window
order (not the key window, which a walk or another app may be holding).

## What works on a locked screen

Everything in this slice. Nothing in the channel looks a control up by name or
needs a window on screen: reads come from the document, pictures are drawn
offscreen by the same renderer the canvas and the exporter use, and opening a
file opens its window whether or not anybody can see it. So the loop can drive
the agent tools overnight on a locked Mac. (Later slices that run menu
commands go through the command table, not through the menu bar, for the same
reason.)

## Seeing the work

An agent checks what it made by looking. Two kinds of answer:

* **A structured read** (`read_document`): the canvas, the layers as a tree
  with their frames, kinds, text, colours and styles, and on a video the tracks
  top to bottom with each clip's in and out, its cuts and the transitions on
  them, the markers and the playhead. Small enough to read in one go: defaults
  are left out, long text is cut at 200 characters, and past 400 layers the
  rest are counted instead of listed (`AgentDocumentRead`, PhotonzCore).
* **A picture** (`render_picture`, `video_frame`, `contact_sheet`): PNGs drawn
  by `DocumentRenderer`, returned as MCP image content so the model sees them.
  Each is scaled to fit `maxSize` (1024 by default, 2048 at most) so a 12
  megapixel screenshot does not eat the model's context. A video frame is
  drawn by `DocumentFrames`, the code the video exporter writes frames with, so
  the frame the agent sees is the frame the file would hold. A contact sheet is
  a grid of evenly spaced frames, each labelled with its time. Video frames
  come back on black, as the MP4 holds them: a movie has no see-through, and
  a frame handed back with its see-through in (a page fading in over the end
  of a clip) read as a white flash in a picture viewer that the film does
  not have.

## Tools

The tool list lives in PhotonzCore (`AgentTools`), with its JSON schemas, and
is unit tested: every tool has a schema of type object, every required argument
is a declared property, and every call is checked against the schema before
the app sees it, so a wrong argument comes back as a plain error rather than a
guess.

### Slice 1 (this task): reach, read, see, undo

| Tool | What it does | What the app already runs |
| --- | --- | --- |
| `list_documents` | Open documents: id, title, file, picture or video, size, length, in front, can undo/redo | the editors registered at seed (`EditorState.seed`) |
| `list_history` | Captures in History, newest first: index, file, picture or video, when | `CaptureStore.entries` (the History strip) |
| `open_document` | Open a file by path, or a History item by index; answers with its id once it is open | `AppCoordinator.openFileWindow`, `openRecording` (File > Open, History) |
| `read_document` | The structured read above | `PhotonzDocument`, `timelineTracks`, `clipCuts` |
| `render_picture` | PNG of the canvas as it is now (a video at its playhead), or of one layer, or of one region | `DocumentRenderer.render`, `render(only:)` (Copy, Export) |
| `video_frame` | PNG of a video at a time in seconds | `DocumentFrames.frame(atMS:)` (Export Frame, video export) |
| `contact_sheet` | A grid of frames across a range, each labelled with its time | `DocumentFrames` per frame |
| `watch_video` | Numbers for how a stretch moves and sounds, and a sheet of the frames that matter | see Watching a video |
| `undo` / `redo` | Step back or forward, one step or several | `EditorState.undo()` / `redo()` (Edit > Undo, Redo) |

### Slice 2 (`every-command-in-the-app-s-menus-can-be-run-by-n`): every command

| Tool | What it does | Maps onto |
| --- | --- | --- |
| `list_commands` | Every command with its name, menu, area, what it needs, its arguments, whether it can run right now on the named document, and a toggle's state. `area` and `readyOnly` narrow it | `AppCommandTable` (PhotonzCore) |
| `run_command` | Run one by name with checked arguments; one run is one undo step | `EditorState.run(_:)` (`Agent/AppCommandRunner.swift`), the switch the menu rows call |

**One table, one switch.** `AppCommandTable` names each command (`split_at_playhead`),
with the words of its menu row, where it lives ("Clip > Speed"), an area
(timeline, layers, edit, measure, view), when it can run in plain words, and its
arguments. `EditorState.run(_:)` and `canRun(_:)` are an exhaustive switch over
the names: each case calls exactly what its menu row used to call, and asks
exactly what its row's dimming asked. The menu bar rows now call
`editor?.run(.name)` and dim on `canRun(.name)`, so a row and an agent can never
disagree. The ⌫ row's "what does Delete take" rule moved into
`EditorState.deleteInHand` for the same reason.

**Picking first.** A menu row acts on what is in hand. An agent cannot click,
so a command declares what it can be told to pick first: `seconds` (moves the
playhead, as a click on the ruler does), `layers` (ids from read_document),
`piece` (one piece of a cut clip) and `track`. A toggle takes `on`; left out it
flips. Then the command's own arguments, checked against their choices
(`set_transition` `kind`, `set_speed` `percent`, `align` `edge`).

**One undo step.** `run_command` runs inside `EditorState.asOneUndoStep`, which
marks the history, runs, and folds whatever landed into one step
(`History.squash(since:)`). Picking a clip and cutting it is one Command Z. The
menu rows are not folded: they behave exactly as before.

**Coverage** (`EveryMenuCommandHasANameTests`): the test reads every `Button`,
`Toggle` and drawn row list in `EditorCommands.swift` and fails for any row whose
action does not go through `run(.name)` unless it is in `leftOut` (on purpose,
with the reason) or `notYet` (a list whose size is pinned, so it only shrinks).
The timeline right-click rows are placed by an exhaustive switch over
`TimelineMenuRow`; the layer right-click rows by title. Every right-click menu
is now also counted directly, menu by menu, by `AgentReachTests` (below). On
2026-10-19: 283 menu bar rows, 149 named, 56 left out, 77 not yet; 37 of 65
timeline right-click rows run a named command.

Right-click rows mostly act on the thing they were opened on through functions
that take it (`rollCutToPlayhead(at:)`, `duplicateLayer(id:)`). An agent reaches
the same edit by picking that thing and running the in-hand command. The rows
that were already "pick, then the in-hand call" now go through `run` too
(split, speed, detach and re-attach, speed stops, transition length and curve).

**The rest of the menu (`the-rest-of-the-menu-commands-can-be-run-by-name`).** The
not-yet list is empty: 284 menu bar rows, 215 named, 68 left out with a reason,
and 57 of 65 timeline right-click rows run a named command (214 commands). The
rules that got the last 77 rows there:

* *What a person is asked for, an agent says.* A row that opens a field, a
  sheet, a popover or a file panel (Rename…, Resize Image…, Canvas Size…, New
  Frame…, Freeze Frame…, Save as Preset…, Edit Word, Add Click…, Import Media…,
  Add Media at Playhead…, Export Sound…, Export Captions…) runs its command with
  the answer left out, and the command asks as it always did. The agent's schema
  makes the answer required, so `run_command` never opens anything
  (`AppCommandRunner+Asked.swift`).
* *A question is not put to an agent.* Turn into Picture and Turn into Path ask
  a person first; while an agent runs (`EditorState.agentIsRunning`) they do
  not, since the agent's one undo step is its way back. Save that would need a
  save box is refused with "export writes it to a path".
* *Picks that were missing.* A caption word is the one being said at `seconds`
  (and `read_document` now lists caption lines with each word's start); a zoom
  is the one at `seconds` on the clip in `layers`; a gap is the one at
  `seconds` on `track`, closed by `delete`; a stretch of keys is the one under
  `seconds`; a value to animate or stop is named in its Animate row's words.
* *Rows built as lists* (Insert Title Page, Animate ▸, Picked in Range) run
  every row through the command (`insert_title`, `animate_property`,
  `section`); the coverage test checks the builder does.
* *Waiting.* Commands that read or write a file, or measure a sound, finish
  before the answer comes back (`runAwaiting`), inside the one undo step.

`Scripts/agent-commands-drill.mjs` drives the probe as an agent does and proves
each command an agent can run is one undo step: it runs it, checks the document
changed, undoes once and checks the document reads exactly as before (43 of 43
on 2026-10-19). It never touches the clipboard, which is the person's.

**The panel and every right-click menu (`the-agent-coverage-check-counts-panel-controls-a`).**
`AgentReachTests` counts the two surfaces the menu bar test does not, read out
of the source by `AgentReachSource` (a reader rather than a registry in Core,
so a control is counted the day it is drawn):

* *The panel*: every control each section draws, in the files the panel copy
  budget reads plus the ones a section borrows from (effect rows, colour grade,
  chip and arrow tiles, the add-key control). SwiftUI controls and the app's own
  row controls (`LayerStyleSlider`, `VideoKit.DropdownRow`, `CurveRow` and the
  rest) count once per use; a control inside a labelled row is known by the
  row's words, so a slider and the box beside it are one setting. Ask's own
  section is not read: an agent is already the one asking.
* *Right-click menus*: every `MenuRow` list (`.command`, `.toggle`,
  `.submenu`), every row written into a `.contextMenu`, and the track header's
  menu, each listed under the menu it is in (`menus` names all 69), plus the
  timeline clip's rows by `TimelineMenuRow`.

Each control or row is reached by an agent tool and the field that sets it
(`set_layer.opacity`, checked against the tool's schema) or by a command
(`normalize_loudness`, checked against the table); a row or control worded as a
command's own title needs no line. Otherwise it is LEFT OUT with its reason, or
NOT YET reached with what is missing. Both not-yet lists are pinned, so they
only shrink, and a new control or menu with no line fails the build with its
file and line. The test prints the count per section file and per menu.

On 2026-11-10:

| Surface | All | Reached | Left out | Not yet |
| --- | --- | --- | --- | --- |
| Panel controls | 440 | 160 | 67 | 213 |
| in sections a picture shows too | 339 | 134 | 60 | 145 |
| in sections only a video shows | 101 | 26 | 7 | 68 |
| Right-click rows (69 menus) | 351 | 311 | 27 | 13 |
| of which the timeline clip's rows | 61 | 58 | 3 | 0 |

The menus are nearly all reachable, because every right-click row is a command.
The panel is where an agent is short: it can make most things but not change
them afterwards. The biggest not-yet groups, panel and menus together: a
component and its placed copies (variant, words, colours, room, properties;
27), saved styles and saved lines themselves (save, rename, recolour, remove,
unlink; 27), caption looks and caption styles (24), how a measurement looks
(15), titles once made (15), an added effect's settings other than a drop
shadow's, their order and their switch (13), a sound's volume, gain, fade
curve, EQ and compressor (12), a text layer's font, weight, tracking, leading,
alignment and reveal once made (12), charts once made (10), a motion row's
start, length and curve (9), and how pieces follow a resized box (8). The
follow-up that takes them on is
`an-agent-can-change-what-it-made-fonts-captions`.

### Slice 3 (`an-agent-can-draw-a-picture-with-shapes-paths-te`): pictures

| Tool | What it does | Maps onto |
| --- | --- | --- |
| `new_picture` | A blank canvas in a window of its own; answers with its id | `AppCoordinator.newBlankCanvasWindow` (File > New Blank Canvas) |
| `add_shape` | Rectangle, ellipse or highlight in a frame; line or arrow between two points; fill, line, thickness, corners, opacity, shadow | `AnnotationBuilder.layer` (the shape tools), landed by `addDrawnLayer` |
| `add_drawing` | Anything by `subject` (a thing or a scene), optionally `icon`, a `frame`, `style` (a look the person named), `scene`, `asked`, or the agent's own `svg`: painted for the request by the picture model on this Mac and traced into layers when it is running, else the SVG, read into layers. Nothing is stored or looked up | `AskPictureModel`, `PictureModelRequest`, `SVGArtwork`, `PhotonzDocument.addDrawing` (`docs/design/ask.md`, "Drawing a thing") |
| `add_path` | Points in order, corner or smooth (handles worked out Catmull-Rom style unless given), open or closed | `PathBuilder.layer` (the Pen), landed by `addDrawnLayer` |
| `add_text` | Words at a point, font, size, weight, colour, alignment, wrap width; `shadow: false` drops the Text tool's legibility shadow so an SVG keeps the words as text | `TextBuilder.layer` measured by `TextRasterizer.naturalSize` |
| `set_layer` | Frame, name, visibility, fill, line, thickness, corners, opacity, shadow, a text layer's words and size (its box re-measured) | `Layer.geometrySet` (the Position and Size fields), the Effects list's Border and Shadow |
| `find_elements` | The boxes the Measure tool sees in the picture plus every drawn layer, largest first | `ElementBounds.ladder` per probe (`AgentElementScan`) |
| `find_misalignments` | What is inconsistent on a UI screenshot: edges 1 to 8 points off, uneven gaps, padding and borders that differ, each with an id and both numbers | `LayoutRead` + `MisalignmentScan` |
| `mark_misalignments` | Those findings as redline layers, one each, one undo step | `MisalignmentMark`, `EditorState.addMisalignmentMarks` |
| `add_measurement` | `size` of a box or of the element at a point, `gap` between two boxes or around a point, `distance` between two points; answers with the names ("Size 220 × 26") and how many measured sides sit on a real edge | `addElementSize`, `addGapMeasure`, `addMeasure` (Size, Gap and Distance modes) |
| `find_measurements` | The redline of a UI screenshot chosen in code: one size of each kind of control (repeats measured once), then margin, padding, row height, section gap, neighbour gap, label inset; each mark with an id and its reading in points | `RedlinePlan` over `LayoutRead` |
| `mark_measurements` | Lays the ids: a size as one group, spacing as one caliper, every readout clear of words, controls, other readouts and lines, no leader crossing anything; a mark with no clean spot is left out | `RedlineLayout`, `EditorState.addRedline` |
| `list_components` / `place_component` | The Library's components (the document's, the shared shelf's, the starters) and a copy of one centred on a point | `componentEntries`, `placeComponent` (dragging a tile) |
| `export` | PNG (scale, background on or off) or SVG to a path | `ExportSizer.data`, `SVGExporter.data` (File > Export) |

Group, ungroup, delete, order, align and combine already run by name through `run_command` (slice 2), so they have no tools of their own. Each call is folded by `asOneUndoStep`, picks what it made, and lands exactly the layer the tool would have: a box's line is a Border in its Effects list, as one drawn by hand (`OutlineRetirement.swift`).

**The pure half** is `AgentDrawing.swift` (PhotonzCore): the typed specs, the builders, `AgentMeasurePlan` (the gap between two boxes, and the edge check) and `AgentElementScan`. The app half is `Sources/Photonz/Agent/AgentDrawingWork.swift`.

**Measuring puts the Measure tool in hand.** The readout planner keeps a number off the elements it measures only while the tool or a measurement is picked, so the measuring calls pick the tool up (and its mode) the way a person measuring has it, and the edge analysis the call ran is handed to the editor so the planner sees it.

**How find_elements reads a picture.** Probes run along the middle of every band between two of the picture's full-width horizontal edges, plus rows half a grid step apart (a switch's own edges are too short to show across the whole picture), with the straight-edged reader (a few milliseconds a probe). Each distinct thin or control-sized thing is read once more with the shape reader, which is the reader Size mode clicks with, so the box listed is the box a click would measure (a field's outer border, a switch's pill); a coarse grid with the shape reader then finds round cards and avatars. On the 1440 x 960 settings fixture it lists all ten controls exactly as Size reads them, 31 boxes in all, in about two seconds in the app (`AgentElementScanFixtureTests`). The edge check (`onEdges`) counts a side as on an edge within 3 px in the same edge map the tool snaps to.

The try paths: scenario 2 (a box in a cloud, as SVG) and scenario 3 (measurements on an open screenshot), run from fresh sessions on 2026-10-19: `queue/audits/2026-10-19-agent-drawing-transcript.md`.

### Slice 4 (`an-agent-can-cut-a-video-from-history-clips-with`): video

| Tool | What it does | Maps onto |
| --- | --- | --- |
| `new_video` | A new video in its own window; with `clips` (History indexes or paths) they are laid end to end on V1, the frame takes the first clip's size, and the length follows what is on it | `AppCoordinator.newBlankVideoWindow` (File > New Video), then `placeTimelineFile` per clip: Premiere's New Sequence from Clip |
| `add_clip` | A recording on a picture track, straight after the last clip unless `seconds` says where, overwriting what is there | `EditorState.placeTimelineFile(_:atMS:onTrack:)`, the overwrite Add at Playhead runs |
| `cut` | The blade at a moment on a clip (or the clip under it on the highest picture track) | `splitClipAtPlayhead` (B, Split at Playhead) |
| `trim` | Keep `fromSeconds` to `toSeconds` of a clip's recording, on the recording's own clock; `ripple` closes or opens the gap on every track. On a title or shape (no recording behind it) the two say when it arrives and goes from its own first frame | `ClipTrimSession` + `applyTrim` (the trim handles); `rippleTrimClipEdge` (⌘ on an edge); `moveLayerStart`/`moveLayerEnd` (a title bar's ends) |
| `move_clip` | Slide a clip to a time, or onto another track; refused where it would land over a clip | `moveClip(_:toInMS:)`, `moveClip(_:toTrack:)` (dragging the bar) |
| `set_transition` | A kind (or `none`) and a length on the cut at `seconds`, from read_document's `cuts`; a kind the cut cannot pay for is refused with the kinds it can take | `setTransition(_:at:)` (the transition picker), `withLength` (Length) |
| `add_title`, `list_titles` | A title page or name card in one of the Insert menu's styles, with its words; with `clip`, a page in front of that clip, the clip and what follows moving along, the default transition on the join | `insertTitleBeforeClip`, `insertTitle` (Sequence > Insert Title Page), then `commitTextEdit` + `relayOutTitle` per line, as typing does |
| `recommended_zooms`, `apply_zooms` | The zooms the app recommends from each recording's kept clicks, on the video's clock; then put them on, one step for every clip | `addSuggestedZooms` on a copy; `suggestZooms(onClip:)` (Add Zooms from Clicks) |
| `set_playhead` | Move the playhead | `moveDocumentPlayhead` |
| `export` | `format: mp4` with `size` (full, 1080p, 720p, 480p) and `quality` (high, standard, small), written straight to a path; answers once the file is there | `EditorState.writeVideo`, the write the Export sheet ends in |

**Times.** Every answer gives times exactly as read_document does
(milliseconds as seconds, never rounded), so a time handed back finds the cut
or clip it was read from (`agentCut(nearMS:)` allows 60 ms either way).

**The end of the video.** The playhead stops on the last frame, a millisecond
short of the end, so a clip added "at the playhead" at the end landed a
millisecond early, overwrote the last frame of the clip before it, and left
the two not quite meeting (no edit point, so no transition). `add_clip` lands
at a moment named outright instead (`placeTimelineFile(_:atMS:onTrack:)`).

**Words.** A title's lines are re-worded with the measure typing uses
(`TextBlockMetrics.roomyBox`): the centred line's box is four fifths of the
frame wide and stays that wide, so the words stay centred. A style's sample
second line the agent did not word is taken out rather than left reading "A
short line about it".

**Zooms come from clicks.** A recording made by Photonz keeps where the
pointer went beside it (`.photonzpointer`); the recommendations are built from
its clicks. A clip with none gets none, and `recommended_zooms` says so.

`Scripts/agent-video-drill.mjs` drives the probe as an agent does over two
short History recordings (copied, with their clicks, into a scratch folder)
and proves each edit is one undo step and the MP4 is written: 14 of 14 on
2026-10-19. Scenario 1, the Case 1 to 5 montage from a fresh session, is in
`queue/audits/2026-10-19-agent-video-transcript.md`.

**Each agent gets the document it made.** `new_video` and `new_picture` find
their editor by the one-off id their window was opened with
(`EditorWindowID.madeID`, kept on the editor as `seededFrom`), never by "the
first new window to come up". Until 2026-12-07 several agents asking at the same
moment were all handed whichever came up first, and worked in each other's
films. `open_document`'s fallback for a window not yet holding its file skips
any window made from nothing and any window holding a different file.
`Scripts/agent-new-race-drill.mjs` sends four of each at once from four
bridges, three rounds, and checks every answer is its asker's size and length:
14 of 20 wrong before, 30 of 30 right after.

### Design systems (`claude-can-make-and-edit-pictures-and-videos-in`)

Scenario 4 rebuilds a website's design system as a Library. Components were
already reachable (draw, `group`, `make_component`, `place_component`); what an
agent could not say was the system itself: named colours and type, and the
spacing a component keeps.

| Tool | What it does | Maps onto |
| --- | --- | --- |
| `list_styles` | The Styles shelf: colours (name, hex) and text styles (font, size, weight, colour), with ids | `colorStyles`, `textStyles` |
| `add_style` | A colour or a text style saved by name. Refused when the name is taken | the colour picker's Save style (`saveColorStyle(hex:name:)`); a text style straight onto the shelf (`addTextStyle`), since the Style row only saves from picked words |
| `apply_style` | A style put on layers by name: a text style re-sets the words and re-measures their boxes; a colour paints `fill`, `stroke` or `text` (the inside, else the ink, when unsaid) | dropping a text style's tile on words (`dropTextStyle`); choosing a colour style in a colour row (`bindColorStyle`) |
| `set_layout` | A group or frame as a `stack` (row or column), `grid` or `free`, with gap, row gap, columns, padding (one number or four sides), width and height (points or `hug`), spread and wrap | the inspector's Layout section: `setGroupLayout(id:kind:)` then `updateGroupLayout` |

A button is a group of a box and its words, made a padded row stack, with the
box made its surface (`run_command surface_behind`, Layer > Surface Behind the
Rest): painted to the group's edges, the words laid out on top. That is how the
starter Button is built, and `Scripts/agent-design-drill.mjs` builds one that
way through the bridge and proves each step is one undo step (16 of 16 on
2026-10-19). `read_document` shows a group's `layout`.

**Where a group is.** A group's stored size is unused; its box is
`localBounds`, which is already in its parent's space. `read_document` used to
hand an agent the stored 0 x 0 frame, and `set_layer` and every tool answer
shifted the box by the group's anchor a second time (a group at 100, 100
answered 200, 200). Both now go through `AgentDrawing.box(of:)`; the layers
inside a group are still measured from the group's top left, and the
`read_document` description says so.

**Words inside a copy.** A copy's pieces are rebuilt from its original after
every edit, so `set_layer` writing words straight onto one answered "done"
and changed nothing (scenario 4's first run detached thirty list rows with
make_unique to get round it). Words now land where typing over the piece
lands (`ComponentPieceEditing`): on the copy's own answer to the original's
wording knob, after giving the original one when it has none, which is the
inspector's Make Adjustable that an agent cannot press
(`PhotonzDocument.agentWordCopyPiece`). Anything else set on a piece is refused
with the two ways forward (edit_original, make_unique).

### Making a component (`asking-for-base-components-builds-the-real-set-w`)

`add_component` makes one Library component with every look it has in one
call: the `parts` of its first look (rectangle, ellipse, text, path, each with
`x`, `y`, `width`, `height` inside the component; words sit centred in that box
unless `alignment` says left or right, or centred in another part with
`centerIn`; a path's points are measured from its box), `firstLook` naming them,
and `looks`, each state with only what `changes` (fill, colour, opacity, a part
moved, resized, hidden or reworded). Each look becomes a named version
(`addComponentVersion`), the question they answer is called State, and the
looks sit in a row from `x`, `y`, `step` apart. A row that would land on
another drawing drops to the next free row at the same x, 24 clear. `labels`
makes it a row of the sheet. One undo step; the answer's `layer` is the first
look.

**The sheet is a table** (`asking-for-a-sheet-of-components-gives-a-clean-t`,
`AgentComponentSheet.swift`). Every labelled add_component lays every labelled
row on the canvas out again as one table, from where the table already starts:
the components' names on one left edge (the title's, when words larger than
the names sit above the table in the left quarter of the page, so title and
table share one margin: judges, 2026-10-24, read a title at 64 over names at
240 as "off-centre"), and rows grouped into sections of
exactly the same states (whatever their order or case), each under its own
header row naming each state once over its column, so no cell under a header
is ever empty (2026-10-24: every judge named the holes when rows with fewer
states shared a header). Sections stand 56 apart, rows 32 apart, every row at
least 44 tall with its looks centred in it so small controls keep the rhythm
of buttons, and within a section the shorter rows come first so none sits far
from its header under a tall one; a tall row (over 88 points, a card) under
any other row gets its section's header row again right above it. A 1 point
hairline (#E5E5EA, `Sheet Rule`) runs across the table halfway between one
section and the next header row, from the names' edge to the table's right, so
rows under a shared header read as its rows (2026-11-02: every judge read
Checkbox and Radio under a Toggle's header as "no state headers"). A state keeps
the column an earlier header row gave it when that column is one of its
section's own, so Focused is not under Pressed in the next section
(`keepingColumns`). Every look and header starts at its column's left edge,
so the columns share edges whatever the looks' widths (judges read looks
centred in their cells as "buttons centred while fields start from the left
edge"). Columns fill the canvas's width with the last column's widest look
ending the left margin from the right edge. Sections that fit share one
column step; one too wide for that takes every other column (three cards under
five buttons: the first, third and fifth), or every third, so its looks still
start on the columns above; a section of many states that can do neither
widens every column for itself, as long as the table stays within a quarter
more than the canvas (a list row spread over a grid of its own read as "the
column grid changes between sections"); and only a section too wide for any
of those spreads its looks over the table's width, the last ending on its
right edge, rather than widening every column (one 400 point navigation bar
once grew a sheet to 2448 points). The last column's room is reserved only for
what actually lands in it. Nothing is placed past the table's right edge,
since a canvas grown once widens every layout after it. Header words are set anew each time and found
again by name (`<State> Header`); the row's name (`<Row> Label`) is what makes
a component a row. A table that runs past the canvas grows it from the top
left in the same undo step, keeping its left margin on the right and under
its last row (`AgentSheetLayout.canvas(around:)`, called from
(`AgentDesignWork.addComponent`), so Ask's plan no longer guesses a height.

**What a person could not see is refused** (`AgentNewComponent.problem`,
2026-10-23). In any look: words on top of words, and words half on a box
(they belong wholly inside it or wholly off it: a segmented control's label
past its track, a tab's icon on its name). Words that cannot be read against
what is behind them (the topmost painted box under their middle, else the
white canvas; an APCA lightness contrast under 20, `RGBA.lightnessContrast`,
which refuses #007AFF on a pressed #0056CC that the 1.6 ratio let through and
keeps Apple's faint disabled greys). In the first look: a surface the canvas's
own white with no edge or shadow. A later look whose every change is a shade
too small to see (two colours under 1.2 contrast with no channel moving 48 of
255: #FF3B30 to #FF453A is refused, #2563EB to #1D4ED8 is plain). A part can
start hidden with `visible: false`, and a part a later look shows with
`visible: true` that the call never hid starts hidden on its own, so a
checkbox's Off has no check. A component drawn as one box big enough to hold
something (120 by 100) and holding nothing is refused as an empty box. Words
on words are looked for with words sized 0.56 of their size a letter, a
little wider than the 0.5 the length check uses ("← Back" ran 4 points into a
centred "Navigation" once built).

**What Ask's planner sets right itself** (`AgentComponentSense.swift`,
`madeSensible`, run first in `madePlain`, so only for Ask). Words go on one
type scale (13, 15, 17), so a sheet holds at most four sizes. An Off look
(Off, Unchecked, Unselected) of a component that also has an On look hides an
open stroked path (a tick) that shows in both, and an Off whose biggest box is
filled with a colour or near black gets the off grey #E9E9EA, the On looks
keeping the colour it had. A Disabled look whose words stand out more than the
first look's is set between what is behind them and the first look's colour,
as faint as still reads. Each is kept only when the call can still be built.
The planner then builds the component once on an empty picture, words sized
from their font, so a look whose change cannot land (a planned Navigation was
skipped when the plan ran) is refused while the model can still fix it
(`AskConversation.cannotBuild`), and a tool's refusal reads as its own words
wherever it is shown (`AgentToolError` is a `LocalizedError`).

Ask's planner does not hand those refusals to the model on this Mac, which
sent a refused call back unchanged until its rounds ran out
(`AgentNewComponent.madePlain`): it widens a too-small shade the way it
already leans, edges a white surface with a hairline, and sets unreadable
words in the nearest of near black, secondary grey and white that reads. It
also refuses a component drawn the same as one already planned (a Toggle and
a Switch), words of the model's own once the table has rows, decodes `&amp;`
and kin, asks once for a title when the sheet has none (and puts it first),
and takes a component sent back unchanged out of the talk, asking for the
next kind as a new turn instead. Ask's trace now notes every refusal's words.

It exists because the five-call-per-piece route (draw, group, make_component,
add_variant, find the copy's pieces, recolour them) was out of reach of a model
on this Mac planning blind, so Ask answered "base components" with the five
starters (the user, 2026-10-20). Nothing about which components a kit holds or
how one looks is stored: the call says it. Built in
`PhotonzDocument.agentAddComponent` (`AgentComponent.swift`), measured and
landed by `AgentDesignWork`.

**Key order on the wire.** The model built into Photonz runs on llama.cpp,
which holds a tool call to its schema and lets the model write keys only in the
order the schema lists them. Sorted, that put `height` before `width` and every
look before the parts it changes, so the model wrote a box with no height and
no looks at all (2026-10-23). `AskTools.wireEncoded` sends add_component's keys
in the order a person writes them (`componentKeyOrder`); every other tool goes
out sorted, exactly as before.

**Reading one layer.** `read_document` lists 400 layers at most, top first; a
board with a page of thirty rows runs past that and the rows below stop being
listed. `layer` reads one group, frame or component and everything inside it
with the whole budget.

### Keys (`an-agent-can-set-read-and-change-a-layer-s-keys`)

`change_keys` changes what is keyed all at once, for a tweak: `speed` retimes
every key (and the lap, when no layer is named), `amount` scales each value from
where it starts, each key keeping its curve. `add_drawing`'s `forMotion` keeps each
`<g id>` a group and stands an icon on its viewBox, so its parts can be keyed.

`set_keys`, `remove_keys` and `set_timing` (`AgentKeys.swift`) write the keys a
person sets: the same `LayerMotion`, on the same lap (`PictureKeys.swift`), so
they land on the strip where a hand can pick, drag and ease them. There is no
second model, and a picture stays a picture: its first key gives it a lap.

* **Times are the document's**: a moment of the lap, or of the video. A key
  outside a clip's stretch is refused; a key past a picture's lap grows the lap,
  and the answer says so. A lap may end exactly on its last key and no sooner.
* **Values are the panel's**, so what is read can be handed straight back:
  opacity 0 to 100 here, where `set_layer` says 0 to 1.
* **A `curve` belongs to the run leaving its key**, in the Curve dropdown's
  words (`AgentKeyCurve`), plus `cubic-bezier(...)` for a drawn one.
* **`read_document`** lists `keyed` under a layer, `emptyKeys` for moments Add
  Key left with nothing in them, and `lap` and `playheadSeconds` on the
  document. A motion on a still picture is not a key and is not listed.
* **A keyed picture has moments to look at**: `set_playhead`, `video_frame`,
  `contact_sheet`, `render_picture` (at the playhead), `seconds` on `run_command`
  and `play_pause` all answer on one. `export` writes SVG the way Copy SVG does,
  moving, with `lapSeconds` and `notMoving` in its answer.
* **Ask** is shown the three only where the request is about motion or the
  document has a lap (`AskTools.keyDoing`), since tools cost reading time on
  every request. When to animate is `ask-animates-what-it-makes-an-animated-svg-icon`.
* Volume is left out: its keys are the mixer's level points, not a motion.

The file plays what the timeline plays because `MotionSVG.keyStops` writes a
motion whose keys say their own curves one stretch at a time. Until 2026-11-06
a two key motion went out on `motion.curve`, so a linear spin eased and a held
key slid. A walk can call a tool with the `agentTool` step: `agent-keys-walk`
is a person changing what a tool set, and `Scripts/agent-keys-drill.mjs` is the
whole try path over the bridge.

### Music: beats, bars and build (`photonz-hears-the-beats-bars-and-build-of-any-mu`)

Photonz hears the music under a video the first time an agent asks:
`read_document` gives every sound clip of music a `music` entry on the video's
clock (after trims, cuts and speed): `bpm`, `beatsPerBar`, every beat, every
bar line (`bars`, bar 1 the first downbeat heard), `sections` (intro, build,
drop, breakdown, groove, outro, each with its bars and seconds), each bar's
`energy` from 0 to 1, and `tempoChanges` where the tempo moves. The clip the
bars are counted on says `countsBars`: the longest piece of music, with every
other analysed clip on its track (a loop laid end to end keeps counting).

Wherever `add_clip`, `cut`, `trim`, `move_clip`, `add_title`, `set_keys`,
`set_transition` and `set_playhead` take seconds they also take a bar, such as
`"bar 9"` or `"bar 9 beat 3"` (a fraction goes that share of the way to the
next beat). The call comes back to the app as `musicTime`, the bar is turned
into seconds against the document's music (`AgentMusicTime.resolve`; a trim's
bar becomes the moment of its own recording that plays there) and the call is
read again. A bar past the music is refused with the bars there are.

The hearing itself is `MusicAnalysis` (pure, `MusicBeats.swift`) fed by
`MusicListener` (PhotonzMedia: decode to 22.05 kHz mono, a 1024 point FFT on
Accelerate every 256 samples). It is kept beside the file, never in the
document: `MusicHearing` holds the last 32 in memory and writes each to the
caches folder against the file's stamp, so a song is heard once. Three minutes
of AAC take about 0.2 s in a release build. Accuracy is measured on songs built
out of Apple Loops (`MusicBeatsBenchTests`), where every beat is known exactly.

### Watching a video (`an-agent-can-watch-its-own-video-and-tell-whethe`)

An agent sees stills; `watch_video` tells it how a stretch of video moves and
sounds. The app draws every frame of the stretch (at most 120 s) through the
export's own `DocumentFrames`, small and grey, and mixes the sound through the
export's own `AudioMixdown` composition (`AudioMixdown.samples`, padded to the
stretch so a silent tail counts). `VideoWatch` (PhotonzCore) measures, and
`VideoWatchReport.make` writes the answer: JSON with a `problems` list of plain
sentences, and one PNG sheet of the frames that matter.

| Measure | How | Bar |
| --- | --- | --- |
| Held and jumping frames | change into each frame against the median of the six round it, outside cuts, layer edges and each line's entrance | held under 0.2x with motion either side; jump over 3x and 1 grey level |
| Blank and flashing frames | a run of flat frames between frames that show something, where nothing is drawn or a picture is on screen; a frame or two far off both sides in brightness | flat: spread under 2 grey levels; flash: 40 levels |
| Blink per transition | largest frame change inside it against the median of the moving ones (the reel lab's `blink.py`) | 3 |
| Cuts and lines against the beat | nearest beat and bar of the music Photonz heard (`MusicGrid`), else `beats`/`bars` passed in | 50 ms |
| Time to read | a third of a second plus a quarter second a word | the line's own time on screen |
| Type over what is behind it | the letters drawn alone (no plate, no shadow) give the mask; contrast of their colour against the worst tenth of a 3 px ring round them in the frame | 3:1 display type, 4.5:1 small |
| Letter jitter | `LetterSteadiness` on the line drawn alone at export size, after it has arrived, unless its spacing or weight is keyed | 0.1 px |
| Sound | silences (-50 dBFS, 0.25 s), clipping (3 samples at full scale), BS.1770 loudness (matches ffmpeg ebur128 within 0.1 LU), ending (stops early, cut off, rings out), hit and lift on the reveal, a fader slam (a layer's level line turning every sounding part of it up at once: `VideoWatch.levelJumps`, `MusicLevelJump.swift`) | -14 LUFS within 2 LU; a hit within 80 ms; a 1 LU lift; no rise of 6 dB within 150 ms on a level line (a duck's return is 4.9 dB of it; a stem arriving from silence is the arrangement and is not counted). Added 2026-12-06 after the Photonz reel take 1 faked its hit with the fader and the user heard "the volume cranked up too abruptly" |

`Scripts/watch-video-drill.mjs` builds a reel with a fault planted for each
measure and a clean twin, and checks the report names every fault and nothing
in the twin.

### The skill and the plugin

`plugin/` is a Claude Code plugin: the Photonz skill
(`plugin/skills/photonz`) and the server (`plugin/.mcp.json`, which
runs `Scripts/photonz-mcp.sh`). The skill is the part an agent reads before it
starts: the do, look, fix loop (read, do one thing, render it, judge it against
the ask, fix), which tool serves which area, the facts that cost a wasted step
when missed (top-left points, a group's children measured from its corner,
the Text tool's legibility shadow, absolute export paths), the house look (one
8 point grid, one of each: accent, radius, stroke, family; the app's own title
styles and transitions, the same throughout; legible always) and a map of
the recipes. `SKILL.md` is read whole the moment the skill is picked, so it
holds only that (about 16 KB, under a 24 KB budget); each method lives in its
own file under `recipes/` (reels, design systems, pictures, screenshots) and
is read when that kind of work starts. The hand-written 3D web page kit that
once lived in `demo-reel/` was retired on 2026-12-08, when fresh agents'
native reels beat it on every brief of the reel-cost eval at a fifth of the
tokens; it is kept for that eval only, in `Scripts/sizzle-eval/html-kit/`.

The skill cannot fall behind the app quietly. `AgentSkillCoverageTests` fails
when a tool is not on the map in `SKILL.md`, when an argument is named nowhere
in the skill and is not in `plugin/skill-ledger.json` as left to the tool's
own schema on purpose, when a kind the app offers for a transition, camera
move, light, piece move, framing look or device is never named, and when the
skill outgrows its budgets. `Scripts/skill-plan-eval.sh <skill folder> <out>`
asks a fresh agent, holding only that copy of the skill, to plan a reel as the
calls it would make, and scores which of the newest tools it reaches for.

`Scripts/install-mcp.sh` registers the server and links the skill into the
user's skills folder (`~/.claude/skills/photonz`, a link so it follows the
repo); `--remove` takes both out, and only a link it made. For one session
without installing anything: `claude --plugin-dir <repo>/plugin`. The scenario
runs use the plugin for the skill and `--strict-mcp-config` with the probe
server, so a session has exactly the skill and the server.

A website is seen through headless Chrome (the skill gives the command, with a
time budget so animated pages settle), opened in Photonz as a picture and read
with `render_picture` regions and `find_elements`.

## Answers and errors

A tool answer is MCP `content`: a short text part (JSON for reads, one line
for actions) and, for the picture tools, an image part. A tool that cannot do
what it was asked answers with `isError: true` and one plain sentence saying
why and what to do instead ("No document is open. Open one with
open_document."). A malformed request gets a JSON-RPC error. Nothing in an
answer is shown to the person, so the copy rules for the app's chrome do not
apply, but the answers still never name a vendor.

## Trying it

```
Scripts/install-mcp.sh --probe          # once
Scripts/probe-app.sh                    # or let the first tool call start it
claude                                  # a fresh session, then ask:
> what is open in Photonz, and show me the frame 10 seconds in
```

The first slice's run of exactly that is in
`queue/audits/2026-10-19-agent-mcp-transcript.md`.

## Not in this slice

* Notifications when the person changes the document while the agent works:
  the agent reads again when it needs to.
* Keeping an installed skill current by itself after the app updates: the
  row says Update and one press does it.
