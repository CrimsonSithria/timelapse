#!/bin/bash
# Record one deterministic first rescue directly from Metal with the real HUD.
set -euo pipefail
cd "$(dirname "$0")/.."
game="dist/Timelapse.app/Contents/MacOS/Timelapse"
if [[ ! -x "$game" ]]; then native/build.sh; fi
stage=$(mktemp -d dist/record.XXXXXX)
trap 'rm -f "$stage/mix.f32" "$stage/frames.mp4"; rmdir "$stage"' EXIT
"$game" --preview "$stage" | ffmpeg -y -loglevel error -f rawvideo -pix_fmt bgra -s 1920x1200 -r 30 -i pipe:0 \
    -c:v libx264 -threads 4 -preset veryfast -crf 20 -pix_fmt yuv420p \
    -colorspace bt709 -color_trc bt709 -color_primaries bt709 \
    -vf scale=in_range=full:out_range=tv:out_color_matrix=bt709 -movflags +faststart \
    -metadata title="Timelapse | Storm Run" -metadata comment="Scripted first rescue. Environment and coastal scans from Poly Haven, CC0." \
    "$stage/frames.mp4"
ffmpeg -loglevel error -y -i "$stage/frames.mp4" -f f32le -ar 48000 -ac 2 -i "$stage/mix.f32" \
    -c:v copy -c:a aac -b:a 192k -movflags +faststart dist/Storm-Rescue.mp4
ffprobe -v error -show_entries stream=width,height,nb_frames,duration -of csv=p=0 dist/Storm-Rescue.mp4
