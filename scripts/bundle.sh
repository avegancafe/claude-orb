#!/bin/sh
# Wraps the SwiftPM-built binary in a minimal, ad-hoc-signed .app, so the orb
# can be launched with `open` (detached from the terminal) and keeps its
# settings under its own bundle identifier. `swift run ClaudeOrb` works too;
# the app sets the accessory activation policy itself. LSUIElement just makes
# the bundle agree: no Dock icon, no app-switcher entry, from the first frame.
#
# Usage: scripts/bundle.sh [debug|release]   (default: release)
# Output: .build/ClaudeOrb.app
set -eu
cd "$(dirname "$0")/.."

config="${1:-release}"
swift build -c "$config" --product ClaudeOrb
bin="$(swift build -c "$config" --show-bin-path)/ClaudeOrb"

app=".build/ClaudeOrb.app"
rm -rf "$app"
mkdir -p "$app/Contents/MacOS"
cp "$bin" "$app/Contents/MacOS/ClaudeOrb"

cat > "$app/Contents/Info.plist" <<'PLIST'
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
    <string>0.1.0</string>
    <key>CFBundleVersion</key>
    <string>1</string>
    <key>LSMinimumSystemVersion</key>
    <string>14.0</string>
    <key>LSUIElement</key>
    <true/>
    <key>NSHighResolutionCapable</key>
    <true/>
</dict>
</plist>
PLIST

# Ad-hoc sign so the binary runs without Gatekeeper complaints locally.
# Real signing happens in CI later.
codesign --force --sign - "$app" >/dev/null 2>&1 || true

echo "$app"
