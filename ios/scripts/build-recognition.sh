#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/../../mobile/recognition"
case "$1" in
    device) target=aarch64-apple-ios ;;
    simulator)
        if [[ "$(uname -m)" = arm64 ]]; then
            target=aarch64-apple-ios-sim
        else
            target=x86_64-apple-ios
        fi ;;
    *) echo "Unknown iOS destination" >&2; exit 1 ;;
esac
rustup target add "$target"
IPHONEOS_DEPLOYMENT_TARGET=17.0 cargo rustc --locked --release --lib --target "$target" --crate-type staticlib
mkdir -p "../../ios/build/recognition/$1"
cp "target/$target/release/libopenfy_recognition.a" "../../ios/build/recognition/$1/"
