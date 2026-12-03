"""What stems sound like, made to be heard: for each take of the stems set,
every stem alone, the stems added back, the drums dropped for eight bars
and brought back on the bar (by today's split and by the separated stems,
so the two can be compared blind), and a 30 s take stretched to 45 s by
playing a phrase again. Writes the WAVs, seams.json (how loud every join
is, against a hard cut of the same join) and round.json for
queue/bin/listen.mjs round.

    Scripts/music-model/stems.sh demo <set folder> [--model htdemucs] [--round "<name>"]

Every version of a take gets the same gain, the one that brings the take to
-14 LUFS, so a stem alone plays at the level it has in the mix.
"""
import argparse
import json
import os
import sys

import numpy as np

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import master  # noqa: E402
import stems as ST  # noqa: E402

DROP_BARS = 8


def drop_span(n_bars: int) -> tuple[int, int]:
    """Eight bars in the middle of the take, starting on a phrase line."""
    a = max(4, ((n_bars - DROP_BARS) // 2) // 4 * 4)
    return a, a + DROP_BARS


def main() -> None:
    ap = argparse.ArgumentParser()
    ap.add_argument("set")
    ap.add_argument("--model", default="htdemucs")
    ap.add_argument("--round", default="Stems: each part alone, drums dropped on the bar, a cue stretched")
    a = ap.parse_args()
    made = {m["id"]: m for m in json.load(open(os.path.join(a.set, "gen", "made.json")))}
    out_root = os.path.join(a.set, "demo")
    os.makedirs(out_root, exist_ok=True)
    pairs, seams = [], {}
    for g in sorted(made):
        take = ST.read_wav(os.path.join(a.set, "gen", g + ".wav"))
        seconds = len(take) / ST.SR
        gain = 10 ** ((-14.0 - master.integrated(take.T)) / 20.0)  # master reads (channels, samples)
        out = os.path.join(out_root, g)
        os.makedirs(out, exist_ok=True)

        def w(name, y):
            p = os.path.join(out, name + ".wav")
            ST.write_wav(p, y * gain, bits=16)
            return p

        raw = ST.read_stems(os.path.join(a.set, a.model, g))
        parts = ST.exact(take, raw)
        before = ST.median_split(take)
        bars, bar, phrase0 = ST.bars_of(take, made[g].get("bpm"))
        # Every move lands on the downbeat the drums really play, not the grid's line.
        bars = ST.snap_bars(parts["drums"], bars)
        first = phrase0
        n_bars = int((seconds - ST.bar_at(bars, bar, first)) / bar)
        lv = ST.stem_levels(take, parts)
        names = {k: ST.NAMES[k] for k in parts}
        label = g.replace("-", " ").capitalize()

        files = {"take": w("take", take), "added": w("added-back", ST.total(raw))}
        for k, x in parts.items():
            files[k] = w("solo-" + k, x)
        # Drums out for eight bars, back on the bar.
        d0, d1 = drop_span(n_bars)
        drop = [{"from": first + d0, "to": first + d1, "db": None}]
        files["drop-stems"] = w("drums-dropped-stems", ST.mix(parts, {"drums": drop}, bars, bar))
        files["drop-today"] = w("drums-dropped-today", ST.mix(before, {"drums": drop}, bars, bar))
        at = (round(ST.bar_at(bars, bar, first + d0), 2), round(ST.bar_at(bars, bar, first + d1), 2))

        # The stretch: a phrase of the body again, so 30 s plays about 45 s.
        stretch = None
        if seconds <= 31.0:
            plan = ST.stretch_plan(bars, bar, seconds, 45.0, phrase0)
            long_parts, joins, sources = ST.repeat_bars(parts, bars, bar, plan)
            y = ST.total(long_parts)
            files["stretch"] = w("stretched-45", y)
            keep = ST.XFADE_S
            ST.XFADE_S = 1.0 / ST.SR
            hard, _, _ = ST.repeat_bars({"all": take}, bars, bar, plan)
            ST.XFADE_S = keep
            seams[g] = {"plan": plan, "joinsS": [round(j / ST.SR, 3) for j in joins],
                        "crossfadeDb": ST.seam_db(y, joins, take, sources), "hardCutDb": ST.seam_db(hard["all"], joins, take, sources),
                        "seconds": round(len(y) / ST.SR, 2)}
            stretch = seams[g]
        seams.setdefault(g, {})["dropAtS"] = at
        seams[g]["levels"] = lv
        seams[g]["bars"] = {"first": first, "bar": round(bar, 4), "count": n_bars}

        loud = [k for k in parts if lv[k] > -30.0]
        quiet = [k for k in parts if k not in loud]
        solo_pairs = [loud[i:i + 2] for i in range(0, len(loud), 2)]
        for i, sp in enumerate(solo_pairs):
            if len(sp) == 1:
                sp = [sp[0], "take"]
            nm = lambda k: "the whole take" if k == "take" else f"{names[k]} alone"
            pairs.append({"id": f"{g}-solo{i + 1}", "kind": "hear", "label": f"{label}: {names[sp[0]]} and {'the take' if sp[1] == 'take' else names[sp[1]]}",
                          "says": f"A is {nm(sp[0])}, B is {nm(sp[1])}, at their level in the mix",
                          "sides": {sp[0]: files[sp[0]], sp[1]: files[sp[1]]}})
        pairs.append({"id": f"{g}-sum", "kind": "hear", "made": "two ways", "label": f"{label}: the stems added back",
                      "says": f"A is the take, B is its {len(parts)} stems added back together (they should sound the same)"
                              + (f"; {', '.join(names[k] for k in quiet)} near silent in this take" if quiet else ""),
                      "sides": {"take": files["take"], "stems": files["added"]}})
        pairs.append({"id": f"{g}-drop", "kind": "compare", "made": "two ways", "label": f"{label}: drums out for 8 bars",
                      "says": f"The drums drop out at {at[0]:.1f} s and come back on the bar at {at[1]:.1f} s. Which keeps the rest of the music whole?",
                      "sides": {"today": files["drop-today"], "stems": files["drop-stems"]}})
        if stretch:
            pairs.append({"id": f"{g}-stretch", "kind": "hear", "label": f"{label}: 30 s stretched to {stretch['seconds']:.0f} s",
                          "says": f"A is the 30 s take, B plays a phrase again to run {stretch['seconds']:.0f} s (joins at "
                                  + ", ".join(f"{j:.1f}" for j in stretch["joinsS"]) + " s). Can you hear the joins?",
                          "sides": {"take": files["take"], "stretched": files["stretch"]}})
        print(g, json.dumps(seams[g]))
    json.dump(seams, open(os.path.join(out_root, "seams.json"), "w"), indent=1)
    json.dump({"round": a.round, "says": "Each take split into stems (drums, bass, chords and pads, lead): each part alone, "
               "the parts added back, the drums dropped for 8 bars and brought back on the bar, and a 30 s take stretched to 45 s by repeating a phrase.",
               "pairs": pairs}, open(os.path.join(out_root, "round.json"), "w"), indent=1)
    print(f"{len(pairs)} pairs in {os.path.join(out_root, 'round.json')}")


if __name__ == "__main__":
    main()
