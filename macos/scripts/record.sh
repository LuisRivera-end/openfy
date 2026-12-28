#!/bin/bash
# Records one walkthrough of OpenfyMacUITests with ffmpeg and turns it into a checked video.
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

rm -f "$out/stop" "$out/raw.mov"
# screencapture only saves the file when its time limit ends: neither a typed character nor a signal works in CI.
limit=240
[ "$video" = V09 ] && limit=600
( while [ ! -e "$out/stop" ]; do sleep 1; done; printf q ) | ffmpeg -v error -y -f avfoundation -framerate 30 \
  -capture_cursor 1 -pixel_format nv12 -i 'Capture screen 0:none' -t "$limit" -c:v libx264 -preset ultrafast -crf 20 \
  -pix_fmt yuv420p -flush_packets 1 "$out/raw.mov" > "$out/ffmpeg.log" 2>&1 &
recorder=$!
# The file appears once the screen is being read.
for _ in $(seq 100); do [ -s "$out/raw.mov" ] && break; sleep 0.1; done
perl -MTime::HiRes -e 'printf "%d\n", Time::HiRes::time() * 1000' > "$out/record-start"
sleep 2

TEST_RUNNER_OPENFY_DIAGNOSTICS_OUT="$out" TEST_RUNNER_OPENFY_TOUR_THEME="$theme" \
  xcodebuild test-without-building -project "$project" -scheme OpenfyMacUITests -destination platform=macOS \
  -derivedDataPath "$derived" -resultBundlePath "$out/recorrido.xcresult" \
  -only-testing:"OpenfyMacUITests/TourTests/$test" > "$out/xcodebuild.log" 2>&1 || status=1
grep -E "error:|Test Case .* failed" "$out/xcodebuild.log" | head -40 || true

sleep 2
touch "$out/stop"
# A recorder that does not stop would hold the job until it times out.
for signal in INT KILL; do
  for _ in $(seq 20); do kill -0 "$recorder" 2> /dev/null || break; sleep 1; done
  kill -"$signal" "$recorder" 2> /dev/null || break
done
wait "$recorder" || true
node "$scripts/video.mjs" "$out" "$video" || status=1
[ "$status" = 0 ] && rm -rf "$out/recorrido.xcresult"
exit "$status"
