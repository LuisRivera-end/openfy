#!/bin/bash
# Universal Release build, ad-hoc signature, DMG, update manifest and two launches from the mounted image.
# TAG=vM.m.p-build.N names the build. Without it the package is a rehearsal and its manifest points to no release.
set -euo pipefail
cd "$(dirname "$0")/.."
out=build/paquete
mkdir -p "$out"
version=$(node -p "require('../package.json').version")
tag=${TAG:-v$version-build.$(date +%s)}
[[ "$tag" =~ ^v([0-9]+\.[0-9]+\.[0-9]+)-build\.([0-9]{1,15})$ ]] || { echo "error: etiqueta no válida: $tag"; exit 1; }
[ "${BASH_REMATCH[1]}" = "$version" ] || { echo "error: la etiqueta no coincide con package.json ($version)"; exit 1; }
build=${BASH_REMATCH[2]}

xcodebuild build -project Openfy.xcodeproj -scheme Openfy -configuration Release -destination generic/platform=macOS \
  -derivedDataPath build/dd-paquete ONLY_ACTIVE_ARCH=NO OPENFY_VERSION="$version" OPENFY_BUILD="$build" > "$out/build.log" 2>&1 \
  || { grep -E "error:" "$out/build.log" | head -100; exit 1; }
app=build/dd-paquete/Build/Products/Release/Openfy.app

# The linked packages ask for their notices to travel with the binary. The web bundles already carry theirs.
notices="$app/Contents/Resources/NOTICE.txt"
{
  printf 'Openfy\n\n'; cat ../LICENSE
  printf '\n\n%s\nQuickJS-ng\n\n' "$(printf '=%.0s' {1..64})"; cat ../ios/third-party/quickjs-ng/LICENSE
  printf '\n\n%s\nNunito\n\n' "$(printf '=%.0s' {1..64})"; cat ../ios/Openfy/Resources/Fonts/Nunito-OFL.txt
  for package in build/dd-paquete/SourcePackages/checkouts/*/; do
    found=$(find "$package" -maxdepth 1 -type f \( -iname 'LICENSE*' -o -iname 'NOTICE*' \) | sort)
    [ -n "$found" ] || { echo "error: $(basename "$package") no trae licencia" >&2; exit 1; }
    printf '\n\n%s\n%s\n\n' "$(printf '=%.0s' {1..64})" "$(basename "$package")"
    while IFS= read -r file; do cat "$file"; echo; done <<< "$found"
  done
} > "$notices"

# Nested code is signed before the bundle that contains it.
find "$app/Contents" \( -name '*.dylib' -o -name '*.framework' \) -print0 |
  while IFS= read -r -d '' item; do codesign --force --sign - "$item"; done
codesign --force --sign - "$app"
codesign --verify --deep --strict "$app"
archs=$(lipo -archs "$app/Contents/MacOS/Openfy")
echo "arquitecturas: $archs"
case "$archs" in *x86_64*arm64* | *arm64*x86_64*) ;; *) echo "error: el binario no es universal"; exit 1 ;; esac

plist="$app/Contents/Info.plist"
check() { local value; value=$(plutil -extract "$1" raw "$plist"); [ "$value" = "$2" ] || { echo "error: $1 es «$value», se esperaba «$2»"; exit 1; }; }
check CFBundleIdentifier app.openfy.macos
check CFBundleShortVersionString "$version"
check CFBundleVersion "$build"
check OpenfyChannel beta
if [ -n "${OPENFY_SOCIAL_ORIGIN:-}" ]; then
  grep -rqF "$OPENFY_SOCIAL_ORIGIN" "$app/Contents/Resources/social" || { echo "error: Amigos no lleva la dirección del servicio"; exit 1; }
fi

stage=$(mktemp -d)
cp -R "$app" "$stage/"
ln -s /Applications "$stage/Applications"
cp "$notices" "$stage/LICENCIAS.txt"
dmg="$out/Openfy-macos.dmg"
hdiutil create -volname Openfy -srcfolder "$stage" -format UDZO -ov "$dmg" > /dev/null
rm -rf "$stage"
node scripts/manifest.mjs "$dmg" "$tag" "$(plutil -extract LSMinimumSystemVersion raw "$plist")" "$out/openfy-macos-update.json"

mount=$(mktemp -d)
hdiutil attach "$dmg" -mountpoint "$mount" -nobrowse -readonly > /dev/null
trap 'hdiutil detach "$mount" -force > /dev/null || true' EXIT
codesign --verify --deep --strict "$mount/Openfy.app"

# Dragged to another folder, like an installation: first without data and then with what the first launch left.
installed=$(mktemp -d)
cp -R "$mount/Openfy.app" "$installed/"
library="$HOME/Library/Application Support/Openfy/library.sqlite"
# This check creates a library. Outside a disposable runner it could be the one of a person.
[ -n "${CI:-}" ] || { echo "Paquete listo. El arranque solo se comprueba en CI."; exit 0; }
for launch in vacio con-datos; do
  if [ "$launch" = vacio ] && [ -e "$library" ]; then echo "error: ya había una biblioteca"; exit 1; fi
  "$installed/Openfy.app/Contents/MacOS/Openfy" > "$out/arranque-$launch.log" 2>&1 &
  pid=$!
  sleep 25
  if ! kill -0 "$pid" 2> /dev/null; then
    echo "error: la app instalada desde el DMG se cerró al arrancar ($launch)"
    tail -40 "$out/arranque-$launch.log"
    exit 1
  fi
  kill "$pid"
  wait "$pid" || true
  [ "$(sqlite3 "$library" 'PRAGMA integrity_check')" = ok ] || { echo "error: la biblioteca no está íntegra ($launch)"; exit 1; }
done
{ echo "### Paquete"; echo "- Etiqueta: $tag"; echo "- Arquitecturas: $archs"; echo "- Tamaño: $(stat -f %z "$dmg") bytes"
  echo "- SHA-256: $(shasum -a 256 "$dmg" | cut -d' ' -f1)"; } >> "${GITHUB_STEP_SUMMARY:-/dev/stdout}"
