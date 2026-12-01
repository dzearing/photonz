# Reel lab batch 6 research: one brand

You research ONE brand for a private spec ad that a later builder makes in Photonz (a Mac video editor) through its
agent tools. You do NOT build the ad. Your output is a references file, OUR OWN captures of the brand's real
product, its logo file, a type face, and three original conceits. Work from `/Users/dzearing/git/photonz`. Today is
2026-12-01.

Read first (skim; they are your templates):
1. `queue/audits/2026-12-01-reel-lab-6/ADS.md` (your ad's row, and the originality gate: READ IT CLOSELY).
2. `queue/audits/2026-11-30-reel-lab-5/REFS-nike.md` (THE TEMPLATE for the references half: same sections, same
   measured numbers). Batch 5's research prompt is `queue/audits/2026-11-30-reel-lab-5/RESEARCH-PROMPT.md`: its
   tools section and its rules on films, measuring and type all still hold, with `reellab6` for `reellab5`.
3. `queue/audits/2026-12-01-reel-references-before.md` (why: batches 3 to 5 were the brands' films re-cut).

## What is different from batch 5

- **No footage clips from the brand's films.** The two reference films are measured and described (finish: pace,
  cuts, type, sound, colour, end card) and NOTHING is cut from them for the ad. Write "Footage" as "Our captures".
- **Our captures of the real product are the footage.** You record the product yourself (below). This is the most
  important part of your work: the ad lives or dies by how beautiful these are.
- **The end card is our set lockup from the brand's own logo file**: download the official logo (SVG preferred,
  else a large PNG with transparency) from the brand's own site or press page into
  `/tmp/reellab6/refs/<brand>/logo/`, note its colours and the brand's own lockup rules (clear space, colours on
  which grounds) from its brand or press page if it has one.
- **Three conceits that are ours.** Each must be a story neither reference film tells, in a beat order neither
  uses, with lines that are not the brand's tagline or a reference's words (a plain description of what the shot
  shows is always safe). Under each conceit, write one line on how it differs from each reference. Each conceit is
  built from YOUR captures plus Photonz titles, backdrops and shapes; name the capture by file for every beat.

## Captures: how

You have Chrome tools (`mcp__chrome-devtools__*`; load them with ToolSearch, e.g.
`select:mcp__chrome-devtools__new_page,mcp__chrome-devtools__emulate,mcp__chrome-devtools__take_screenshot,mcp__chrome-devtools__screencast_start,mcp__chrome-devtools__screencast_stop,mcp__chrome-devtools__evaluate_script,mcp__chrome-devtools__navigate_page,mcp__chrome-devtools__take_snapshot,mcp__chrome-devtools__click,mcp__chrome-devtools__type_text,mcp__chrome-devtools__press_key,mcp__chrome-devtools__hover,mcp__chrome-devtools__close_page`).
Two other agents share this Chrome at the same time: ALWAYS pass your own `pageId`, open your page with
`new_page` + `background: true` + `isolatedContext: "reellab6-<brand>"`, and close only your own pages at the end.

- Viewport: `emulate` with `viewport: "1920x1080x2"` (stills come out 3840x2160) or `"1280x720x3"` for a bigger
  UI in the frame. Try `colorScheme` dark and light if the product has both; pick the gorgeous one.
- The Chrome tools may only write under `/Users/dzearing/git/photonz/.reellab6/<brand>/raw/` (git ignores it).
  Convert everything you keep into `/tmp/reellab6/refs/<brand>/captures/`:
  - stills: keep the 3840x2160 PNG as is (`s01-<what>.png` ...);
  - screencasts come out as AV1 at a variable rate, about 30 fps while the page changes: convert with
    `ffmpeg -i in.mp4 -vf "fps=30,scale=1920:1080:flags=lanczos,format=yuv420p" -c:v libx264 -crf 16 -an v01-<what>.mp4`
    (bound every ffmpeg with `perl -e 'alarm 300; exec @ARGV' ...`).
- Drive interactions with `evaluate_script` in steady timed steps (e.g. scroll 8 to 14 px every 16 to 33 ms, type
  one letter every 90 to 140 ms) so the screencast gets continuous frames; slow, smooth and purposeful, the way a
  product film moves. Real clicks and typing with the click/type tools are fine too. A screencast holds the page
  still between changes, so start the interaction about 0.3 s after `screencast_start` and stop 0.5 s after it ends.
- Signed out, no account, no personal data. You may hide sign-up nags, cookie banners and promo footers with
  injected CSS (`display:none`); never alter the product's content. Pick content that looks DESIGNED: the brand's
  most colourful, best composed pages (the user rejected an ad whose product content looked "so gross and bland that
  it would turn customers away", and another as "PowerPoint gross").
- Real people: no real person's face filling the frame and no real person's name as the subject of a shot. Grids of
  album art, listing photos or tiny avatars are fine; crop or choose views where nobody is the hero.
- Aim for 16 to 24 keepers: about 10 stills (wide and tight framings of the best views; Photonz pushes and pans them)
  and 6 to 12 screencasts of 2 to 6 s (real interactions). LOOK at every keeper with the Read tool (downscale a copy
  with `sips -Z 1400`) and drop any that is bland, half-loaded, has a spinner, a nag, a cursor blob or a cut-off
  element at an edge. Make a contact sheet of the keepers: `/tmp/reellab6/refs/<brand>/captures/sheet.png`.

## Hard rules

- PRIVATE. The repo is public. Films, frames, captures, sheets, audio, logos and fonts NEVER go in the repo except
  under the git-ignored `.reellab6/`. The only files you write in the tracked repo are
  `queue/audits/2026-12-01-reel-lab-6/REFS-<brand>.md` (text) and numbers-only JSON in
  `queue/audits/2026-12-01-reel-lab-6/ref-measures/`. Never `git` anything.
- Films go to `~/Movies/Photonz Sizzle Masters/brand-refs/<brand>/` as batch 5's did. Tools: `/tmp/reellab6/tools/`
  (music_rank.py, keyfit.py, cut.sh), the yt-dlp and analyze.py named in batch 5's research prompt.
- Only the brand's own official channels and pages. Product films with music, 15 to 90 s, 2024 to 2026 preferred.
- Never touch the Photonz app (no mcp-call, no probe, no Photonz Dev). Bound every command; leave nothing running;
  keep memory small.
- Type face: the brand's own face if it is openly licensed; else the nearest OFL or Apache face to what the films
  set their lines in. Check the licence at its source, download the files into `/tmp/reellab6/fonts/<brand>/`, give
  family, PostScript names and weights, and which weight matches headline, hero word and quiet line. Do NOT install.

## What to produce

`queue/audits/2026-12-01-reel-lab-6/REFS-<brand>.md` (15 to 25 KB) with: the two reference films (measured and
described as the template does, finish only), what both share, also looked at; what the brand says (cited, lines
safe to use, what not to show or claim); **Our captures** (a table: file, what it shows, length or size, best crop,
why it is beautiful); the logo file and lockup rules; the type face; three original conceits (bar-by-bar at the
genre's tempo, reveal on a phrase near 22 s, end 4 to 5 s with our set lockup once, at most four words a card, every
beat naming its capture, each with "how it differs" from both references). Recommend one.

Finish with a report under 300 words: the two films (id, title, length), the captures count and folder with the
three best, the logo file, the font (licence, files, names), the recommended conceit, and anything you could not get.
