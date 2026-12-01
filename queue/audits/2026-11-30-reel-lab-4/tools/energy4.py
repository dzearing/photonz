import json, sys
import numpy as np, soundfile as sf, pyloudnorm as pyln
import matplotlib; matplotlib.use("Agg")
import matplotlib.pyplot as plt
B = "/tmp/reellab4"
names = {1: "4.1 Microsoft Edge", 2: "4.2 Microsoft Loop", 3: "4.3 Clipchamp", 4: "4.4 Microsoft Designer", 5: "4.5 Windows"}
def get(m, *ks):
    for k in ks:
        if k in m: return m[k]
def cuts_of(m):
    c = get(m, "cuts_document", "plannedCuts", "cuts_planned", "cutsPlanned", "cuts")
    if isinstance(c, dict): c = [v for vs in c.values() for v in (vs if isinstance(vs, list) else [vs])]
    out = []
    for x in c or []:
        if isinstance(x, (int, float)): out.append(float(x))
        elif isinstance(x, dict):
            for k in ("t", "at", "seconds", "start"):
                if k in x: out.append(float(x[k])); break
    return out
def short_term(path):
    y, sr = sf.read(path)
    meter = pyln.Meter(sr, block_size=0.4)
    out = []
    for t in range(int(len(y) / sr)):
        a, b = max(0, int((t - 2) * sr)), int((t + 1) * sr)  # 3 s window ending at t+1 (EBU short term)
        seg = y[a:b]
        try: v = meter.integrated_loudness(seg)
        except Exception: v = -70
        out.append(max(v, -50) if np.isfinite(v) else -50)
    return out
summary = {}
import os, subprocess
os.makedirs(f"{B}/charts", exist_ok=True)
for n in [int(a) for a in sys.argv[1:]] or range(1, 6):
    if not os.path.exists(f"{B}/{n}/measures.json"): continue
    for t in "ABC":
        w=f"{B}/{n}/export-take{t}.wav"
        if not os.path.exists(w) and os.path.exists(f"{B}/{n}/ad-take{t}.mp4"): subprocess.run(["/opt/homebrew/bin/ffmpeg","-v","error","-y","-i",f"{B}/{n}/ad-take{t}.mp4","-vn","-ac","2","-ar","44100",w])
    m = json.load(open(f"{B}/{n}/measures.json"))
    reveal = float(get(m, "reveal_second", "revealSecond", "reveal") if not isinstance(get(m, "reveal_second", "revealSecond", "reveal"), dict) else get(m, "reveal")["t"])
    end = get(m, "end_card_start", "endCardStart")
    cuts = cuts_of(m)
    fig, ax = plt.subplots(figsize=(10, 3.2), dpi=110)
    curves = {}
    for t, col in (("A", "#0F6CBD"), ("B", "#C43E1C"), ("C", "#107C41")):
        w=f"{B}/{n}/export-take{t}.wav"
        if not os.path.exists(w): continue
        c = short_term(w); curves[t] = [round(float(v), 1) for v in c]
        ax.plot(np.arange(len(c)) + 0.5, c, color=col, lw=2 if t == "A" else 1.2, label=f"take {t}" + (" (in the ad)" if t == "A" else ""))
    for c in cuts: ax.axvline(c, color="#999", lw=0.6, alpha=0.6)
    ax.axvline(reveal, color="#000", lw=1.8, ls="--", label=f"reveal {reveal:.2f} s")
    if end: ax.axvline(float(end), color="#666", lw=1.2, ls=":", label=f"end card {float(end):.2f} s")
    ax.set_xlim(0, float(get(m, "length", "lengthSeconds"))); ax.set_ylim(-45, -5)
    ax.set_xlabel("seconds (grey lines: cuts)"); ax.set_ylabel("short-term LUFS")
    ax.set_title(f"Ad {names[n]}: music loudness every second under the finished cut")
    ax.legend(loc="lower left", fontsize=7, ncol=5); fig.tight_layout()
    fig.savefig(f"{B}/charts/ad-{n}-energy.png"); plt.close(fig)
    summary[n] = {"reveal": reveal, "endCard": end, "cuts": cuts, "shortTermLufs": curves}
json.dump(summary, open(f"{B}/charts/energy.json", "w"), indent=0)
print("ok")
