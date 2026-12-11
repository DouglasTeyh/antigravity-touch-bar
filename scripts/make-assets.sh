#!/bin/bash
# Regenerates every README image/GIF from the code (demo data, no Touch Bar needed). Requires ffmpeg.
set -euo pipefail
cd "$(dirname "$0")/.."
BIN=build/AntigravityBar.app/Contents/MacOS/AntigravityBar
[ -x "$BIN" ] || ./build.sh --native
OUT=docs/img; TMP="$(mktemp -d)"; trap 'rm -rf "$TMP"' EXIT
"$BIN" --render-icon "$OUT/icon.png"
"$BIN" --render-preview "$OUT"
"$BIN" --render-preview "$OUT" --config docs/showcase.json --at 2
gif() { # page seconds fps crop out [config]
  rm -rf "$TMP/f" && mkdir -p "$TMP/f"
  "$BIN" --render-frames "$TMP/f" --page "$1" --seconds "$2" --fps "$3" ${6:+--config "$6"} >/dev/null
  ffmpeg -loglevel error -y -framerate "$3" -i "$TMP/f/frame_%04d.png" \
    -vf "crop=$4:60:0:0,split[a][b];[a]palettegen=max_colors=128:stats_mode=diff[p];[b][p]paletteuse=dither=none:diff_mode=rectangle" \
    -loop 0 "$OUT/$5"
}
gif main 9 15 2008 antigravitybar.gif
rm -rf "$TMP/b" && mkdir -p "$TMP/b"
"$BIN" --render-boot "$TMP/b" --fps 20 >/dev/null
ffmpeg -loglevel error -y -framerate 20 -i "$TMP/b/frame_%04d.png" \
  -vf "split[a][b];[a]palettegen=max_colors=128:stats_mode=diff[p];[b][p]paletteuse=dither=none:diff_mode=rectangle" -loop 0 "$OUT/intro.gif"
"$BIN" --render-island "$OUT" >/dev/null
ffmpeg -loglevel error -y -i "$OUT/island-collapsed.png" -i "$OUT/island-done.png" -i "$OUT/island-music.png" -i "$OUT/island-expanded.png" \
  -filter_complex "[0]crop=1800:110:0:0[a];[1]crop=1800:130:0:0[b];[2]crop=1800:130:0:0[c];[3]crop=1800:350:0:0[d];[a][b][c][d]vstack=inputs=4" "$OUT/island.png"
rm -f "$OUT"/island-*.png
gif gallery-media 4 20 1300 music.gif docs/showcase.json
"$BIN" --render-panel "$OUT" >/dev/null
"$BIN" --render-moods "$OUT/agy-moods.png" >/dev/null
"$BIN" --render-social "$OUT/social-preview.png" --bar "$OUT/main.png" >/dev/null
echo "Assets written to $OUT"
