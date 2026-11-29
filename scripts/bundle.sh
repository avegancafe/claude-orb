#!/bin/sh
# Wraps the SwiftPM-built binary in a minimal, ad-hoc-signed .app, so the orb
# can be launched with `open` (detached from the terminal) and keeps its
# settings under its own bundle identifier. `swift run ClaudeOrb` works too;
# the app sets the accessory activation policy itself. LSUIElement just makes
# the bundle agree: no Dock icon, no app-switcher entry, from the first frame.
#
# Usage: scripts/bundle.sh [debug|release]   (default: release)
# ORB_VERSION and ORB_BUILD set the bundle's version (default 0.1.0 and 1);
# release CI sets them per run.
# Output: .build/ClaudeOrb.app
set -eu
cd "$(dirname "$0")/.."

config="${1:-release}"
version="${ORB_VERSION:-0.1.0}"
build="${ORB_BUILD:-1}"
swift build -c "$config" --product ClaudeOrb
bin="$(swift build -c "$config" --show-bin-path)/ClaudeOrb"

app=".build/ClaudeOrb.app"
rm -rf "$app"
mkdir -p "$app/Contents/MacOS"
cp "$bin" "$app/Contents/MacOS/ClaudeOrb"

cat > "$app/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleIdentifier</key>
    <string>dev.avegancafe.ClaudeOrb</string>
    <key>CFBundleName</key>
    <string>Claude Orb</string>
    <key>CFBundleExecutable</key>
    <string>ClaudeOrb</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleShortVersionString</key>
    <string>$version</string>
    <key>CFBundleVersion</key>
    <string>$build</string>
    <key>LSMinimumSystemVersion</key>
    <string>14.0</string>
    <key>LSUIElement</key>
    <true/>
    <key>NSHighResolutionCapable</key>
    <true/>
</dict>
</plist>
PLIST

# Ad-hoc sign: there is no Developer ID, so releases ship ad-hoc signed too
# and the Homebrew cask strips quarantine on install.
codesign --force --sign - "$app"

echo "$app"
