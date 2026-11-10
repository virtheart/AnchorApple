#!/usr/bin/env bash
# Anchor 30s promo — one-shot builder.
#
#   ./build.sh                 # render 900 frames + mix audio + mux final mp4
#   SKIP_FRAMES=1 ./build.sh   # reuse an existing frame sequence
#   AUDIO_SRC=/path/to.wav ./build.sh   # use an external 30s stereo track
#
# Outputs land in the parent vibe_videos/ directory:
#   anchor-promo-30s-final.mp4        (master, 1920x1080)
#   anchor-promo-30s-final-share.mp4  (light 720p copy for messaging/social)
#   anchor-promo-poster.jpg           (frame at 28.9s, end card)
set -euo pipefail

HERE="$(cd "$(dirname "$0")" && pwd)"
OUT_DIR="$(dirname "$HERE")"
FRAMES="${FRAMES:-/tmp/anchorvid/frames}"
FPS="${FPS:-30}"
DUR="${DUR:-30}"
TOTAL=$((FPS * DUR))
AUDIO="$FRAMES/score.wav"

NODE_BIN="${NODE_BIN:-$(command -v node || true)}"
if [ -z "$NODE_BIN" ]; then
  NODE_BIN="/Users/chenchun/.workbuddy-ai/binaries/node/versions/22.22.2-6/bin/node"
fi

mkdir -p "$FRAMES"

# ---- 1. deterministic frame rendering -------------------------------------
count=$(find "$FRAMES" -maxdepth 1 -name 'f*.jpg' | wc -l | tr -d ' ')
if [ "${SKIP_FRAMES:-0}" = "1" ] && [ "$count" -eq "$TOTAL" ]; then
  echo "== frames: reusing $count JPEGs in $FRAMES"
else
  echo "== frames: rendering $TOTAL frames ($FPS fps, ${DUR}s)"
  unset STILLS || true
  "$NODE_BIN" "$HERE/render.mjs" "$FRAMES" "$FPS" "$DUR" 0 "$TOTAL"
fi
count=$(find "$FRAMES" -maxdepth 1 -name 'f*.jpg' | wc -l | tr -d ' ')
[ "$count" -eq "$TOTAL" ] || { echo "frame count mismatch: $count != $TOTAL" >&2; exit 1; }

# ---- 2. soundtrack --------------------------------------------------------
if [ -n "${AUDIO_SRC:-}" ]; then
  echo "== audio: external $AUDIO_SRC"
  AUDIO="$AUDIO_SRC"
else
  echo "== audio: mixing music bed + foley from audio_events.json"
  python3 "$HERE/mix_audio.py" "$AUDIO"
fi

# ---- 3. mux ---------------------------------------------------------------
MASTER="$OUT_DIR/anchor-promo-30s-final.mp4"
SHARE="$OUT_DIR/anchor-promo-30s-final-share.mp4"
POSTER="$OUT_DIR/anchor-promo-poster.jpg"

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
ffmpeg -y -v error -ss 28.9 -i "$MASTER" -frames:v 1 -q:v 2 "$POSTER"

echo "== verify"
ffprobe -v error -select_streams v:0 -show_entries stream=width,height,nb_frames,r_frame_rate \
  -show_entries format=duration -of default=nw=1 "$MASTER"
ffprobe -v error -select_streams a:0 -show_entries stream=codec_name,duration -of default=nw=1 "$MASTER"
ls -lh "$MASTER" "$SHARE" "$POSTER"
echo "done."
