#!/bin/bash
# Intel images default to Xcode 16, whose tools cannot resolve the packages: pick the newest release Xcode 26.
set -euo pipefail
app=$(for a in /Applications/Xcode_26*.app /Applications/Xcode.app; do
  [ -d "$a" ] || continue
  [[ "$a" == *[Bb]eta* ]] && continue
  echo "$(defaults read "$a/Contents/Info" CFBundleShortVersionString) $a"
done | sort -V | tail -1)
echo "selected: $app"
echo "DEVELOPER_DIR=${app#* }/Contents/Developer" >> "$GITHUB_ENV"
