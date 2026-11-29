import json, os, sys, time
ROOT = os.path.expanduser("~/Library/Caches/photonz-music-eval/ace")
sys.path.insert(0, ROOT)
from acestep.handler import AceStepHandler
from acestep.llm_inference import LLMHandler
from acestep.inference import GenerationParams, GenerationConfig, generate_music
prompts = json.load(open(os.path.expanduser("~/Library/Caches/photonz-music-eval/scripts/prompts.json")))
only = sys.argv[1].split(",") if len(sys.argv) > 1 and sys.argv[1] else None
durations = [int(x) for x in sys.argv[2].split(",")] if len(sys.argv) > 2 else [30, 60]
use_lm = os.environ.get("ACE_LM", "1") == "1"
lyrics = os.environ.get("ACE_LYRICS", "[Instrumental]")
tag = os.environ.get("ACE_TAG", "ace")
out = os.path.expanduser(f"~/Library/Caches/photonz-music-eval/out/{tag}")
os.makedirs(out, exist_ok=True)
import mlx.core as mx, torch
if os.environ.get("ACE_MLX_CACHE"): mx.set_cache_limit(int(float(os.environ["ACE_MLX_CACHE"])*1e9))
def mem():
    return f"mlx_active={mx.get_active_memory()/1e9:.1f} mlx_peak={mx.get_peak_memory()/1e9:.1f} mlx_cache={mx.get_cache_memory()/1e9:.1f} mps={torch.mps.driver_allocated_memory()/1e9:.1f}"
t0 = time.time()
dit = AceStepHandler()
msg, ok = dit.initialize_service(project_root=ROOT, config_path="acestep-v15-turbo", device="auto", offload_to_cpu=False)
print("DIT", ok, msg[:300], flush=True)
llm = None
if use_lm:
    llm = LLMHandler()
    msg, ok = llm.initialize(checkpoint_dir=os.path.join(ROOT, "checkpoints"), lm_model_path="acestep-5Hz-lm-1.7B", backend="mlx", device="auto", offload_to_cpu=False, dtype=None)
    print("LLM", ok, msg[:300], flush=True)
load = time.time() - t0
print(f"LOAD {load:.1f}s", mem(), flush=True)
rows = []
for p in prompts:
    if only and p["id"] not in only: continue
    for d in durations:
        params = GenerationParams(task_type="text2music", thinking=use_lm, caption=p["caption"], lyrics=lyrics, instrumental=True, bpm=int(os.environ.get("ACE_BPM", "120")), duration=d, inference_steps=8, guidance_scale=1.0, seed=int(os.environ.get("ACE_SEED", "7")))
        cfg = GenerationConfig(batch_size=1, audio_format="wav")
        t = time.time()
        r = generate_music(dit, llm, params, cfg, save_dir=out)
        g = time.time() - t
        path = r.audios[0]["path"] if r.success else None
        if path:
            dst = os.path.join(out, f"{p['id']}-{d}.wav"); os.replace(path, dst); path = dst
        row = {"id": p["id"], "duration": d, "seconds": round(g, 1), "ok": r.success, "error": r.error, "path": path, "bytes": os.path.getsize(path) if path else 0}
        print("ROW", json.dumps(row), mem(), flush=True)
        rows.append(row)
json.dump({"load": load, "rows": rows}, open(os.path.join(out, "results.json"), "w"), indent=1)
