#!/bin/bash
# Selects the newest release Xcode 26 for the following steps (package manifests need tools 6.2).
app=$(for a in /Applications/Xcode_26*.app /Applications/Xcode.app; do
  [ -d "$a" ] || continue
  case "$a" in *[Bb]eta*) continue ;; esac
  echo "$(defaults read "$a/Contents/Info" CFBundleShortVersionString) $a"
done | sort -V | tail -1)
echo "selected: $app"
echo "DEVELOPER_DIR=${app#* }/Contents/Developer" >> "$GITHUB_ENV"
