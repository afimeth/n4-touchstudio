#!/bin/bash
# dist/n4-touchstudio-<version>-mac-arm64.zip: ad-hoc signed, without names or paths of the machine that built it.
set -euo pipefail
cd "$(dirname "$0")/.."
B=$(mktemp -d); trap 'rm -rf "$B"' EXIT
swift build -c release --product n4-touchstudio --scratch-path "$B/b" -Xswiftc -gnone -Xswiftc -file-prefix-map -Xswiftc "$PWD=."
V=$(plutil -extract CFBundleShortVersionString raw Info.plist)
APP="$B/n4-touchstudio.app"; mkdir -p "$APP/Contents/MacOS" dist
cp "$B/b/release/n4-touchstudio" "$APP/Contents/MacOS/"
strip -Sx "$APP/Contents/MacOS/n4-touchstudio"
cp Info.plist LICENSE "$APP/Contents/"; cp -R Resources "$APP/Contents/"; mv "$APP/Contents/LICENSE" "$APP/Contents/Resources/"
xattr -cr "$APP"
codesign --force --options runtime --entitlements n4-touchstudio.entitlements --sign - "$APP"
codesign --verify --strict "$APP"
if grep -rlaE "/Users/|$(id -un)" "$APP"; then echo "the build names this machine" >&2; exit 1; fi
Z="$PWD/dist/n4-touchstudio-$V-mac-arm64.zip"; rm -f "$Z"
ditto -c -k --norsrc --keepParent "$APP" "$Z"
shasum -a 256 "$Z" | awk '{print $1}'; ls -l "$Z" | awk '{print $5, $9}'
