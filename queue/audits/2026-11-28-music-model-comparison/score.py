"""Score generated tracks: CLAP prompt fit, CLAP likeness to two reference
launch-film soundtracks, and the shape measures the sizzle board uses."""
import json, os, sys, glob
import numpy as np, librosa, torch
from transformers import ClapModel, ClapProcessor
B = os.path.expanduser("~/Library/Caches/photonz-music-eval")
prompts = {p["id"]: p["caption"] for p in json.load(open(B + "/scripts/prompts.json"))}
proc = ClapProcessor.from_pretrained(B + "/clap-general"); model = ClapModel.from_pretrained(B + "/clap-general").eval()
def audio_emb(y):
    wins = [y[i:i + 48000 * 10] for i in range(0, max(1, len(y) - 48000 * 5), 48000 * 10)]
    wins = [w for w in wins if len(w) > 48000 * 3]
    with torch.no_grad():
        inp = proc(audio=wins, sampling_rate=48000, return_tensors="pt")
        e = model.get_audio_features(**inp)
    e = torch.nn.functional.normalize(e, dim=-1).mean(0)
    return torch.nn.functional.normalize(e, dim=0)
def text_emb(t):
    with torch.no_grad():
        e = model.get_text_features(**proc(text=[t], return_tensors="pt", padding=True))
    return torch.nn.functional.normalize(e, dim=-1)[0]
refs = {os.path.basename(f)[:-4]: audio_emb(librosa.load(f, sr=48000, mono=True)[0]) for f in sorted(glob.glob(B + "/refs/*.wav"))}
temb = {k: text_emb(v) for k, v in prompts.items()}
def shape(y, sr):
    hop = int(sr * 0.25); rms = librosa.feature.rms(y=y, frame_length=hop * 2, hop_length=hop)[0]
    db = 20 * np.log10(np.maximum(rms, 1e-5)); n4 = 16
    win = np.convolve(db, np.ones(n4) / n4, mode="valid") if len(db) > n4 else db
    loud_i = int(np.argmax(win)); loudest = float(win[loud_i]); first = float(win[0])
    jumps = [float(np.mean(db[i:i + 4]) - np.mean(db[max(0, i - 16):i])) for i in range(16, len(db) - 4)]
    tempo, beats = librosa.beat.beat_track(y=y, sr=sr)
    oenv = librosa.onset.onset_strength(y=y, sr=sr)
    pulse = float(np.max(librosa.autocorrelate(oenv - oenv.mean())[10:200]) / (np.sum((oenv - oenv.mean()) ** 2) + 1e-9))
    tail = 20 * np.log10(np.sqrt(np.mean(y[-int(sr * 0.1):] ** 2)) + 1e-5)
    return {"tempo": round(float(np.atleast_1d(tempo)[0]), 1), "pulse": round(pulse, 2),
            "build_db": round(loudest - first, 1), "loudest_at": round(loud_i * 0.25, 1),
            "max_jump_db": round(max(jumps) if jumps else 0, 1),
            "tail_vs_loudest_db": round(float(tail - loudest), 1),
            "cut_off": bool(tail - loudest > -12),
            "clip_share": round(float(np.mean(np.abs(y) > 0.99)), 4)}
rows = []
for d in sys.argv[1:]:
    for f in sorted(glob.glob(f"{B}/out/{d}/*-[0-9]*.wav")):
        name = os.path.basename(f)[:-4]; pid = name.rsplit("-", 1)[0]
        y, sr = librosa.load(f, sr=48000, mono=True); e = audio_emb(y)
        fits = {k: float(e @ v) for k, v in temb.items()}
        r = {"set": d, "take": name, "prompt_fit": round(fits[pid], 3), "mood_rank": 1 + sorted(fits.values(), reverse=True).index(fits[pid])}
        r.update({f"like_{k}": round(float(e @ v), 3) for k, v in refs.items()})
        r.update(shape(y, sr)); rows.append(r); print(json.dumps(r), flush=True)
for k, v in refs.items():
    y, sr = librosa.load(f"{B}/refs/{k}.wav", sr=48000, mono=True)
    print("REF", k, json.dumps(shape(y, sr)), "self_text_fit_epic", round(float(v @ temb["epic"]), 3))
json.dump(rows, open(f"{B}/out/scores-{'-'.join(sys.argv[1:])}.json", "w"), indent=1)
