# Reel lab batch 5 research: one brand

You research ONE brand for a private spec ad that a later builder makes in Photonz (a Mac video editor) through its
agent tools. You do NOT build the ad. Your output is a references file, cut footage clips, lockup clips and a type
face recommendation. Work from `/Users/dzearing/git/photonz`. Today is 2026-11-30.

Read first, in order (skim, they are your template):
1. `queue/audits/2026-11-30-reel-lab-5/ADS.md` (your ad's row: length, mood, genre, reveal).
2. `queue/audits/2026-11-30-reel-lab-4/REFS-edge.md` (THE TEMPLATE for your output: same sections, same depth,
   same kind of measured numbers, same footage table, same three conceits with a bar-by-bar plan). Batch 4 did this
   for five Microsoft products in about 13 minutes each.

## Hard rules
- PRIVATE. The git repo is public. Films, frames, sheets, audio, clips, logos and fonts NEVER go in the repo. The
  only files you write inside the repo are `queue/audits/2026-11-30-reel-lab-5/REFS-<brand>.md` (text) and numbers
  only JSON in `queue/audits/2026-11-30-reel-lab-5/ref-measures/`. Never `git` anything.
- Films go to `~/Movies/Photonz Sizzle Masters/brand-refs/<brand>/` (`<id>.mp4`, `<id>.en.srt` when there are
  captions, `<id>_sheet24.png`). Work files and clips go under `/tmp/reellab5/refs/<brand>/` (clips in `clips/`).
- Only the brand's OWN official channels and pages (YouTube channels: Google, Made by Google, Google Pixel, Gemini,
  Google Photos for Google; YouTube's own official channel / YouTube Creators / YouTube Shorts for YouTube; Nike's
  official channel for Nike). Product films with music, not tutorials or talking heads.
- Never touch the Photonz app (no mcp-call, no probe, no Photonz Dev). Bound every command (yt-dlp, ffmpeg) with
  `perl -e 'alarm 300; exec @ARGV' ...` or similar; never leave anything running. Keep memory small.

## Tools
- yt-dlp: `~/Library/Caches/photonz-sizzle-refs/venv/bin/yt-dlp` (e.g. `-f "bv*[height<=1080][ext=mp4]+ba[ext=m4a]/b[height<=1080]" --merge-output-format mp4 --write-auto-subs --sub-langs en --convert-subs srt -o "<dir>/%(id)s.%(ext)s" <url>`; `ytsearch10:<words>` and `--flat-playlist --print "%(id)s %(duration)s %(upload_date)s %(title)s" <channel url>/videos` to find films).
- Measure a film: `mkdir -p <out> && ~/Library/Caches/photonz-sizzle-refs/venv/bin/python -I ~/Library/Caches/photonz-sizzle-refs/scripts/analyze.py <film.mp4> <out>` (writes `<id>.measure.json` and 1 fps `<id>_sheetN.png`; the out dir must exist), and the music: extract `ffmpeg -i film.mp4 -vn -ac 2 -ar 44100 <id>.wav`, then `~/Library/Caches/photonz-sizzle-refs/venv/bin/python -I /tmp/reellab5/tools/music_rank.py <id>.wav > <id>.music.json` (table on stderr). Copy the two `.measure.json` and `.music.json` (numbers only) into `queue/audits/2026-11-30-reel-lab-5/ref-measures/`.
- A 24 frame sheet: `ffmpeg -i f.mp4 -vf "fps=24/<len>,scale=320:-2,tile=6x4" -frames:v 1 <id>_sheet24.png`. LOOK at sheets and frames with the Read tool; that is how you describe the films.
- Cut a clip: `/tmp/reellab5/tools/cut.sh <src> <start> <end> <out> [crop|nocrop] [speed]` (1920x1080 30 fps H.264, video only; crop drops a bottom footer; edit a copy of it if you need a different crop).
- Web pages: use WebFetch / WebSearch if you have them; otherwise `curl -sL` with a plain browser user agent.

## What to produce
1. **Two reference films** of the brand's own, 15 to 90 s, recent (2024 to 2026 preferred), product films with music
   that a 30 s spec ad can honestly be compared to. Measure both (cuts/min hard and soft, hit, bpm and steadiness,
   key and share, reveal, lockup times, loudness shape) and describe hook, footage/UI or product presentation, type
   (face, weight, size, placement, words per card), colour, music, sound design, end card, exactly as REFS-edge.md
   does. Plus "What both films share" and "Also looked at".
2. **What the brand says** (from its own current pages, cited with URLs): what the product does in its own words,
   lines safe to borrow, and what NOT to show or claim (retired names, availability limits, no competitor names, no
   numbers without footnotes).
3. **Footage**: 6 to 14 clean clips, 1.5 to 4 s each, of the brand's own footage, chosen to look GORGEOUS (the user
   rejected bland screens: "so gross and bland that it would turn customers away"), no burned-in captions,
   disclaimers, subtitles, "screens simulated" lines, watermarks or half-finished transitions at either end. Check
   first and last frames of every clip. For Nike: the brand's own athletes and product shots as Nike cut them
   (running, training, the shoe); no athlete's name set in type. Table in REFS as the template has it.
4. **End card material**: the brand's own lockup (logo, or logo plus line) cut from its film as a short clip (2 to
   3 s, moving if the film's is moving) plus a still `.png`, with the ground colour noted; several variants if the
   films have them (light and dark ground). This is the only place the brand's mark appears; it is never set as type.
5. **Type face**: the brand's own face is not ours to use. Find the OPEN licensed (SIL OFL or Apache) face that best
   matches what the films set their lines in. ADS.md names the first candidate for your brand; check its licence on
   its own source (Google Fonts page or the font's GitHub repo, read the LICENSE), download the font files (static
   TTF or OTF in the weights you need, or the variable TTF) into `/tmp/reellab5/fonts/<brand>/`, and in REFS say:
   the face, its licence and source URL, the PostScript and family names (`fc-scan` may not exist; use
   `python3 -c` with the files' name table, or `mdls`, or `/usr/bin/xxd`, whatever works), the weights available,
   which weight matches headlines, the hero word and a quiet line in the brand's films. Do NOT install it; the
   coordinator installs and tests it.
6. **Three conceits** for the ad, each with a bar-by-bar plan at the genre's tempo (ADS.md), the reveal on a phrase
   near 22 s, the end card 4 to 5 s (lockup once), at most four words a card, and footage rows by number, exactly
   as REFS-edge.md's conceits. Lines must be the brand's own or a plain description of the shot. Recommend one.

Write `queue/audits/2026-11-30-reel-lab-5/REFS-<brand>.md` (aim 15 to 25 KB) and finish with a report under 300
words: the two films (id, title, length), clip count and folder, lockup files and grounds, the font (licence, files,
names), the recommended conceit, and anything you could not get.
