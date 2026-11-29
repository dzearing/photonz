#!/bin/bash
# Audiobox Aesthetics (see aesthetics.py) in its own environment, built by uv on first use.
here="$(cd "$(dirname "$0")" && pwd)"
exec uv run --quiet --python 3.12 --no-project --with audiobox_aesthetics==0.0.4 --with requests --with soundfile python "$here/aesthetics.py" "$@"
