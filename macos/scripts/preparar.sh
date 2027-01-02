#!/bin/bash
# Web bundles and Xcode project shared by every job of macos.yml.
set -euo pipefail
cd "$(dirname "$0")/../.."
npm ci --no-audit --no-fund --ignore-scripts
node scripts/build-ios-provider.mjs macos/build/provider
node scripts/build-recap-player.mjs macos/build/recap-player
node scripts/build-scenes-player.mjs --mac
node scripts/build-social.mjs macos/build/social
command -v xcodegen > /dev/null || brew install xcodegen
cp public/icons/icon-1024.png ios/Openfy/Resources/Assets.xcassets/AppIcon.appiconset/icon-1024.png
cd macos && xcodegen generate
