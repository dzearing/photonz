#!/bin/bash
# cut.sh <src> <start> <end> <out> [crop|nocrop] [speed]
# 1920x1080 30 fps H.264 video only. crop = drop the bottom 92 px (burned-in footer), keep 16:9 and centre x.
src="$1"; ss="$2"; to="$3"; out="$4"; mode="${5:-nocrop}"; sp="${6:-1}"
d=$(python3 -c "print(round($to-$ss,3))")
vf="setpts=$sp*(PTS-STARTPTS)"
if [ "$mode" = crop ]; then vf="$vf,crop=1756:988:82:0"; fi
vf="$vf,scale=1920:1080:flags=lanczos,fps=30,format=yuv420p"
perl -e 'alarm 120; exec @ARGV' /opt/homebrew/bin/ffmpeg -v error -y -ss "$ss" -t "$d" -i "$src" -vf "$vf" -an -c:v libx264 -preset medium -crf 14 -movflags +faststart "$out"
echo "$(basename "$out") $(ffprobe -v error -select_streams v -show_entries stream=width,height,r_frame_rate:format=duration -of csv=p=0 "$out" | tr '\n' ' ')"
