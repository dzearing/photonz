# Demucs (stems)

Photonz splits every take it makes into stems with Demucs (htdemucs, Meta):
in the app through Scripts/music-model/split.py and demucs-mlx 1.6.1 (MIT,
Copyright (c) 2026 ssmall256, https://github.com/ssmall256/demucs-mlx), its MLX
port, with the weights it publishes at https://huggingface.co/ssmall256/demucs-mlx
(converted from Meta's, byte for byte); in studies through
Scripts/music-model/separate.py and Demucs itself, run by stems.sh. Demucs's
code and released pretrained weights are under the MIT License below, copied
from the demucs 4.0.1 package (dist-info/licenses/LICENSE); demucs-mlx carries
the same licence with its own copyright line added, and so do mlx-audio-io and
mlx-spectro, which it reads and transforms sound with. Source:
https://github.com/facebookresearch/demucs

```
MIT License

Copyright (c) Meta Platforms, Inc. and affiliates.

Permission is hereby granted, free of charge, to any person obtaining a copy
of this software and associated documentation files (the "Software"), to deal
in the Software without restriction, including without limitation the rights
to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
copies of the Software, and to permit persons to whom the Software is
furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all
copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
SOFTWARE.```
