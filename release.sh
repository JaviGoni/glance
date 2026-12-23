#!/bin/zsh
# Builds Glance and packs the zip to attach to a GitHub release. Doesn't upload anything.
set -euo pipefail
cd "$(dirname "$0")"

if [[ -n "$(git status --porcelain)" ]]; then
    echo "Warning: there are uncommitted changes; the zip won't match the code on GitHub." >&2
fi

./build.sh
APP=build/Glance.app
# Compiled binaries can carry the paths of the Mac that built them. Nothing personal in a public zip.
if grep -rqaF "$HOME" "$APP"; then
    echo "The app contains your home folder path ($HOME): not packed." >&2
    exit 1
fi

VERSION=$(plutil -extract CFBundleShortVersionString raw "$APP/Contents/Info.plist")
BUILD=$(plutil -extract CFBundleVersion raw "$APP/Contents/Info.plist")
# Glance reads the version from this name (UpdateRelease.swift): don't rename the zip.
ZIP="build/Glance-$VERSION-$BUILD.zip"
rm -f build/Glance-*.zip(N)
ditto -c -k --keepParent "$APP" "$ZIP"

echo
echo "Ready: $ZIP"
echo "1. Open https://github.com/JaviGoni/glance/releases/new"
echo "2. New tag: v$VERSION-$BUILD"
echo "3. Attach the zip without renaming it, and publish as the latest release."
