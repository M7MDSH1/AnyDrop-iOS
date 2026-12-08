#!/bin/bash
# Makes the made-up test video (5 s of test pattern with a 440 Hz tone) as DASH: video and
# audio come separately, like on YouTube, so the app has to join them. Needs ffmpeg.
set -euo pipefail
cd "$(dirname "$0")/.."

out=Fixtures/dash
rm -rf "$out"
mkdir -p "$out"
ffmpeg -hide_banner -loglevel error \
  -f lavfi -i "testsrc2=size=640x360:rate=30:duration=5" \
  -f lavfi -i "sine=frequency=440:sample_rate=44100:duration=5" \
  -map 0:v -map 1:a \
  -c:v libx264 -profile:v main -pix_fmt yuv420p -g 30 -b:v 400k \
  -c:a aac -b:a 64k \
  -f dash -seg_duration 1 -use_template 1 -use_timeline 0 \
  -init_seg_name 'init-$RepresentationID$.m4s' \
  -media_seg_name 'chunk-$RepresentationID$-$Number%03d$.m4s' \
  -adaptation_sets 'id=0,streams=v id=1,streams=a' \
  "$out/manifest.mpd"
ls -l "$out"
