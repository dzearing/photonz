"""Reads the shape in pictures for Photonz, behind a loopback port.

Photonz runs it (`ShapeReader`): Settings installs its Python and weights, and
Photonz starts it with PHOTONZ_SHAPE_PORT and PHOTONZ_SHAPE_MODEL set when a
picture is to be read.

POST /read  body: a picture 768 by 768, red, green and blue, a byte each
  -> which way each pixel faces (right, up, toward the eye) and then how near
     each is, 32-bit floats, 768 by 768 by 3 and 768 by 768
GET /health -> {"ready": true}
"""
import json
import os
import sys
from http.server import BaseHTTPRequestHandler, HTTPServer

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import mlx.core as mx  # noqa: E402
import numpy as np  # noqa: E402
from PIL import Image  # noqa: E402

import shape  # noqa: E402

PORT = int(os.environ["PHOTONZ_SHAPE_PORT"])
MODEL = os.environ["PHOTONZ_SHAPE_MODEL"]
# Work space kept between pictures: enough that the next one is quick, no more.
mx.set_cache_limit(2_000_000_000)
reader = shape.Reader(MODEL, os.path.join(HERE, "empty-prompt.npy"))


def read(body):
    side = shape.SIZE
    rgb = np.frombuffer(body, np.uint8).reshape(side, side, 3)
    facing = reader.normals(rgb.astype(np.float32) / 255).astype(np.float32)
    small = Image.fromarray(rgb).resize((shape.NEAR_SIZE, shape.NEAR_SIZE), Image.BICUBIC)
    near = reader.near(np.asarray(small, np.float32) / 255)
    near = np.asarray(Image.fromarray(near.astype(np.float32)).resize((side, side), Image.BICUBIC), np.float32)
    return facing.tobytes() + near.tobytes()


class Handler(BaseHTTPRequestHandler):
    def answer(self, code, kind, body):
        self.send_response(code)
        self.send_header("Content-Type", kind)
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def do_GET(self):
        self.answer(200, "application/json", json.dumps({"ready": True}).encode())

    def do_POST(self):
        body = self.rfile.read(int(self.headers.get("Content-Length", 0)))
        if self.path != "/read" or len(body) != shape.SIZE * shape.SIZE * 3:
            self.answer(400, "application/json", json.dumps({"error": f"a picture is {shape.SIZE} by {shape.SIZE}, 3 bytes a pixel"}).encode())
            return
        try:
            self.answer(200, "application/octet-stream", read(body))
        except Exception as error:  # said to the app, which says it to the person
            self.answer(500, "application/json", json.dumps({"error": str(error)}).encode())

    def log_message(self, *_):
        pass


HTTPServer(("127.0.0.1", PORT), Handler).serve_forever()
