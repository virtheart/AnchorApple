#!/usr/bin/env bash
# Anchor 1-minute cut — re-edit of the 90s version, tightened to 52s.
# The 5.5s end card and the 21s core demo are kept at their original length.
# File names keep the "60s" label as the version tag for this cut.
#
#   ./build-60.sh                 # render 1590 frames + 53s score + mux
#   SKIP_FRAMES=1 ./build-60.sh   # reuse the existing frame sequence
set -euo pipefail

HERE="$(cd "$(dirname "$0")" && pwd)"
OUT_DIR="$(dirname "$HERE")"
FRAMES="${FRAMES:-/tmp/anchorvid/frames-1min}"
FPS="${FPS:-30}"
DUR="${DUR:-53}"
TOTAL=$((FPS * DUR))
AUDIO="$FRAMES/score-60.wav"

NODE_BIN="${NODE_BIN:-$(command -v node || true)}"
if [ -z "$NODE_BIN" ]; then
  NODE_BIN="/Users/chenchun/.workbuddy-ai/binaries/node/versions/22.22.2-6/bin/node"
fi

mkdir -p "$FRAMES"

# ---- 1. deterministic frame rendering -------------------------------------
count=$(find "$FRAMES" -maxdepth 1 -name 'f*.jpg' | wc -l | tr -d ' ')
if [ "${SKIP_FRAMES:-0}" = "1" ] && [ "$count" -ge "$TOTAL" ]; then
  echo "== frames: reusing $count JPEGs in $FRAMES"
else
  echo "== frames: rendering $TOTAL frames ($FPS fps, ${DUR}s)"
  unset STILLS || true
  SCENE_HTML=index-60.html EVENTS_OUT=audio_events_60.json \
    "$NODE_BIN" "$HERE/render.mjs" "$FRAMES" "$FPS" "$DUR" 0 "$TOTAL"
fi
count=$(find "$FRAMES" -maxdepth 1 -name 'f*.jpg' | wc -l | tr -d ' ')
[ "$count" -ge "$TOTAL" ] || { echo "frame count mismatch: $count < $TOTAL" >&2; exit 1; }

# ---- 2. 60s soundtrack -----------------------------------------------------
echo "== audio: mixing 53s bed + foley from audio_events_60.json"
python3 "$HERE/mix_audio_60.py" "$AUDIO"

# ---- 3. mux ----------------------------------------------------------------
MASTER="$OUT_DIR/anchor-promo-60s.mp4"
SHARE="$OUT_DIR/anchor-promo-60s-share.mp4"
POSTER="$OUT_DIR/anchor-promo-60s-poster.jpg"

echo "== mux: $MASTER"
ffmpeg -y -v error -framerate "$FPS" -i "$FRAMES/f%04d.jpg" -i "$AUDIO" \
  -frames:v "$TOTAL" -t "$DUR" \
  -c:v libx264 -preset medium -crf 18 -profile:v high -pix_fmt yuv420p \
  -c:a aac -b:a 192k -ar 44100 -movflags +faststart "$MASTER"

echo "== mux: $SHARE (720p light copy)"
ffmpeg -y -v error -i "$MASTER" -vf scale=1280:720 \
  -c:v libx264 -preset medium -crf 23 -pix_fmt yuv420p \
  -c:a aac -b:a 128k -movflags +faststart "$SHARE"

echo "== still: $POSTER"
ffmpeg -y -v error -ss 50 -i "$MASTER" -frames:v 1 -q:v 2 "$POSTER"

echo "== verify"
ffprobe -v error -select_streams v:0 -show_entries stream=width,height,nb_frames,r_frame_rate \
  -show_entries format=duration -of default=nw=1 "$MASTER"
ffprobe -v error -select_streams a:0 -show_entries stream=codec_name,duration -of default=nw=1 "$MASTER"
ls -lh "$MASTER" "$SHARE" "$POSTER"
echo "done."
