#!/bin/bash
# Makes the made-up test media (test pattern with a 440 Hz tone) that CI serves to the app. Needs ffmpeg.
#   dash/                         picture at 360p and 240p and the sound come separately, like on YouTube
#   progressive.mp4 and page.html one MP4 with both, in a web page
#   hls/                          HLS as MPEG-TS, which the app can't turn into MP4 without ffmpeg
set -euo pipefail
cd "$(dirname "$0")/.."

ff() { ffmpeg -hide_banner -loglevel error -y "$@"; }
pattern() { echo "testsrc2=size=640x360:rate=30:duration=$1"; }
tone() { echo "sine=frequency=440:sample_rate=44100:duration=$1"; }
h264=(-c:v libx264 -profile:v main -pix_fmt yuv420p -g 30)

rm -rf Fixtures
mkdir -p Fixtures/dash Fixtures/hls

ff -f lavfi -i "$(pattern 5)" -f lavfi -i "$(tone 5)" \
  -filter_complex "[0:v]split=2[big][small];[small]scale=426:240[small240]" \
  -map "[big]" -map "[small240]" -map 1:a \
  "${h264[@]}" -b:v:0 400k -b:v:1 150k -c:a aac -b:a 64k \
  -f dash -seg_duration 1 -use_template 1 -use_timeline 0 \
  -init_seg_name 'init-$RepresentationID$.m4s' \
  -media_seg_name 'chunk-$RepresentationID$-$Number%03d$.m4s' \
  -adaptation_sets 'id=0,streams=v id=1,streams=a' \
  Fixtures/dash/manifest.mpd

ff -f lavfi -i "$(pattern 3)" -f lavfi -i "$(tone 3)" \
  "${h264[@]}" -b:v 250k -c:a aac -b:a 64k -movflags +faststart \
  Fixtures/progressive.mp4

cat > Fixtures/page.html <<'EOF'
<!doctype html>
<html lang="en">
<head><meta charset="utf-8"><title>AnyDrop test page</title></head>
<body><video controls src="progressive.mp4"></video></body>
</html>
EOF

ff -f lavfi -i "$(pattern 3)" -f lavfi -i "$(tone 3)" \
  "${h264[@]}" -b:v 150k -c:a aac -b:a 64k \
  -f hls -hls_time 1 -hls_playlist_type vod -hls_segment_type mpegts \
  -hls_segment_filename 'Fixtures/hls/seg%02d.ts' \
  Fixtures/hls/index.m3u8

du -ah Fixtures
