#!/bin/bash
# Universal Release build, ad-hoc signature, DMG and a launch from the mounted image.
set -euo pipefail
cd "$(dirname "$0")/.."
out=build/paquete
mkdir -p "$out"
xcodebuild build -project Openfy.xcodeproj -scheme Openfy -configuration Release -destination generic/platform=macOS \
  -derivedDataPath build/dd-paquete ONLY_ACTIVE_ARCH=NO > "$out/build.log" 2>&1 \
  || { grep -E "error:" "$out/build.log" | head -100; exit 1; }
app=build/dd-paquete/Build/Products/Release/Openfy.app

# Nested code is signed before the bundle that contains it.
find "$app/Contents" \( -name '*.dylib' -o -name '*.framework' \) -print0 |
  while IFS= read -r -d '' item; do codesign --force --sign - "$item"; done
codesign --force --sign - "$app"
codesign --verify --deep --strict "$app"
archs=$(lipo -archs "$app/Contents/MacOS/Openfy")
echo "arquitecturas: $archs"
case "$archs" in *x86_64*arm64* | *arm64*x86_64*) ;; *) echo "error: el binario no es universal"; exit 1 ;; esac

stage=$(mktemp -d)
cp -R "$app" "$stage/"
ln -s /Applications "$stage/Applications"
cp ../LICENSE "$stage/LICENSE.txt"
hdiutil create -volname Openfy -srcfolder "$stage" -format UDZO -ov "$out/Openfy-macos.dmg" > /dev/null
rm -rf "$stage"

mount=$(mktemp -d)
hdiutil attach "$out/Openfy-macos.dmg" -mountpoint "$mount" -nobrowse -readonly > /dev/null
trap 'hdiutil detach "$mount" -force > /dev/null || true' EXIT
codesign --verify --deep --strict "$mount/Openfy.app"
"$mount/Openfy.app/Contents/MacOS/Openfy" > "$out/arranque.log" 2>&1 &
pid=$!
sleep 25
if ! kill -0 "$pid" 2> /dev/null; then
  echo "error: la app del DMG se cerró al arrancar"
  tail -40 "$out/arranque.log"
  exit 1
fi
kill "$pid"
wait "$pid" || true
{ echo "### Paquete"; echo "- Arquitecturas: $archs"; echo "- Tamaño: $(stat -f %z "$out/Openfy-macos.dmg") bytes"
  echo "- SHA-256: $(shasum -a 256 "$out/Openfy-macos.dmg" | cut -d' ' -f1)"; } >> "${GITHUB_STEP_SUMMARY:-/dev/stdout}"
