#!/usr/bin/env python3
"""Draws the four reference drawings of a made-up coupe the blueprint walks
place (Scripts/playtest/fixtures/blueprints): side, top, front and back, line
art on white with a dimension line to set the real size from, at 371 pixels
a metre on purpose, so a walk has to set the size rather than land on it.

    python3 Scripts/make-blueprint-fixtures.py
"""
import math, os
from PIL import Image, ImageDraw, ImageFont

OUT = os.path.join(os.path.dirname(os.path.abspath(__file__)), "playtest", "fixtures", "blueprints")
PPM = 371.0          # pixels a metre
INK = (28, 40, 64)
SOFT = (120, 132, 156)
FONT = ImageFont.truetype("/System/Library/Fonts/Helvetica.ttc", 26)

def catmull(points, closed=True, steps=14):
    out = []
    n = len(points)
    rng = range(n) if closed else range(n - 1)
    for i in rng:
        p0 = points[(i - 1) % n] if closed or i > 0 else points[i]
        p1 = points[i]
        p2 = points[(i + 1) % n]
        p3 = points[(i + 2) % n] if closed or i + 2 < n else p2
        for s in range(steps):
            t = s / steps
            t2, t3 = t * t, t * t * t
            out.append(tuple(0.5 * ((2 * p1[k]) + (-p0[k] + p2[k]) * t + (2 * p0[k] - 5 * p1[k] + 4 * p2[k] - p3[k]) * t2
                                    + (-p0[k] + 3 * p1[k] - 3 * p2[k] + p3[k]) * t3) for k in range(2)))
    if not closed: out.append(points[-1])
    return out

class Sheet:
    def __init__(self, w, h, ox, oy):
        self.img = Image.new("RGB", (w, h), (252, 252, 250))
        self.d = ImageDraw.Draw(self.img)
        self.ox, self.oy = ox, oy   # pixel of the drawing's origin
    def px(self, p):
        return (self.ox + p[0] * PPM, self.oy - p[1] * PPM)
    def line(self, pts, w=4, c=INK, closed=False):
        q = [self.px(p) for p in pts]
        if closed: q.append(q[0])
        self.d.line(q, fill=c, width=w, joint="curve")
    def circle(self, c, r, w=4, col=INK):
        x, y = self.px(c)
        R = r * PPM
        self.d.ellipse([x - R, y - R, x + R, y + R], outline=col, width=w)
    def dimension(self, a, b, y, words):
        pa, pb = self.px((a, y)), self.px((b, y))
        self.d.line([pa, pb], fill=SOFT, width=2)
        for p in (pa, pb):
            self.d.line([(p[0], p[1] - 14), (p[0], p[1] + 14)], fill=SOFT, width=2)
        tw = self.d.textlength(words, font=FONT)
        self.d.text(((pa[0] + pb[0]) / 2 - tw / 2, pa[1] + 10), words, fill=SOFT, font=FONT)
    def save(self, name):
        self.img.save(os.path.join(OUT, name))

def side():
    s = Sheet(2000, 900, 1000, 700)
    body = [(2.18, 0.24), (2.22, 0.45), (2.12, 0.62), (1.6, 0.74), (0.8, 0.86), (0.2, 1.12), (-0.25, 1.24),
            (-0.75, 1.22), (-1.4, 1.03), (-1.95, 0.94), (-2.2, 0.8), (-2.2, 0.38), (-2.12, 0.24)]
    s.line(catmull(body, closed=False), w=5)
    # sills and arches
    for cx in (1.225, -1.225):
        arch = [(cx + 0.42 * math.cos(a), 0.33 + 0.42 * math.sin(a)) for a in [i * math.pi / 30 for i in range(31)]]
        s.line(arch, w=5)
        s.circle((cx, 0.33), 0.33, w=5)
        s.circle((cx, 0.33), 0.22, w=3)
        s.circle((cx, 0.33), 0.05, w=3)
    s.line([(1.645, 0.24), (2.18, 0.24)], w=5)
    s.line([(0.805, 0.3), (-0.805, 0.3)], w=5)
    s.line([(0.805, 0.3), (0.805, 0.33)], w=5)
    s.line([(-0.805, 0.3), (-0.805, 0.33)], w=5)
    s.line([(-1.645, 0.24), (-2.12, 0.24)], w=5)
    # glass and door
    s.line(catmull([(0.7, 0.9), (0.15, 1.12), (-0.3, 1.19), (-0.8, 1.15), (-1.3, 1.0), (-0.3, 0.92), (0.7, 0.9)], closed=False), w=3)
    s.line([(0.62, 0.88), (0.5, 0.36), (-0.75, 0.36), (-0.9, 0.96)], w=3, c=SOFT)
    s.line([(1.9, 0.6), (2.12, 0.58)], w=3)
    s.dimension(1.225, -1.225, -0.22, "wheelbase 2450")
    s.save("coupe-side.png")

def top():
    s = Sheet(2000, 1000, 1000, 500)
    half = [(2.22, 0.0), (2.18, 0.55), (1.95, 0.86), (1.3, 0.95), (0.4, 0.9), (-0.6, 0.92), (-1.3, 0.97), (-2.0, 0.88),
            (-2.2, 0.6)]
    outline = half + [(-2.24, 0.0)] + [(x, -y) for (x, y) in reversed(half[1:])]
    s.line(catmull(outline), w=5, closed=True)
    cabin = [(0.75, 0.0), (0.6, 0.62), (-0.3, 0.7), (-1.35, 0.6), (-1.5, 0.0), (-1.35, -0.6), (-0.3, -0.7), (0.6, -0.62)]
    s.line(catmull(cabin), w=3, closed=True)
    for cx in (1.225, -1.225):
        for side_ in (1, -1):
            y0 = side_ * 0.8
            s.line([(cx - 0.33, y0 - 0.12), (cx + 0.33, y0 - 0.12), (cx + 0.33, y0 + 0.12), (cx - 0.33, y0 + 0.12)], w=3, c=SOFT, closed=True)
    s.line([(1.6, 0.35), (2.05, 0.2)], w=3, c=SOFT)
    s.line([(1.6, -0.35), (2.05, -0.2)], w=3, c=SOFT)
    s.dimension(2.22, -2.24, -1.15, "length 4460")
    s.save("coupe-top.png")

def end(name, lamps):
    s = Sheet(1100, 800, 550, 640)
    half = [(0.0, 0.2), (0.82, 0.2), (0.95, 0.45), (0.93, 0.72), (0.75, 0.86), (0.6, 1.16), (0.3, 1.24), (0.0, 1.25)]
    outline = half + [(-x, y) for (x, y) in reversed(half[:-1])]
    s.line(catmull(outline[:-1], closed=True), w=5, closed=True)
    s.line([(-0.7, 0.86), (0.7, 0.86)], w=3)
    s.line(catmull([(0.62, 0.88), (0.5, 1.14), (0.0, 1.2), (-0.5, 1.14), (-0.62, 0.88)], closed=False), w=3)
    for side_ in (1, -1):
        s.line([(side_ * 0.68, 0.0), (side_ * 0.92, 0.0), (side_ * 0.92, 0.3), (side_ * 0.68, 0.3)], w=4, closed=True)
        lx = side_ * 0.66
        s.line([(lx - 0.16, lamps), (lx + 0.16, lamps), (lx + 0.14, lamps + 0.08), (lx - 0.14, lamps + 0.08)], w=3, closed=True)
    s.line([(-0.35, 0.3), (0.35, 0.3), (0.35, 0.45), (-0.35, 0.45)], w=3, c=SOFT, closed=True)
    s.dimension(0.95, -0.95, -0.25, "width 1900")
    s.save(name)

os.makedirs(OUT, exist_ok=True)
side(); top(); end("coupe-front.png", 0.6); end("coupe-back.png", 0.68)
print("wrote", sorted(os.listdir(OUT)))
