"""Reads the shape of the thing in a picture: which way its surface faces at
every pixel, and how near each pixel is.

Two published networks, run on MLX straight from their own weight files:

* Lotus normal G v1.1 (Apache 2.0): a Stable Diffusion 2 network that paints
  the way a surface faces, in one step. Fine shape.
* Depth Anything V2 Small (Apache 2.0): nearness. Broad shape.

Only what those two need is here, in plain functions over the weights.
"""

import math

import mlx.core as mx
import numpy as np

SIZE = 768        # the side of the square a picture is read at
NEAR_SIZE = 518   # and for nearness, the size that network was taught at

# What Lotus's own text reader makes of an empty prompt: two tokens. The reader
# is 680 MB and always answers this, so its answer is kept instead of it.
PROMPT = "empty-prompt.npy"


def _load(path, dtype):
    weights = {}
    for name, value in mx.load(path).items():
        if value.ndim == 4:
            value = value.transpose(0, 2, 3, 1)
        weights[name] = value.astype(dtype)
    return weights


class _Net:
    def __init__(self, path, dtype):
        self.w = _load(path, dtype)
        self.dtype = dtype
        mx.eval(self.w)

    def conv(self, name, x, stride=1, pad=1):
        y = mx.conv2d(x, self.w[name + ".weight"], stride=stride, padding=pad)
        bias = self.w.get(name + ".bias")
        return y if bias is None else y + bias

    def linear(self, name, x):
        y = x @ self.w[name + ".weight"].T
        bias = self.w.get(name + ".bias")
        return y if bias is None else y + bias

    def group(self, name, x, eps):
        n, h, w, c = x.shape
        g = x.reshape(n, h * w, 32, c // 32).transpose(0, 2, 1, 3).reshape(n, 32, -1).astype(mx.float32)
        g = (g - g.mean(-1, keepdims=True)) * mx.rsqrt(g.var(-1, keepdims=True) + eps)
        g = g.reshape(n, 32, h * w, c // 32).transpose(0, 2, 1, 3).reshape(n, h, w, c).astype(self.dtype)
        return g * self.w[name + ".weight"] + self.w[name + ".bias"]

    def layer(self, name, x, eps=1e-5):
        return mx.fast.layer_norm(x, self.w[name + ".weight"], self.w[name + ".bias"], eps)

    def attend(self, q, k, v, heads):
        def split(t):
            return t.reshape(t.shape[0], t.shape[1], heads, -1).transpose(0, 2, 1, 3)
        q, k, v = split(q), split(k), split(v)
        y = mx.fast.scaled_dot_product_attention(q, k, v, scale=q.shape[-1] ** -0.5)
        return y.transpose(0, 2, 1, 3).reshape(y.shape[0], y.shape[2], -1)

    def resnet(self, name, x, eps, time=None):
        y = self.conv(name + ".conv1", silu(self.group(name + ".norm1", x, eps)))
        if time is not None:
            y = y + self.linear(name + ".time_emb_proj", silu(time))[:, None, None]
        y = self.conv(name + ".conv2", silu(self.group(name + ".norm2", y, eps)))
        if name + ".conv_shortcut.weight" in self.w:
            x = self.conv(name + ".conv_shortcut", x, pad=0)
        return x + y


def silu(x):
    return x * mx.sigmoid(x)


def gelu(x):
    return x * 0.5 * (1 + mx.erf(x / math.sqrt(2)))


def double(x):
    return mx.repeat(mx.repeat(x, 2, axis=1), 2, axis=2)


class Pictures(_Net):
    """The picture coder: pixels to latents and back."""

    scale = 0.18215

    def attention(self, name, x):
        n, h, w, c = x.shape
        y = self.group(name + ".group_norm", x, 1e-6).reshape(n, h * w, c)
        y = self.attend(*[self.linear(f"{name}.to_{k}", y) for k in "qkv"], 1)
        return x + self.linear(name + ".to_out.0", y).reshape(n, h, w, c)

    def middle(self, name, x):
        x = self.resnet(name + ".resnets.0", x, 1e-6)
        return self.resnet(name + ".resnets.1", self.attention(name + ".attentions.0", x), 1e-6)

    def encode(self, x):
        x = self.conv("encoder.conv_in", x)
        for b in range(4):
            for r in range(2):
                x = self.resnet(f"encoder.down_blocks.{b}.resnets.{r}", x, 1e-6)
            if b < 3:
                x = mx.pad(x, [(0, 0), (0, 1), (0, 1), (0, 0)])
                x = self.conv(f"encoder.down_blocks.{b}.downsamplers.0.conv", x, stride=2, pad=0)
            mx.eval(x)
        x = self.middle("encoder.mid_block", x)
        x = self.conv("encoder.conv_out", silu(self.group("encoder.conv_norm_out", x, 1e-6)))
        return self.conv("quant_conv", x, pad=0)[..., :4] * self.scale

    def decode(self, z):
        x = self.conv("decoder.conv_in", self.conv("post_quant_conv", z / self.scale, pad=0))
        x = self.middle("decoder.mid_block", x)
        for b in range(4):
            for r in range(3):
                x = self.resnet(f"decoder.up_blocks.{b}.resnets.{r}", x, 1e-6)
            if b < 3:
                x = self.conv(f"decoder.up_blocks.{b}.upsamplers.0.conv", double(x))
            mx.eval(x)
        return self.conv("decoder.conv_out", silu(self.group("decoder.conv_norm_out", x, 1e-6)))


class Facing(_Net):
    """The network that paints the way the surface faces."""

    heads = [5, 10, 20, 20]

    def __init__(self, path, dtype, prompt):
        super().__init__(path, dtype)
        self.prompt = mx.array(prompt).astype(dtype)
        i = mx.arange(160) / 160
        a = 999 * mx.exp(-math.log(10000) * i)
        steps = mx.concatenate([mx.cos(a), mx.sin(a)])[None].astype(dtype)
        # Lotus's switch between "paint the picture" and "paint its shape".
        shape = mx.array([[math.sin(1), math.sin(0), math.cos(1), math.cos(0)]]).astype(dtype)
        self.time = self.two("time_embedding", steps) + self.two("class_embedding", shape)

    def two(self, name, x):
        return self.linear(name + ".linear_2", silu(self.linear(name + ".linear_1", x)))

    def transformer(self, name, x, heads):
        n, h, w, c = x.shape
        y = self.linear(name + ".proj_in", self.group(name + ".norm", x, 1e-6).reshape(n, h * w, c))
        t = name + ".transformer_blocks.0"
        for attention, norm, other in ((t + ".attn1", t + ".norm1", None), (t + ".attn2", t + ".norm2", self.prompt)):
            q = self.layer(norm, y)
            k = q if other is None else other
            a = self.attend(self.linear(attention + ".to_q", q), self.linear(attention + ".to_k", k),
                            self.linear(attention + ".to_v", k), heads)
            y = y + self.linear(attention + ".to_out.0", a)
        a, b = mx.split(self.linear(t + ".ff.net.0.proj", self.layer(t + ".norm3", y)), 2, axis=-1)
        y = y + self.linear(t + ".ff.net.2", a * gelu(b))
        return x + self.linear(name + ".proj_out", y).reshape(n, h, w, c)

    def __call__(self, x):
        x = self.conv("conv_in", x)
        kept = [x]
        for b in range(4):
            for r in range(2):
                x = self.resnet(f"down_blocks.{b}.resnets.{r}", x, 1e-5, self.time)
                if b < 3:
                    x = self.transformer(f"down_blocks.{b}.attentions.{r}", x, self.heads[b])
                kept.append(x)
            if b < 3:
                x = self.conv(f"down_blocks.{b}.downsamplers.0.conv", x, stride=2)
                kept.append(x)
            mx.eval(x)
        x = self.resnet("mid_block.resnets.0", x, 1e-5, self.time)
        x = self.transformer("mid_block.attentions.0", x, 20)
        x = self.resnet("mid_block.resnets.1", x, 1e-5, self.time)
        for b in range(4):
            for r in range(3):
                x = self.resnet(f"up_blocks.{b}.resnets.{r}", mx.concatenate([x, kept.pop()], axis=-1), 1e-5, self.time)
                if b > 0:
                    x = self.transformer(f"up_blocks.{b}.attentions.{r}", x, self.heads[3 - b])
            if b < 3:
                x = self.conv(f"up_blocks.{b}.upsamplers.0.conv", double(x))
            mx.eval(x)
        return self.conv("conv_out", silu(self.group("conv_norm_out", x, 1e-5)))


def _stretch(x, h, w):
    """Bilinear, corner on corner."""
    def lines(a, b):
        t = np.linspace(0, a - 1, b)
        i = np.minimum(t.astype(int), a - 2)
        m = np.zeros((b, a), np.float32)
        m[np.arange(b), i] = 1 - (t - i)
        m[np.arange(b), i + 1] = t - i
        return mx.array(m)
    x = mx.einsum("yh,nhwc->nywc", lines(x.shape[1], h), x)
    return mx.einsum("xw,nywc->nyxc", lines(x.shape[2], w), x)


class Nearness(_Net):
    """How near each pixel is, larger nearer."""

    def block(self, i, x):
        name = f"backbone.encoder.layer.{i}"
        y = self.layer(name + ".norm1", x, 1e-6)
        a = name + ".attention.attention."
        y = self.attend(self.linear(a + "query", y), self.linear(a + "key", y), self.linear(a + "value", y), 6)
        x = x + self.linear(name + ".attention.output.dense", y) * self.w[name + ".layer_scale1.lambda1"]
        y = self.linear(name + ".mlp.fc2", gelu(self.linear(name + ".mlp.fc1", self.layer(name + ".norm2", x, 1e-6))))
        return x + y * self.w[name + ".layer_scale2.lambda1"]

    def residual(self, name, x):
        y = self.conv(name + ".convolution1", mx.maximum(x, 0))
        return x + self.conv(name + ".convolution2", mx.maximum(y, 0))

    def __call__(self, x):
        n = NEAR_SIZE // 14
        x = self.conv("backbone.embeddings.patch_embeddings.projection", x, stride=14, pad=0).reshape(1, n * n, 384)
        x = mx.concatenate([self.w["backbone.embeddings.cls_token"], x], axis=1)
        x = x + self.w["backbone.embeddings.position_embeddings"]
        seen = []
        for i in range(12):
            x = self.block(i, x)
            if i in (2, 5, 8, 11):
                seen.append(self.layer("backbone.layernorm", x, 1e-6)[:, 1:].reshape(1, n, n, 384))
        parts = []
        for i, y in enumerate(seen):
            name = f"neck.reassemble_stage.layers.{i}"
            y = self.conv(name + ".projection", y, pad=0)
            if i < 2:
                # Kept as in, high, wide, out by the loader; wanted out, high, wide, in.
                kernel = self.w[name + ".resize.weight"].transpose(3, 1, 2, 0)
                y = mx.conv_transpose2d(y, kernel, stride=4 if i == 0 else 2) + self.w[name + ".resize.bias"]
            elif i == 3:
                y = self.conv(name + ".resize", y, stride=2)
            parts.append(self.conv(f"neck.convs.{i}", y))
        x = None
        for i in range(4):
            name = f"neck.fusion_stage.layers.{i}"
            part = parts[3 - i]
            x = part if x is None else x + self.residual(name + ".residual_layer1", part)
            x = self.residual(name + ".residual_layer2", x)
            side = parts[2 - i].shape[1] if i < 3 else x.shape[1] * 2
            x = self.conv(name + ".projection", _stretch(x, side, side), pad=0)
        x = _stretch(self.conv("head.conv1", x), NEAR_SIZE, NEAR_SIZE)
        x = mx.maximum(self.conv("head.conv2", x), 0)
        return mx.maximum(self.conv("head.conv3", x, pad=0), 0)[0, ..., 0]


class Reader:
    def __init__(self, folder, prompt):
        self.pictures = Pictures(folder + "/vae/diffusion_pytorch_model.safetensors", mx.float32)
        self.facing = Facing(folder + "/unet/diffusion_pytorch_model.safetensors", mx.float16, np.load(prompt))
        self.nearness = Nearness(folder + "/nearness/model.safetensors", mx.float32)
        self.grain = mx.random.normal((1, SIZE // 8, SIZE // 8, 4), key=mx.random.key(0))

    def normals(self, rgb):
        """`rgb`: SIZE by SIZE by 3, 0 to 1. Unit vectors: right, up, toward the eye."""
        z = self.pictures.encode(mx.array(rgb[None] * 2 - 1).astype(mx.float32))
        z = self.facing(mx.concatenate([z, self.grain], axis=-1).astype(mx.float16)).astype(mx.float32)
        n = np.array(self.pictures.decode(z)[0])
        n = n * np.array([-1, 1, 1], np.float32)
        return n / np.maximum(np.linalg.norm(n, axis=-1, keepdims=True), 1e-6)

    def near(self, rgb):
        """`rgb`: NEAR_SIZE by NEAR_SIZE by 3, 0 to 1."""
        x = (rgb - np.array([0.485, 0.456, 0.406])) / np.array([0.229, 0.224, 0.225])
        return np.array(self.nearness(mx.array(x[None].astype(np.float32))))
