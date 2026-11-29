import json, os, sys, time
import numpy as np, soundfile as sf, mlx.core as mx
from mlx_audio.music import load
B = os.path.expanduser("~/Library/Caches/photonz-music-eval")
prompts = json.load(open(B + "/scripts/prompts.json"))
only = sys.argv[1].split(",") if len(sys.argv) > 1 and sys.argv[1] else None
durations = [int(x) for x in sys.argv[2].split(",")] if len(sys.argv) > 2 else [30, 60]
tag = os.environ.get("SA_TAG", "sa3")
out = f"{B}/out/{tag}"; os.makedirs(out, exist_ok=True)
def mem(): return f"mlx_active={mx.get_active_memory()/1e9:.1f} mlx_peak={mx.get_peak_memory()/1e9:.1f} mlx_cache={mx.get_cache_memory()/1e9:.1f}"
if os.environ.get("SA_CACHE"): mx.set_cache_limit(int(float(os.environ["SA_CACHE"])*1e9))
t0 = time.time(); model = load(B + "/sa3/" + os.environ.get("SA_MODEL", "medium")); load_s = time.time() - t0
print(f"LOAD {load_s:.1f}s", mem(), flush=True)
rows = []
for p in prompts:
    if only and p["id"] not in only: continue
    for d in durations:
        t = time.time()
        res = list(model.generate(text=p["caption"] + ", 120 BPM", duration=d, steps=8, seed=int(os.environ.get("SA_SEED", "7"))))[-1]
        g = time.time() - t
        a = np.asarray(res.audio)
        path = f"{out}/{p['id']}-{d}.wav"; sf.write(path, a, res.sample_rate, subtype="PCM_16")
        row = {"id": p["id"], "duration": d, "seconds": round(g, 1), "path": path, "bytes": os.path.getsize(path), "shape": list(a.shape), "sr": res.sample_rate}
        print("ROW", json.dumps(row), mem(), flush=True); rows.append(row)
json.dump({"load": load_s, "rows": rows}, open(f"{out}/results.json", "w"), indent=1)
