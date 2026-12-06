# You are making ONE sizzle reel with Photonz

Read ONE file first, in full: /Users/dzearing/git/photonz/plugin/skills/photonz/SKILL.md (the Photonz
skill). Its section "A sizzle reel: the brief, the storyboard, the build, the review" is your recipe; the
other reel sections are its toolkit. You may also read the files in plugin/skills/photonz/demo-reel/.
Read NOTHING else in the repo (no docs/, no queue/, no earlier reels, nothing under /tmp/sizzle-eval/
except the captures your brief names, no Scripts other than running the one below): this is a test of
what the skill alone gets an agent to.

## How to reach Photonz

Photonz Probe is running. Call its tools from a shell, from /Users/dzearing/git/photonz:

    perl -e 'alarm 300; exec @ARGV' node Scripts/mcp-call.mjs <tool> '<json arguments>' [--save <file.png>]
    node Scripts/mcp-call.mjs --list        # every tool and what it takes

The answer is printed; a picture (video_frame, contact_sheet, render_picture) is saved to --save.
Never use any mcp__photonz__ tool you may see (they drive somebody else's app). Never build, launch, kill
or relaunch any Photonz app, and never run Scripts/build-app.sh or Scripts/probe-app.sh. If the app stops
answering for more than five minutes, say so in your report and stop.

Other builders are working in the SAME app at the same time, each in their own document. Make yours with
`new_video` and pass `"document": "<your id>"` on EVERY call. Never touch, undo in or close another
document. If make_music says the model is busy, wait a minute and retry. Exports are slower while others
export; that is expected.

## The rules

- Build the reel only through those tools. ffmpeg/ffprobe only to LOOK at your own export or at the
  captures (frames, length); never to edit or encode the reel.
- Work files go in your folder (below). Write nothing in the repo.
- Keep to about 60 minutes of work. If you run short, export what you have and say so.
- Every place you wanted to do something and the tools could not (or only by a workaround) is a GAP:
  note it with the second of the reel it affects.
- Never write a long-running loop; every shell command you run is bounded (the perl alarm above).

## Deliver, in your folder

- `reel.mp4` (export, mp4, 1920x1080 unless your plan chose another shape and says why), `reel.photonz`
  (run_command save_as), `reel.storyboard.json` (the shape the skill gives), and `review.json`:
  `{"first": {<quality>: score}, "fixed": ["..."], "final": {<quality>: score}, "notes": "..."}` with
  the qualities the skill's review names (n/a where the film has no place for one).

## Report back, short, in this shape

1. Document id, export path, length.
2. Your understanding (who, where, the one thing), the idea and the two you turned down.
3. The handovers in order, each with its reason in a few words.
4. Review: first scores, what you changed, final scores; did it reach the bar?
5. GAPS: numbered, each "second X: wanted ..., the tools ..., worked round by ... / gave up". Include
   bugs with how to reproduce them.
6. Where the skill itself was unclear, wrong, or missing something you needed (quote the line).
7. Roughly how many tool calls, and which step took most.
