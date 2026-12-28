#!/usr/bin/env bash
# Run inside xvfb-run on a desktop with eSpeak, FFmpeg, xdotool and ImageMagick.
set -euo pipefail
: "${1:?Pass a Linux executable or AppImage}"
export XDG_DATA_HOME="$(mktemp -d)"
export SDL_AUDIODRIVER=dummy LIBGL_ALWAYS_SOFTWARE=1 APPIMAGE_EXTRACT_AND_RUN=1
out="${2:-$XDG_DATA_HOME}"
mkdir -p "$out"
"$1" "$PWD/test/fixtures/study.pdf" >"$out/app.log" 2>&1 &
pid=$!
trap 'kill "$pid" || true' EXIT
sleep 7
kill -0 "$pid"
test -n "$(find "$XDG_DATA_HOME" -name '*.pdf' -print -quit)"
import -window root "$out/library.png"
xdotool mousemove 918 246 click 1
sleep 1
import -window root "$out/reader.png"
xdotool mousemove 1214 32 click 1
sleep 3
import -window root "$out/original.png"
xdotool mousemove 1092 700 click 1
sleep 3
xdotool click 1
sleep 1
import -window root "$out/paused.png"
xdotool click 1
sleep 6
import -window root "$out/resumed.png"
test "$(find "$XDG_DATA_HOME" -name '*.wav' | wc -l)" -ge 3
if grep -Eq 'Failed to|ERROR|Exception' "$out/app.log"; then cat "$out/app.log"; exit 1; fi
printf 'Review screenshots in %s\n' "$out"
