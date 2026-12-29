#!/bin/bash
# Records one walkthrough of OpenfyMacUITests and turns it into a checked video.
#   record.sh <video id> <test method> <style:mode> <output folder> <derived data>
set -u
video=$1
test=$2
theme=$3
mkdir -p "$4"
out=$(cd "$4" && pwd)
derived=$5
scripts=$(cd "$(dirname "$0")" && pwd)
project="$scripts/../Openfy.xcodeproj"
status=0

# Xcode records the test itself. Any other recorder also captures the «Automation Running» notice that macOS puts
# over the dimmed screen, and screencapture does not save its file when it is stopped.
# Sometimes Xcode loses its recording («Failed to finalize attachment») although the test passes: that walkthrough
# is recorded again from the start. A test that fails is never repeated. The last attempt also records the screen
# with ffmpeg, and that dimmed copy is used only when Xcode loses its own again.
for attempt in 1 2 3; do
rm -rf "${out:?}"/*
spare="${RUNNER_TEMP:-/tmp}/respaldo-$video-${theme/:/-}"
recorder=
if [ "$attempt" = 3 ]; then
  rm -f "$spare".*
  ( while [ ! -e "$spare.stop" ]; do sleep 1; done; printf q ) | ffmpeg -v error -y -f avfoundation -framerate 30 \
    -capture_cursor 1 -pixel_format nv12 -i 'Capture screen 0:none' -t 900 -c:v libx264 -preset ultrafast -crf 20 \
    -pix_fmt yuv420p -flush_packets 1 "$spare.mov" > "$spare.log" 2>&1 &
  recorder=$!
  # The file appears once the screen is being read.
  for _ in $(seq 100); do [ -s "$spare.mov" ] && break; sleep 0.1; done
  perl -MTime::HiRes -e 'printf "%d\n", Time::HiRes::time() * 1000' > "$spare.start"
fi
TEST_RUNNER_OPENFY_DIAGNOSTICS_OUT="$out" TEST_RUNNER_OPENFY_TOUR_THEME="$theme" \
  xcodebuild test-without-building -project "$project" -scheme OpenfyMacUITests -destination platform=macOS \
  -derivedDataPath "$derived" -resultBundlePath "$out/recorrido.xcresult" \
  -only-testing:"OpenfyMacUITests/TourTests/$test" > "$out/xcodebuild.log" 2>&1 || status=1
grep -E "error:|Test Case .* failed" "$out/xcodebuild.log" | head -40 || true

start=$(sed -n 's/.*Start Test at \([0-9-]* [0-9:]*\)\.\([0-9]*\).*/\1 \2/p' "$out/xcodebuild.log" | head -1)
if [ -n "$start" ]; then
  echo "$(date -j -f '%Y-%m-%d %H:%M:%S' "${start% *}" +%s)${start##* }" > "$out/record-start"
  xcrun xcresulttool export attachments --path "$out/recorrido.xcresult" --output-path "$out/adjuntos" > /dev/null
  recording=$(find "$out/adjuntos" \( -name '*.mp4' -o -name '*.mov' \) -exec ls -S {} + | head -1)
  [ -n "$recording" ] && mv "$recording" "$out/raw.mov"
  rm -rf "$out/adjuntos"
fi
if [ -n "$recorder" ]; then
  touch "$spare.stop"
  # A recorder that does not stop would hold the job until it times out.
  for signal in INT KILL; do
    for _ in $(seq 20); do kill -0 "$recorder" 2> /dev/null || break; sleep 1; done
    kill -"$signal" "$recorder" 2> /dev/null || break
  done
  wait "$recorder" || true
fi
[ -f "$out/raw.mov" ] || [ "$status" = 1 ] && break
echo "Sin grabación en el intento $attempt."
# Why Xcode lost it is only in the system log.
log show --last 3m --style compact --predicate 'process IN {"testmanagerd","replayd","xcodebuild"} AND (messageType == error OR messageType == fault)' \
  2> /dev/null | grep -iE 'record|video|attachment|stream|writer' | tail -15 | cut -c1-300 || true
if [ "$attempt" = 3 ] && [ -s "$spare.mov" ]; then
  mv "$spare.mov" "$out/raw.mov"
  cp "$spare.start" "$out/record-start"
  echo "Se usa la grabación de respaldo."
fi
done
node "$scripts/video.mjs" "$out" "$video" || status=1
[ "$status" = 0 ] && rm -rf "$out/recorrido.xcresult"
exit "$status"
