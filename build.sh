#!/bin/zsh
# Builds Glance.app (menu bar only, no Dock icon) into ./build
set -euo pipefail
cd "$(dirname "$0")"

# No app if any test fails, so a broken parser never reaches a colleague. SKIP_TESTS=1 to skip.
if [[ "${SKIP_TESTS:-0}" != "1" ]]; then
    mkdir -p .build
    if ! swift test 2>&1 | tail -n 30 > .build/test-output.txt; then
        cat .build/test-output.txt
        echo "Tests failed: Glance.app was not built." >&2
        exit 1
    fi
    grep -E "Test run with .* (passed|failed)" .build/test-output.txt || true
fi

swift build -c release
if [[ ! -f Resources/AppIcon.icns ]]; then
    ICONSET=$(mktemp -d)/AppIcon.iconset
    swift Scripts/make-icon.swift "$ICONSET"
    mkdir -p Resources
    iconutil -c icns "$ICONSET" -o Resources/AppIcon.icns
fi
APP=build/Glance.app
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp .build/release/Glance "$APP/Contents/MacOS/Glance"
# Debug symbols carry the paths of the Mac that built it (user name included).
strip -S "$APP/Contents/MacOS/Glance"
cp Resources/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
cp data/prices.json "$APP/Contents/Resources/prices.json"
cat > "$APP/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleName</key><string>Glance</string>
    <key>CFBundleIdentifier</key><string>dev.local.glance</string>
    <key>CFBundleExecutable</key><string>Glance</string>
    <key>CFBundleIconFile</key><string>AppIcon</string>
    <key>CFBundlePackageType</key><string>APPL</string>
    <key>CFBundleShortVersionString</key><string>0.5</string>
    <key>CFBundleVersion</key><string>1</string>
    <key>LSMinimumSystemVersion</key><string>15.0</string>
    <key>LSUIElement</key><true/>
</dict>
</plist>
PLIST
# Build number lives in BUILD_NUMBER and is bumped by hand with every change.
plutil -replace CFBundleVersion -string "$(tr -d '[:space:]' < BUILD_NUMBER)" "$APP/Contents/Info.plist"
codesign --force --sign - "$APP"
echo "Built $APP (build $(cat BUILD_NUMBER))"
