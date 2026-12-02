# Reels

Every reel made for the user to watch: sizzle reels, transition and title reels,
before and after comparisons. Newest first in `reels.json`; shown on the
dashboard's Reels page (http://127.0.0.1:8791/#reels) and in Finder at
`~/Movies/Photonz Reels`.

Add one with `node queue/bin/reel-add.mjs <video.mp4> --title "..." --task <id>
--made-on "<version and app>" --kind sample|before|after|reference --notes "..."`.
Never copy a file in by hand: the list is what the page reads.

A reel that shows a real brand (spec ads for Microsoft, Google, Nike) adds
`--private`: it goes to `queue/reels/private/`, which git ignores, because this
repo is public. The Reels page lists it with the rest, tagged this Mac only.

## References: what a reel was made from

A reel judged against other films (every reel lab ad) carries its references,
so the Reels page shows them beside it: each film with a poster, a link and a
side by side player, a bar across the reel coloured by where each second of its
picture came from, the share of seconds by kind, and how ours differs (story,
order, lines, music, look). Add `--refs <source.json>` to `reel-add.mjs`, or
attach to a reel already listed with `node queue/bin/reel-refs.mjs <source.json>`.
Posters, playable copies and matched contact sheets go in `refs/` beside the
reel (`private/refs/` for brand ads, never in git).

A source file, one per reel:

```json
{
  "ad": "6.1", "product": "Spotify",
  "reel": "<file name in reels.json>", "alsoReels": ["<another cut with the same picture>"],
  "doc": "/path/to/the/reel's/doc.json  (read_document's answer, saved)",
  "references": [{ "id": "<youtube id>", "title": "...", "channel": "...", "year": 2025,
                   "url": "https://...", "file": "/local/copy.mp4" }],
  "clips": { "<every clip layer name in doc.json>": {
      "kind": "reference | brand | page | ours", "film": "<id or 'product page'>",
      "filmTitle": "...", "what": "3 to 10 plain words", "evidence": "script:line or footage row" } },
  "lines": ["our on screen lines in order"], "refLines": ["the reference's own lines"],
  "names": ["product names that are not a line (default: product)"],
  "differs": [{ "aspect": "story | order | lines | music | look", "follows": "yes | partly | no",
                "says": "one plain sentence with specifics" }]
}
```

Kinds: `reference` is cut from a film this reel is judged against (its end card
too); `brand` from any other film of the brand; `page` the brand's product
pages, photos, icons and logos; `ours` is what we captured, made or set in
Photonz. The picture is measured on a 32 by 18 grid every 0.05 s: each cell is
the topmost clip's kind, or ours where no clip covers it. The originality gate
(`queue/audits/2026-11-29-reel-lab-2/RUBRIC.md`) reads these numbers.

## Measuring a reel

Every reel lab ad, and any reel an agent makes, is measured with the agent tool
`watch_video` on the edit (the whole reel, or 120 s at a time): blink ratio per
cut (bar 3), type on screen long enough to read and readable over what is behind
it, letter jitter, held, jumping, blank and flashing frames, cuts and lines
against the beat, and the sound (silences, clipping, LUFS against -14, how it
ends, the hit and lift on the reveal). It replaces the scripts earlier batches
kept under `/tmp` (`blink.py`, `kinetic-type-bar-light.py`, `typebar_white.py`)
and ffmpeg's silencedetect. `Scripts/watch-video-drill.mjs` shows every measure
finding a planted fault.
