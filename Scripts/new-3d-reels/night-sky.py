# A night sky for a set to stand in, as an .hdr: deep blue, paler low down, a
# soft moon behind cloud on one side, and stars. Made here, by numbers alone.
#   uv run -q --with numpy --with scipy python night-sky.py out.hdr
import sys
import numpy as np
from scipy.ndimage import gaussian_filter
W, H = 4096, 2048
rng = np.random.default_rng(7)
v = (np.arange(H) + .5) / H; el = np.pi * (.5 - v)                     # up is the top row
u = (np.arange(W) + .5) / W * 2 * np.pi
E, A = np.meshgrid(el, u, indexing="ij")
up = np.clip(np.sin(E), 0, 1)[..., None]
zenith, low = np.array([.0035, .0065, .016]), np.array([.022, .042, .078])
sky = low * np.exp(-up * 5.5) + zenith
sky[E < 0] = np.array([.004, .008, .015])
# cloud: noise stretched level, wrapping round
def noise(sx, sy, s): return gaussian_filter(np.random.default_rng(s).standard_normal((H, W)), (sy, sx), mode=("nearest", "wrap"))
n = sum(noise(220 / 2**i, 44 / 2**i, i) / noise(220 / 2**i, 44 / 2**i, i).std() * .55**i for i in range(5))
cloud = np.clip((n - .1) * .55, 0, 1) * np.exp(-((E - .22) / .22) ** 2)
def ball(az, e0, w): return np.exp(-(np.arccos(np.clip(np.sin(E) * np.sin(e0) + np.cos(E) * np.cos(e0) * np.cos(A - az), -1, 1)) / w) ** 2)
AZ = float(sys.argv[2]) if len(sys.argv) > 2 else 1.2
glow = ball(AZ, .42, .42)
sky += cloud[..., None] * (np.array([.020, .030, .046]) + glow[..., None] * np.array([.20, .25, .33])) + glow[..., None] * np.array([.035, .048, .075])
sky += (ball(AZ, .50, .075) * 5.0)[..., None] * np.array([.80, .90, 1.0])  # the moon, through thin cloud
stars = np.zeros((H, W, 3))
for _ in range(5200):
    z = rng.uniform(.06, 1); a = rng.uniform(0, W); y = int((.5 - np.arcsin(z) / np.pi) * H); b = .05 * rng.pareto(1.7) + .04
    stars[y, int(a)] += min(b, 3.0) * np.array([1, .95 + .1 * rng.random(), .85 + .4 * rng.random()]) * 9
stars = gaussian_filter(stars, (.75, .75, 0)) * (1 - np.clip(cloud * 1.6, 0, 1))[..., None] * (1 - glow * .8)[..., None]
sky = (sky + stars).astype(np.float64)
m = np.maximum(sky.max(-1), 1e-9); f, e = np.frexp(m)
px = np.zeros((H, W, 4), np.uint8); px[..., :3] = np.clip(sky * (f * 256 / m)[..., None], 0, 255); px[..., 3] = e + 128
open(sys.argv[1], "wb").write(b"#?RADIANCE\nFORMAT=32-bit_rle_rgbe\n\n" + f"-Y {H} +X {W}\n".encode() + px.tobytes())
if len(sys.argv) > 3:  # the part of it behind the set, as a picture
    from PIL import Image
    w, h = 3840, 2160
    g = np.linspace(0, 1, h)[:, None, None]
    back = np.array([.0012, .0026, .0075]) * (1 - g) + np.array([.0090, .0190, .0380]) * g ** 2.2
    back = np.broadcast_to(back, (h, w, 3)).copy()
    x = np.linspace(0, 1, w)[None, :, None]; back *= 1.35 - .75 * x
    st = np.zeros((h, w, 3))
    for _ in range(5200):
        y, a = int(h * .80 * rng.random() ** 1.25), int(rng.integers(0, w)); b = min(.10 * rng.pareto(1.6) + .05, 2.2) * (1 - y / h)
        st[y, a] += b * np.array([.95, .97 + .05 * rng.random(), .9 + .35 * rng.random()]) * 5
    back += gaussian_filter(st, (.7, .7, 0))
    back = np.where(back <= .0031308, back * 12.92, 1.055 * np.clip(back, 1e-9, 1) ** (1 / 2.4) - .055) * 255
    Image.fromarray(np.clip(back + rng.random(back.shape) - .0, 0, 255).astype(np.uint8)).save(sys.argv[3])
