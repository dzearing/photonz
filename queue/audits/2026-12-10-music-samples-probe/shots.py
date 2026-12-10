import sys, numpy as np
sys.path.insert(0, '/Users/dzearing/git/photonz/Scripts/music-model')
import server, compose
m = server.load(); out = sys.argv[1]
P = {"kick": "TrackType: Sample, single punchy kick drum one shot, dry, studio quality",
     "snare": "TrackType: Sample, single crisp snare drum hit one shot, dry",
     "piano-c4": "TrackType: Sample, a single grand piano note C4 held and decaying, dry, studio recording",
     "pluck-a3": "TrackType: Sample, a single synth pluck note A3, clean, dry",
     "pad-cmaj": "TrackType: Sample, warm analog synth pad holding one C major chord, sustained, no rhythm",
     "riser": "TrackType: Sample, white noise riser sweep, cinematic"}
for k, p in P.items():
    for seed in (3, 5):
        y = compose._decode(m, compose._sample(m, p, 6.0, 8, seed), 6.0)
        compose.write_wav(f"{out}/shot-{k}-{seed}.wav", y)
print("ok")
