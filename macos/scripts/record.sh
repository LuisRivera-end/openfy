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
# is recorded again from the start. A test that fails is never repeated.
for attempt in 1 2 3; do
rm -rf "${out:?}"/*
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
[ -f "$out/raw.mov" ] || [ "$status" = 1 ] && break
echo "Sin grabación en el intento $attempt."
done
node "$scripts/video.mjs" "$out" "$video" || status=1
[ "$status" = 0 ] && rm -rf "$out/recorrido.xcresult"
exit "$status"
