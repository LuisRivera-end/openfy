#!/bin/bash
# Records one walkthrough of OpenfyMacUITests with screencapture and turns it into a checked video.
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
perl -MTime::HiRes -e 'printf "%d\n", Time::HiRes::time() * 1000' > "$out/record-start"
# screencapture stops on any typed character; the limit covers the case where it does not.
limit=240
[ "$video" = V09 ] && limit=600
( while [ ! -e "$out/stop" ]; do sleep 1; done; printf q ) | screencapture -v -V "$limit" -x "$out/raw.mov" &
recorder=$!
sleep 2

TEST_RUNNER_OPENFY_DIAGNOSTICS_OUT="$out" TEST_RUNNER_OPENFY_TOUR_THEME="$theme" \
  xcodebuild test-without-building -project "$project" -scheme OpenfyMacUITests -destination platform=macOS \
  -derivedDataPath "$derived" -resultBundlePath "$out/recorrido.xcresult" \
  -only-testing:"OpenfyMacUITests/TourTests/$test" > "$out/xcodebuild.log" 2>&1 || status=1
grep -E "error:|Test Case .* failed" "$out/xcodebuild.log" | head -40 || true

sleep 2
touch "$out/stop"
# screencapture sometimes ignores the typed character and would hold the job until it times out.
for signal in INT KILL; do
  for _ in $(seq 20); do kill -0 "$recorder" 2> /dev/null || break; sleep 1; done
  kill -"$signal" "$recorder" 2> /dev/null || break
done
wait "$recorder" || true
node "$scripts/video.mjs" "$out" "$video" || status=1
[ "$status" = 0 ] && rm -rf "$out/recorrido.xcresult"
exit "$status"
