#!/bin/bash
# still2clip.sh <in.png> <out.mp4> [seconds=12]
# Photonz's agent tools cannot put a still picture on a video (add_clip refuses a PNG, Add Media at
# Playhead changes nothing), so a captured UI still is held as a silent 30 fps clip at its own size
# (capped at 3840 wide, even dimensions) for Photonz to frame, crop and move.
set -e
s=${3:-12}
/opt/homebrew/bin/ffmpeg -v error -y -loop 1 -t "$s" -i "$1" -vf "scale='min(3840,iw)':-2:flags=lanczos,format=yuv420p,pad=ceil(iw/2)*2:ceil(ih/2)*2" -r 30 -c:v libx264 -crf 10 -preset medium -tune stillimage -an "$2"
echo "$2"
