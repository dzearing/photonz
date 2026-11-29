import sys, os, json, time
sys.path.insert(0, "/Users/dzearing/git/photonz/Scripts/music-model")
import compose
from mlx_audio.music import load
B = os.path.expanduser("~/Library/Caches/photonz-music-eval")
name = os.environ.get("SA_MODEL", "medium"); K = int(os.environ.get("TAKES", "4"))
m = load(B + "/sa3/" + name)
prompts = json.load(open(B + "/scripts/prompts.json"))
out = B + f"/out/fit-{name}-k{K}"; os.makedirs(out, exist_ok=True)
cases = [(p, 30, 20.0) for p in prompts] + [(p, 60, 40.0) for p in prompts[:4]]
res = []
for i, (p, secs, peak) in enumerate(cases):
    t0 = time.time(); ts = compose.compose(m, p["caption"], secs, 120, peak, seed=100 + 31 * i, takes=K); g = time.time() - t0
    t = ts[0]; compose.write_wav(f"{out}/{p['id']}-{secs}.wav", t.pop("audio")); t["beats"] = len(t["beats"])
    t.update(id=p["id"], seconds=secs, gen=round(g, 1), all=[(x["jump"], x["ends"], x["realEnding"], x["mixedDb"], x["told"]) for x in ts]); res.append(t); print(json.dumps(t), flush=True)
print(name, "K", K, "ends within a beat:", sum(r["endsWithinBeat"] for r in res), "/", len(res), " jump>=3:", sum((r["jump"] or 0) >= 3 for r in res), "/", len(res), "both:", sum(r["endsWithinBeat"] and (r["jump"] or 0) >= 3 for r in res))
