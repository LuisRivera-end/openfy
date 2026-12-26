#!/bin/bash
# Records what the runner is made of. Never fails.
sw_vers; uname -m
echo "--- default Xcode"; xcode-select -p; xcodebuild -version
echo "--- installed Xcodes"; for app in /Applications/Xcode*.app; do echo "$app $(defaults read "$app/Contents/Info" CFBundleShortVersionString 2>/dev/null)"; done
echo "--- SDKs"; xcodebuild -showsdks
echo "--- hardware"; sysctl -n hw.ncpu hw.memsize hw.model machdep.cpu.brand_string
system_profiler SPDisplaysDataType SPAudioDataType
echo "--- security"; csrutil status; spctl --status; automationmodetool
/usr/libexec/ApplicationFirewall/socketfilterfw --getglobalstate
echo "--- TCC (screen capture, accessibility)"
sudo sqlite3 "/Library/Application Support/com.apple.TCC/TCC.db" "select service, client, auth_value from access where service in ('kTCCServiceScreenCapture','kTCCServiceAccessibility','kTCCServicePostEvent')"
echo "--- tools"; which xcodegen ffmpeg; xcodegen --version
exit 0
