#!/usr/bin/env python3
"""How a reel's camera flows: its cuts, its shots and how smoothly the
picture moves from frame to frame, read off the export itself. For the
one-take task (`a-reel-that-flies-one-seamless-path-through-a-3d`), whose
user note (2026-12-12) was "it does not move through space from first to
last in one seemless path. I see box. Then immediate transition to another
box."

Every frame is read small (160 wide, luma) through ffmpeg. Plain Python, no
numpy on this Mac.

  python3 Scripts/reel-flow.py <reel.mp4> [--width 160] [--json out.json]

Per frame pair:
  diff    the mean absolute difference of luma, 0 to 255.
  shift   the picture's global move in pixels at that width, (dx, dy): the
          shift that best lines up the two frames' column and row profiles
          (a pan or a tilt moves them; a push in mostly does not).
A CUT is a pair whose diff is over 10 and over three times the median of
the pairs round it (seven each side), with a fifth of the frame or more
changed by over 20: the picture changed all at once and all over. A cut
spread over two or three frames counts once.
Per film:
  cuts        how many, and when.
  longest     the longest stretch without a cut, in seconds.
  steps       pairs, away from a cut, where the picture's move changes by
              more than 2.5 px (at 160 wide) from one frame to the next: a
              jolt in speed or direction. A flight that only eases has none
              or a few; the bar for a one take is at most 3 in 30 s.
  jerk        the largest such change, in px.
  blankSeconds  how long the picture has nothing in it to line up (both
              profiles flat, under 0.5 levels): such frames are left out of
              the steps, since their shift is a guess, and a long blank is
              a lull worth seeing in the film itself.
"""
import json, subprocess, sys


def frames(path, width):
    probe = subprocess.run(["ffprobe", "-v", "error", "-select_streams", "v:0", "-show_entries",
                            "stream=width,height,r_frame_rate", "-of", "json", path],
                           capture_output=True, text=True, check=True)
    stream = json.loads(probe.stdout)["streams"][0]
    num, den = stream["r_frame_rate"].split("/")
    fps = float(num) / float(den)
    height = int(round(width * stream["height"] / stream["width"] / 2)) * 2
    raw = subprocess.run(["ffmpeg", "-v", "error", "-i", path, "-vf", f"scale={width}:{height}:flags=area",
                          "-pix_fmt", "gray", "-f", "rawvideo", "-"], capture_output=True, check=True).stdout
    size = width * height
    return fps, width, height, [raw[i:i + size] for i in range(0, len(raw) - size + 1, size)]


def profiles(frame, width, height):
    cols = [0.0] * width
    rows = [0.0] * height
    for y in range(height):
        row = frame[y * width:(y + 1) * width]
        rows[y] = sum(row) / width
        for x in range(width):
            cols[x] += row[x]
    return [c / height for c in cols], rows


def best_shift(a, b, reach):
    """The shift s (b[i] ~ a[i - s]) that best lines up profile b with a."""
    best, best_cost = 0, None
    n = len(a)
    ma, mb = sum(a) / n, sum(b) / n
    for s in range(-reach, reach + 1):
        lo, hi = max(0, s), min(n, n + s)
        if hi - lo < n // 2:
            continue
        cost = sum(abs((b[i] - mb) - (a[i - s] - ma)) for i in range(lo, hi)) / (hi - lo)
        if best_cost is None or cost < best_cost:
            best, best_cost = s, cost
    # Sub-pixel: a parabola through the best and its neighbours.
    def cost_at(s):
        lo, hi = max(0, s), min(n, n + s)
        return sum(abs((b[i] - mb) - (a[i - s] - ma)) for i in range(lo, hi)) / max(1, hi - lo)
    if -reach < best < reach:
        c0, c1, c2 = cost_at(best - 1), cost_at(best), cost_at(best + 1)
        denom = c0 - 2 * c1 + c2
        if denom > 1e-9:
            return best + 0.5 * (c0 - c2) / denom
    return float(best)


def main():
    args = sys.argv[1:]
    if not args:
        print(__doc__)
        sys.exit(1)
    width = int(args[args.index("--width") + 1]) if "--width" in args else 160
    out = args[args.index("--json") + 1] if "--json" in args else None
    path = [a for i, a in enumerate(args) if not a.startswith("--") and (i == 0 or args[i - 1] not in ("--width", "--json"))][0]
    fps, w, h, all_frames = frames(path, width)
    profs = [profiles(f, w, h) for f in all_frames]

    def spread(p):
        m = sum(p) / len(p)
        return (sum((x - m) ** 2 for x in p) / len(p)) ** 0.5
    # A frame with nothing to line up (the sky between two stops of a flight,
    # a fade through black) gives the shift a guess, not a reading: such pairs
    # are left out of the jolts and counted as blank instead.
    blank = [min(spread(c), spread(r)) < 0.5 for c, r in profs]
    diffs, broad, shifts = [], [], []
    for i in range(1, len(all_frames)):
        a, b = all_frames[i - 1], all_frames[i]
        changed = [abs(a[k] - b[k]) for k in range(0, len(a))]
        diffs.append(sum(changed) / len(a))
        broad.append(sum(1 for c in changed if c > 20) / len(a))
        dx = best_shift(profs[i - 1][0], profs[i][0], 16)
        dy = best_shift(profs[i - 1][1], profs[i][1], 9)
        shifts.append((dx, dy))
    cuts = []
    for i, d in enumerate(diffs):
        around = sorted(diffs[max(0, i - 7):i] + diffs[i + 1:i + 8])
        median = around[len(around) // 2] if around else 0
        # The picture changed all at once and all over (a pane waking is a
        # bright change in one place, not a cut); a cut drawn over two or
        # three frames is one cut.
        if d > 10 and d > 3 * max(median, 1) and broad[i] > 0.2:
            if cuts and i - cuts[-1] <= 3:
                continue
            cuts.append(i)
    # Shots between cuts (a cut at pair i lands on frame i + 1).
    edges = [0] + [c + 1 for c in cuts] + [len(all_frames)]
    shots = [(edges[k + 1] - edges[k]) / fps for k in range(len(edges) - 1)]
    near_cut = set()
    for c in cuts:
        near_cut.update(range(c - 1, c + 5))
    steps, jerk, jerks, step_at = 0, 0.0, [], []
    for i in range(1, len(shifts)):
        if i in near_cut or i - 1 in near_cut:
            continue
        if blank[i - 1] or blank[i] or blank[i + 1]:
            continue
        change = ((shifts[i][0] - shifts[i - 1][0]) ** 2 + (shifts[i][1] - shifts[i - 1][1]) ** 2) ** 0.5
        jerks.append(change)
        if change > 2.5:
            steps += 1
            step_at.append(round((i + 1) / fps, 2))
            jerk = max(jerk, change)
    jerks.sort()
    seconds = len(all_frames) / fps
    result = {
        "film": path, "seconds": round(seconds, 2), "fps": fps, "width": w,
        "cuts": len(cuts), "cutsPer30s": round(len(cuts) * 30 / max(seconds, 1e-9), 1),
        "cutAt": [round((c + 1) / fps, 2) for c in cuts],
        "longestShot": round(max(shots), 2), "shots": [round(s, 2) for s in shots],
        "steps": steps, "stepAt": step_at,
        "blankSeconds": round(sum(blank) / fps, 2), "jerk": round(max(jerks) if jerks else 0, 2),
        "jerkP99": round(jerks[int(len(jerks) * 0.99)] if jerks else 0, 2),
        "meanMove": round(sum((dx * dx + dy * dy) ** 0.5 for dx, dy in shifts) / max(1, len(shifts)), 2),
    }
    print(json.dumps(result, indent=1))
    if out:
        with open(out, "w") as f:
            json.dump(result, f, indent=1)


if __name__ == "__main__":
    main()
