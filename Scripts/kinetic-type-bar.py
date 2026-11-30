#!/usr/bin/env python3
"""Measures a type-led reel against the kinetic type bar
(task kinetic-type-that-hits-letters-words-and-lines-a).

Reads <folder>/kinetic-type-reel.json, written by Scripts/kinetic-type-reel.mjs,
and the exported <folder>/kinetic-type-reel.mp4. For each line it pulls the
frame a fifth of a second after the line lands and the frame a quarter second
before, and reports:

  cap     cap height as a share of the frame (the face's cap height, 0.7 of
          the type size for SF Pro and New York), bar 7%, hero 12%
  ink     the drawn letters' height in that frame, top of the tallest to the
          bottom of the lowest, as a share of the frame: proof it is drawn so
  before  how much of the line's ink is on screen a quarter second before its
          beat, against after: under 1 means it is still arriving, so it lands
          ON the beat rather than before it
  place   no more than two lines in a row in the same place
  pill    no plate behind any line: the backdrop round the letters stays dark

Pure Python, frames read as raw grey from ffmpeg: one 2 MB frame at a time.
Usage: python3 -I Scripts/kinetic-type-bar.py <folder>
"""

import json
import subprocess
import sys
from pathlib import Path

CAP = 0.7


def frame(video, seconds, width, height):
    raw = subprocess.run(
        ["ffmpeg", "-v", "error", "-ss", f"{seconds:.3f}", "-i", str(video), "-frames:v", "1",
         "-f", "rawvideo", "-pix_fmt", "gray", "-"],
        capture_output=True, check=True, timeout=60).stdout
    if len(raw) < width * height:
        return None
    return raw


def band(raw, width, top, bottom, threshold=70):
    """Ink rows and the count of inked pixels in rows top..bottom."""
    rows = []
    count = 0
    for y in range(max(0, top), min(bottom, len(raw) // width)):
        row = raw[y * width:(y + 1) * width]
        inked = sum(1 for v in row if v > threshold)
        if inked > 2:
            rows.append(y)
        count += inked
    return rows, count


def main():
    folder = Path(sys.argv[1] if len(sys.argv) > 1 else "/tmp/kinetic-type-reel")
    reel = json.loads((folder / "kinetic-type-reel.json").read_text())
    video = folder / "kinetic-type-reel.mp4"
    width, height = reel["width"], reel["height"]
    report = []
    places = []
    for line in reel["lines"]:
        count = line["text"].count("\n") + 1
        line_height = line["fontSize"] * 1.2 * count
        middle = height * line["y"]
        top = int(middle - line_height / 2 - line["fontSize"] * 0.3)
        bottom = int(middle + line_height / 2 + line["fontSize"] * 0.3)
        after = frame(video, line["land"] + 0.2, width, height)
        before = frame(video, max(0, line["land"] - 0.25), width, height)
        rows, ink_after = band(after, width, top, bottom) if after else ([], 0)
        _, ink_before = band(before, width, top, bottom) if before else ([], 0)
        drawn = (rows[-1] - rows[0] + 1) / height if rows else 0
        # A plate would light the band's corners; the backdrop keeps them dark.
        corner = 0
        if after:
            for y in (max(0, top + 2), min(height - 1, bottom - 2)):
                for x in (4, width - 5):
                    corner = max(corner, after[y * width + x])
        report.append({
            "text": line["text"].replace("\n", " / "), "style": line["style"], "unit": line["unit"],
            "place": line["place"], "land": line["land"],
            "cap": round(line["fontSize"] * CAP / height, 3), "ink": round(drawn, 3),
            "before": round(ink_before / ink_after, 2) if ink_after else None,
            "keyWord": line["keyWord"], "plate": corner > 40,
        })
        places.append(line["place"])
    run = 1
    longest = 1
    for a, b in zip(places, places[1:]):
        run = run + 1 if a == b else 1
        longest = max(longest, run)
    caps = [r["cap"] for r in report]
    print(f"{'line':<22} {'entrance':<22} {'place':<7} {'cap':>6} {'ink':>6} {'before':>7}  key  plate")
    for r in report:
        print(f"{r['text'][:22]:<22} {r['style'] + '/' + r['unit']:<22} {r['place']:<7} "
              f"{r['cap'] * 100:5.1f}% {r['ink'] * 100:5.1f}% {r['before'] if r['before'] is not None else '-':>7}  "
              f"{'yes' if r['keyWord'] else ' - '}  {'PLATE' if r['plate'] else 'none'}")
    entrances = {f"{r['style']}/{r['unit']}" for r in report}
    summary = {
        "lines": len(report),
        "smallestCap": min(caps), "largestCap": max(caps),
        "underSevenPercent": [r["text"] for r in report if r["cap"] < 0.07],
        "heroLinesAtTwelvePercent": sum(1 for c in caps if c >= 0.12),
        "mostLinesRunningInOnePlace": longest,
        "distinctEntrances": len(entrances),
        "linesOnAPlate": sum(1 for r in report if r["plate"]),
        "linesStillArrivingBeforeTheirBeat": sum(1 for r in report if r["before"] is not None and r["before"] < 0.98),
        "linesWithAKeyWordApart": sum(1 for r in report if r["keyWord"]),
    }
    print(json.dumps(summary, indent=1))
    (folder / "kinetic-type-bar.json").write_text(json.dumps({"lines": report, "summary": summary}, indent=1))


if __name__ == "__main__":
    main()
