#!/bin/bash
# How alike one request's music takes are (see variety.py), in its own
# environment under ~/Library/Caches/photonz-music-score/venv-clap, made on
# first use. LAION CLAP 1.1.6 pins numpy 1.23, which has no build for this
# Python, so it is installed without its pins and given today's numpy.
#   Scripts/music-score/variety.sh <group> [<group> ...] [--json out.json]
here="$(cd "$(dirname "$0")" && pwd)"
V="$HOME/Library/Caches/photonz-music-score/venv-clap"
if [ ! -x "$V/bin/python" ] || ! "$V/bin/python" -c "import laion_clap" 2>/dev/null; then
  mkdir -p "$(dirname "$V")"
  uv venv --quiet --python 3.12 "$V" &&
  uv pip install --quiet --python "$V/bin/python" laion-clap==1.1.6 --no-deps &&
  uv pip install --quiet --python "$V/bin/python" torch torchvision torchlibrosa "transformers<4.45" \
    librosa==0.11.0 scipy==1.18.1 numpy==2.5.5 soundfile ftfy braceexpand webdataset wget pandas h5py \
    tqdm regex scikit-learn progressbar huggingface_hub || exit 1
fi
exec "$V/bin/python" "$here/variety.py" "$@"
