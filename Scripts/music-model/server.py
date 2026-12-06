"""A music model on this Mac that scores an edit, behind a loopback port.

Photonz runs it (docs/design/music-model.md): Settings installs its Python and
weights, and Photonz starts it with PHOTONZ_MUSIC_PORT and PHOTONZ_MUSIC_MODEL
set, the first time music is asked for, and lets it go when idle.

POST /compose {"prompt": "...", "seconds": 30, "bpm": 120, "peak": 20, "takes": 3, "seed": 1}
  -> {"takes": [{"path": "/tmp/....wav", "seed": 1, "told": 31.6, "peak": 20.0,
                 "jump": 3.9, "mixedDb": 1.6, "ends": 29.95, "realEnding": true,
                 "endsWithinBeat": true, "bpm": 120, "beats": [0.25, ...]}, ...],
      "seconds": 12.4}
  Each take also carries "stems": {"drums": "/tmp/...-drums.wav", "bass": ..., "chords": ...,
  "lead": ...} when the separation is installed (split.py): its parts, adding
  back to it to the sample; a part too quiet for a lane is in the chords.
POST /cancel -> {"cancelled": true}   (the take being made stops at its next step)
GET /health -> {"model": "...", "ready": true}

The music comes from Stable Audio 3 (Stability AI Community License, through
mlx-audio, MIT). Powered by Stability AI. What it makes is shaped by
compose.py, which knows nothing about any particular kind of music.
"""
from __future__ import annotations

import json
import os
import sys
import tempfile
import threading
import time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import compose  # noqa: E402
import split  # noqa: E402

MODEL = os.environ.get("PHOTONZ_MUSIC_MODEL", "")
# The separation's weights (split.py), when Settings downloaded them.
STEMS = os.environ.get("PHOTONZ_STEMS_MODEL", "")
PORT = int(os.environ.get("PHOTONZ_MUSIC_PORT", "19800"))
# Where the server says how far through it is ("take 2/3"), one line,
# overwritten: the app reads it while it waits, to show progress and time left.
PROGRESS = os.environ.get("PHOTONZ_MUSIC_PROGRESS")
OUT = os.environ.get("PHOTONZ_MUSIC_OUT") or tempfile.mkdtemp(prefix="photonz-music-")

model = None
making = threading.Lock()
cancelled = threading.Event()


def say(line: str) -> None:
    if not PROGRESS:
        return
    try:
        with open(PROGRESS, "w") as out:
            out.write(line)
    except OSError:
        pass


def load():
    global model
    if model is None:
        import mlx.core as mx
        from mlx_audio.music import load as load_music
        # Keep MLX's spare buffers small: the app's memory budget counts them.
        mx.set_cache_limit(512 * 1024 * 1024)
        model = load_music(MODEL)
    return model


def make(request: dict) -> dict:
    started = time.time()
    seconds = float(request["seconds"])
    bpm = request.get("bpm")
    bpm = float(bpm) if bpm else None
    peak = request.get("peak")
    peak = float(peak) if peak is not None else None
    takes = int(request.get("takes", 3))
    seed = int(request.get("seed", 1))
    cancelled.clear()
    # The separation, held for this request only: each take's plan is played
    # on its stems (compose.shaped), and the finished takes are split again
    # below for the timeline. A soundscape is sound, not parts to split.
    # A preview in the Genre picker asks for none ("stems": false).
    splitter = split.Splitter(STEMS) if split.available(STEMS) and request.get("stems") is not False \
        and compose.produce.kind_of(str(request["prompt"])) != "soundscape" else None
    with making:
        m = load()
        try:
            found = compose.compose(m, str(request["prompt"]), seconds, bpm, peak, seed, takes,
                                    stop=cancelled.is_set,
                                    progress=lambda i, n: say(f"take {i + 1}/{n}"), split=splitter)
        except BaseException:
            if splitter is not None:
                splitter.close()
            raise
        import mlx.core as mx
        mx.clear_cache()
    stamp = time.strftime("%Y%m%d-%H%M%S")
    out = []
    audio = []
    for i, t in enumerate(found):
        path = os.path.join(OUT, f"music-{stamp}-{i + 1}.wav")
        y = t.pop("audio")
        compose.write_wav(path, y)
        audio.append(y)
        out.append({"path": path, "bpm": bpm, **t})
    # Each take's parts beside it, the separation loaded only for this.
    # A soundscape is sound, not parts to split (compose_loop).
    if splitter is not None and not all(t.get("loops") for t in out):
        say("stems")
        for take, y in zip(out, audio):
            if cancelled.is_set():
                break
            try:
                split_from = time.time()
                stems = splitter(y)
                take["stems"] = split.write_stems(y, stems, take["path"][:-4])
                take["stemsSeconds"] = round(time.time() - split_from, 2)
            except Exception as error:  # the take still lands, as one piece
                take["stemsError"] = str(error)
    if splitter is not None:
        splitter.close()
    say("done")
    return {"takes": out, "seconds": round(time.time() - started, 1)}


class Handler(BaseHTTPRequestHandler):
    def log_message(self, *args):
        pass

    def send(self, code: int, body: dict) -> None:
        data = json.dumps(body).encode()
        self.send_response(code)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(data)))
        self.end_headers()
        self.wfile.write(data)

    def do_GET(self):
        if self.path == "/health":
            self.send(200, {"model": os.path.basename(MODEL), "ready": True})
        else:
            self.send(404, {"error": "not found"})

    def do_POST(self):
        if self.path == "/cancel":
            cancelled.set()
            self.send(200, {"cancelled": True})
            return
        if self.path != "/compose":
            self.send(404, {"error": "not found"})
            return
        try:
            length = int(self.headers.get("Content-Length", "0"))
            request = json.loads(self.rfile.read(length) or b"{}")
            self.send(200, make(request))
        except InterruptedError:
            say("cancelled")
            self.send(409, {"error": "cancelled"})
        except Exception as error:  # the app shows one line; the server keeps running
            self.send(500, {"error": str(error)})


if __name__ == "__main__":
    ThreadingHTTPServer(("127.0.0.1", PORT), Handler).serve_forever()
