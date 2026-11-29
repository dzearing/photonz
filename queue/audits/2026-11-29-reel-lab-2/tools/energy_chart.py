import json, sys
import numpy as np, soundfile as sf, pyloudnorm as pyln
import matplotlib; matplotlib.use("Agg")
import matplotlib.pyplot as plt
B = "/tmp/reellab2"
names = {1: "2.1 Microsoft 365 Copilot", 2: "2.2 Microsoft Teams", 3: "2.3 OneDrive", 4: "2.4 Office", 5: "2.5 Outlook"}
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
for n in range(1, 6):
    m = json.load(open(f"{B}/{n}/measures.json"))
    reveal = float(get(m, "reveal_second", "revealSecond", "reveal") if not isinstance(get(m, "reveal_second", "revealSecond", "reveal"), dict) else get(m, "reveal")["t"])
    end = get(m, "end_card_start", "endCardStart")
    cuts = cuts_of(m)
    fig, ax = plt.subplots(figsize=(10, 3.2), dpi=110)
    curves = {}
    for t, col in (("A", "#0F6CBD"), ("B", "#C43E1C"), ("C", "#107C41")):
        c = short_term(f"{B}/{n}/export-take{t}.wav"); curves[t] = [round(float(v), 1) for v in c]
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
json.dump(summary, open(f"{B}/charts/energy.json", "w"))
print("ok")
