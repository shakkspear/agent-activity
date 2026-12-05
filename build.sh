#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"

# Sign outside cloud-synced source folders, which can add Finder metadata during a build.
stage="$(mktemp -d)"
trap 'find "$stage" -depth -delete' EXIT
app="$stage/Agent Activity Open.app"
destination="build/Agent Activity Open.app"
owner="${ACTIVITY_BUNDLE_OWNER:-localpreview}"
[[ "$owner" =~ ^[A-Za-z0-9-]+$ ]] || { echo 'Invalid bundle owner' >&2; exit 2; }

mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources" build
swiftc -swift-version 5 -O -target "$(uname -m)-apple-macos26.0" Sources/*.swift -o "$app/Contents/MacOS/ActivityOpen"
ditto --norsrc --noextattr Resources "$app/Contents/Resources"
cp -X Info.plist "$app/Contents/Info.plist"
/usr/libexec/PlistBuddy -c "Set :CFBundleIdentifier io.github.${owner}.agent-activity" "$app/Contents/Info.plist"
codesign --force --sign - "$app"
ditto --norsrc --noextattr "$app" "$destination"
# ditto can preserve old metadata already on an existing destination.
for attribute in com.apple.FinderInfo com.apple.ResourceFork; do
    xattr -dr "$attribute" "$destination" 2>/dev/null || true
done
codesign --verify --strict "$destination"
echo "$destination"
