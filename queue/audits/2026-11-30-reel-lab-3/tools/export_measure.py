"""Export one ad with its three takes and measure it. usage: export_measure.py <folder> <reveal> <cuts comma list>
Reads <folder>/docid, <folder>/music/picked.json ({A,B,C: take numbers}); keeps sound clips other than the music as laid."""
import sys, json, subprocess, os
F=sys.argv[1].rstrip("/")+"/"; reveal=float(sys.argv[2]); cuts=[float(x) for x in sys.argv[3].split(",")]
D=open(F+"docid").read().strip(); pick=json.load(open(F+"music/picked.json"))
def m(tool,a):
    a=dict(a); a["document"]=D
    r=subprocess.run(["node","Scripts/mcp-call.mjs",tool,json.dumps(a)],capture_output=True,text=True,cwd="/Users/dzearing/git/photonz")
    try: return json.loads(r.stdout)
    except Exception: print("ERR",tool,r.stdout[:300]); return {}
def music_clip():
    for t in m("read_document",{})["tracks"]:
        for c in t["clips"]:
            if c["name"].startswith("Music"): return c["layer"]
for n in "BCA":
    m("place_music",{"take":pick[n]}); m("set_sound",{"layer":music_clip(),"fadeInSeconds":0.2,"fadeOutSeconds":0,"volumeDB":0})
    print(n, m("export",{"format":"mp4","size":"1080p","path":F+f"ad-take{n}.mp4"}).get("seconds"), flush=True)
json.dump(m("read_document",{}),open(F+"doc.json","w"),indent=1)
V=os.path.expanduser("~/Library/Caches/photonz-sizzle-refs/venv/bin/python")
for n in "ABC": subprocess.run(["ffmpeg","-v","error","-y","-i",F+f"ad-take{n}.mp4","-vn","-ac","2","-ar","44100",F+f"take{n}.wav"],check=True)
b=subprocess.run(["python3","-I","/tmp/reellab3/tools/blink.py",F+"ad-takeA.mp4"]+[f"{c}:0" for c in cuts],capture_output=True,text=True).stdout.strip().splitlines()
print(b[-1])
r=subprocess.run([V,"-I","/tmp/reellab3/tools/music_rank.py","--reveal",str(reveal)]+[F+f"take{n}.wav" for n in "ABC"],capture_output=True,text=True)
open(F+"music/export-rank.jsonl","w").write(r.stdout); print(r.stderr.strip().splitlines()[-3:])
subprocess.run(["cp",F+"ad-takeA.mp4",F+"typebar/kinetic-type-reel.mp4"])
tl=json.load(open(F+"typebar_lines.json")) if os.path.exists(F+"typebar_lines.json") else None
if tl: json.dump(tl,open(F+"typebar/kinetic-type-reel.json","w"))
t=subprocess.run(["python3","-I","/tmp/reellab3/tools/kinetic-type-bar-light.py",F+"typebar"],capture_output=True,text=True).stdout
print(t.strip().splitlines()[-12:] if t else "no type bar")
L=float(json.load(open(F+"doc.json"))["durationSeconds"])
subprocess.run(["ffmpeg","-v","error","-y","-i",F+"ad-takeA.mp4","-vf",f"fps=24/{L},scale=320:-2,tile=6x4","-frames:v","1",F+"sheet.png"])
